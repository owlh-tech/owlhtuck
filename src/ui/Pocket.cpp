#include "Pocket.h"

#include "core/Hotkey.h"
#include "core/Settings.h"
#include "win/Desktop.h"
#include "win/HotkeyWin.h"
#include "win/Surface.h"

#include <QDir>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QtQml/qqmlextensionplugin.h>

Q_IMPORT_QML_PLUGIN(PocketPlugin)

QString Pocket::settingsDir()
{
    return QDir::fromNativeSeparators(qEnvironmentVariable("APPDATA")) + QStringLiteral("/pocket");
}

QString Pocket::stateDir()
{
    return QDir::fromNativeSeparators(qEnvironmentVariable("LOCALAPPDATA")) + QStringLiteral("/pocket");
}

Pocket::Pocket(QQmlEngine *engine, PocketHost *host)
    : m_engine(engine)
    , m_host(host)
    , m_settings(new Settings(settingsDir() + QStringLiteral("/settings.json"), this))
    , m_hotkey(new HotkeyWin(this))
{
    QQmlEngine::setObjectOwnership(this, QQmlEngine::CppOwnership);
    QDir().mkpath(stateDir());
    place();
    connect(m_hotkey, &HotkeyWin::pressed, this, &Pocket::toggle);
    connect(m_settings, &Settings::changed, this, &Pocket::applyHotkey);
    applyHotkey();

    QQmlComponent c(engine, QStringLiteral("Pocket"), QStringLiteral("PocketWindow"));
    QObject *o = c.createWithInitialProperties({ { QStringLiteral("pocket"), QVariant::fromValue(this) } });
    m_window = qobject_cast<QQuickWindow *>(o);
    if (!m_window) {
        qCritical() << "pocket: the window did not load:" << c.errorString();
        delete o;
        return;
    }
    new Surface(m_window);
}

Pocket::~Pocket()
{
    delete m_window;
}

void Pocket::applyHotkey()
{
    QString spec = m_hotkeyOverride.isEmpty() ? m_settings->hotkey() : m_hotkeyOverride;
    auto h = parseHotkey(spec);
    QString text;
    if (!h) {
        qWarning() << "pocket: not a hotkey:" << spec;
        m_hotkey->clear();
    } else if (!m_hotkey->set(*h)) {
        qWarning() << "pocket: the hotkey" << spec << "is taken by another app";
    } else {
        text = ::hotkeyText(*h);
        qInfo() << "pocket: hotkey" << spec;
    }
    if (text != m_hotkeyText) {
        m_hotkeyText = text;
        emit hotkeyChanged();
    }
}

void Pocket::setHotkey(const QString &spec)
{
    m_hotkeyOverride = spec.trimmed();
    applyHotkey();
}

void Pocket::setMotion(bool on)
{
    m_hostMotion = on;
    emit placed();
}

// Read at every open: the monitor, its scale, the accent and the
// transparency switch can all have changed while Pocket was closed.
void Pocket::place()
{
    m_area = Desktop::primaryWorkArea();
    m_scale = Desktop::primaryScale();
    m_accent = Desktop::accentColor();
    m_transparency = Desktop::transparencyOn();
    m_motion = Desktop::animationsOn();
    emit placed();
}

void Pocket::toggle()
{
    if (m_open) hide();
    else show();
}

void Pocket::show()
{
    if (!m_window) return;
    if (m_open) {
        Desktop::takeFocus(HWND(m_window->winId()));
        return;
    }
    place();
    Surface::refreshAll();
    m_open = true;
    emit openChanged();          // the QML shows the window and starts its motion
    Desktop::takeFocus(HWND(m_window->winId()));
}

void Pocket::hide()
{
    if (!m_open) return;
    m_open = false;
    emit openChanged();          // the QML runs its motion, then hides the window
}
