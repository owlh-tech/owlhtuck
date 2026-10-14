#pragma once

#include <QColor>
#include <QObject>
#include <QRect>
#include <windows.h>

class HotkeyWin;
class QQmlEngine;
class QQuickWindow;
class Settings;

// What a host can do for Pocket. Standalone: no host, these actions are hidden.
struct PocketHost
{
    virtual ~PocketHost() = default;
    virtual void showWindow(HWND) = 0;            // bring to the stage
    virtual void stashWindow(HWND, bool left) = 0;
};

// Pocket itself: the window, its hotkey and its settings. The standalone app
// and a host (wintuck) both create one of these from the library; the
// window's QML sees it as its `pocket` property. The creator owns it, and
// the engine must outlive it.
class Pocket : public QObject
{
    Q_OBJECT
    Q_PROPERTY(bool open READ isOpen NOTIFY openChanged)
    Q_PROPERTY(qreal scale READ scale NOTIFY placed)
    Q_PROPERTY(QRect area READ area NOTIFY placed)               // the primary work area, physical px
    Q_PROPERTY(QColor accent READ accent NOTIFY placed)
    Q_PROPERTY(bool transparency READ transparency NOTIFY placed)
    Q_PROPERTY(bool motion READ motion NOTIFY placed)
    Q_PROPERTY(QString hotkeyText READ hotkeyText NOTIFY hotkeyChanged)

public:
    explicit Pocket(QQmlEngine *engine, PocketHost *host = nullptr);
    ~Pocket() override;

    Q_INVOKABLE void toggle();
    Q_INVOKABLE void show();
    Q_INVOKABLE void hide();

    // Overrides the settings file's hotkey (a host passes its own setting
    // through). An empty spec goes back to the settings file's.
    void setHotkey(const QString &spec);
    // A host's own switch for motion, on top of Windows' animation setting.
    void setMotion(bool on);

    Settings *settings() const { return m_settings; }
    static QString settingsDir();   // %APPDATA%\pocket
    static QString stateDir();      // %LOCALAPPDATA%\pocket

    bool isOpen() const { return m_open; }
    qreal scale() const { return m_scale; }
    QRect area() const { return m_area; }
    QColor accent() const { return m_accent; }
    bool transparency() const { return m_transparency; }
    bool motion() const { return m_motion && m_hostMotion; }
    QString hotkeyText() const { return m_hotkeyText; }

signals:
    void openChanged();
    void placed();
    void hotkeyChanged();

private:
    void applyHotkey();
    void place();

    QQmlEngine *m_engine;
    PocketHost *m_host;
    Settings *m_settings;
    HotkeyWin *m_hotkey;
    QQuickWindow *m_window = nullptr;
    QString m_hotkeyOverride;
    QString m_hotkeyText;
    bool m_open = false;
    qreal m_scale = 1.0;
    QRect m_area;
    QColor m_accent;
    bool m_transparency = true;
    bool m_motion = true;
    bool m_hostMotion = true;
};
