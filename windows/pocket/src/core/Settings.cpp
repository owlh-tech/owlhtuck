#include "Settings.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>

namespace {

const QString kHotkey = QStringLiteral("ctrl+shift+space");
const QString kCurrency = QStringLiteral("SEK");
const QString kWebSearch = QStringLiteral("https://www.google.com/search?q=%s");

} // namespace

Settings::Settings(const QString &path, QObject *parent) : QObject(parent), m_path(path)
{
    // Editors save in several steps (truncate, write, rename); read once the
    // file has been quiet for a moment.
    m_settle.setSingleShot(true);
    m_settle.setInterval(150);
    connect(&m_settle, &QTimer::timeout, this, [this] {
        load();
        watch();
        emit changed();
    });
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, [this] { m_settle.start(); });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] {
        bool appeared = QFile::exists(m_path) && !m_watcher.files().contains(m_path);
        watch();
        if (appeared) m_settle.start();
    });
    load();
    watch();
}

void Settings::load()
{
    m_o = {};
    QFile f(m_path);
    if (!f.open(QIODevice::ReadOnly)) return;
    QJsonParseError err;
    QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &err);
    if (err.error == QJsonParseError::NoError && doc.isObject()) m_o = doc.object();
}

// The file itself, and its folder so a file that appears (or is replaced by
// a rename) is noticed too. While the folder does not exist yet, the nearest
// one above it that does stands in, until the folder appears.
void Settings::watch()
{
    QString dir = QFileInfo(m_path).absolutePath();
    QString near = dir;
    while (!QFileInfo::exists(near) && QFileInfo(near).absolutePath() != near)
        near = QFileInfo(near).absolutePath();
    for (const QString &d : m_watcher.directories())
        if (d != near) m_watcher.removePath(d);
    if (QFileInfo::exists(near) && !m_watcher.directories().contains(near)) m_watcher.addPath(near);
    if (QFile::exists(m_path) && !m_watcher.files().contains(m_path)) m_watcher.addPath(m_path);
}

QString Settings::hotkey() const
{
    QString v = m_o.value(QStringLiteral("hotkey")).toString().trimmed();
    return v.isEmpty() ? kHotkey : v;
}

QString Settings::homeCurrency() const
{
    QString v = m_o.value(QStringLiteral("homeCurrency")).toString().trimmed().toUpper();
    static const QRegularExpression code(QStringLiteral("^[A-Z]{3}$"));
    return code.match(v).hasMatch() ? v : kCurrency;
}

QString Settings::webSearch() const
{
    QString v = m_o.value(QStringLiteral("webSearch")).toString().trimmed();
    return v.contains(QStringLiteral("%s")) && v.startsWith(QStringLiteral("http")) ? v : kWebSearch;
}

int Settings::recentCount() const
{
    QJsonValue v = m_o.value(QStringLiteral("recentCount"));
    return v.isDouble() ? qBound(0, v.toInt(), 20) : 5;
}

bool Settings::autostart() const
{
    QJsonValue v = m_o.value(QStringLiteral("autostart"));
    return v.isBool() && v.toBool();
}

void Settings::setValue(const QString &key, const QJsonValue &value)
{
    load();                         // keep whatever was edited by hand since
    m_o.insert(key, value);
    QDir().mkpath(QFileInfo(m_path).absolutePath());
    QSaveFile f(m_path);
    if (f.open(QIODevice::WriteOnly)) {
        f.write(QJsonDocument(m_o).toJson(QJsonDocument::Indented));
        f.commit();
    }
    watch();
    // Applied now, not when the watcher notices: on the first write there was
    // no file, or even folder, being watched yet.
    m_settle.stop();
    emit changed();
}
