#pragma once

#include "AppBar.h"
#include "Hooks.h"
#include "Motion.h"
#include "Store.h"
#include "Windows.h"

#include <QAbstractNativeEventFilter>
#include <QObject>
#include <QSet>
#include <QTimer>
#include <QVariant>
#include <memory>

class QSystemTrayIcon;
class QAction;

// The one object QML sees. Signals carry what happened (from Hooks and the
// shell); Q_INVOKABLEs carry out what StashService decided. Backend itself
// decides nothing: the same rule as in tuck, one owner, and the owner is
// StashService.
class Backend : public QObject, public QAbstractNativeEventFilter
{
    Q_OBJECT
    Q_PROPERTY(QVariantList monitors READ monitors NOTIFY monitorsChanged)
    Q_PROPERTY(QString stateDir READ stateDir CONSTANT)
    // TUCK_DEBUG set: the hooks and the service log what they see.
    Q_PROPERTY(bool debug READ debug CONSTANT)

public:
    explicit Backend(QObject *parent = nullptr);
    ~Backend() override;

    QVariantList monitors() const { return m_monitors; }
    QString stateDir() const { return m_store.dir(); }
    bool debug() const { return qEnvironmentVariableIsSet("TUCK_DEBUG"); }

    // ── QML → C++ ─────────────────────────────────────────────────────
    // Every eligible-looking top-level window and the monitors (Windows.h).
    Q_INVOKABLE QVariantMap snapshot();
    // One batch of moves, restores, maximizes and restacks (Windows::apply).
    Q_INVOKABLE void apply(const QVariantList &ops);
    // Phase 4: the same ops, animated.
    Q_INVOKABLE void animate(const QVariantList &ops, int ms);
    // AppBar widths on the primary, physical px; 0 removes one.
    Q_INVOKABLE void setGutters(int left, int right);
    // What the trackers need: { enabled, byCenter, scale, zones: [{ x0, x1,
    // y0, y1, uy, fl, fr, left, right }], stashes: [hwnd] }.
    Q_INVOKABLE void setTracking(const QVariantMap &t);
    Q_INVOKABLE void resetPointer();
    Q_INVOKABLE bool focus(const QString &hwnd);
    // Our overlays: no activation, never a candidate; `bottom` keeps one
    // under every other window.
    Q_INVOKABLE void initOverlay(QObject *window, bool bottom);
    Q_INVOKABLE QVariant readJson(const QString &name) { return m_store.read(name); }
    Q_INVOKABLE bool writeJson(const QString &name, const QVariant &v);
    Q_INVOKABLE void watchJson(const QString &name) { m_store.watch(name); }
    Q_INVOKABLE void openFile(const QString &name);
    Q_INVOKABLE void setTrayState(bool enabled, int count);
    // Windows Snap fights drops into the gutters, so it is off while the mode
    // is on. The user's own setting is kept in snap.json until it is put
    // back (mode off, quit, or the next start after a crash).
    Q_INVOKABLE void suppressSnap(bool on);
    // The taskbar, gone while the mode is on (setting `hideTaskbar`): set to
    // auto-hide so its space goes to the work area, then hidden outright and
    // hidden again whenever Explorer shows it, so it never slides up. The
    // user's auto-hide state is kept in taskbar.json until it is put back.
    Q_INVOKABLE void suppressTaskbar(bool on);

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

signals:
    // ── C++ → QML ─────────────────────────────────────────────────────
    void pointer(const QString &hwnd, const QString &where);
    void pressed(const QString &hwnd);
    void released();
    void dragHover(const QString &zone, int x, int y, const QString &hwnd, int cx, int cy, bool armed);
    void dragIdle();
    // { addr, x, y, moved, cx, cy, maxd, ax, ay, w0, h0, armed, resized, maximized0 }
    void dropped(const QVariantMap &d);
    void hotkey(const QString &name);
    void swap(const QString &hwnd);
    void windowGone(const QString &hwnd, bool destroyed);
    void foreground(const QString &hwnd);
    void minimized(const QString &hwnd);
    void maximized(const QString &hwnd);
    void titleChanged(const QString &hwnd, const QString &title);
    void fullscreen(const QString &monitor);
    void displaysChanged();
    void monitorsChanged();
    void fileChanged(const QString &name);
    // From a second `tuck-win.exe <name> [args]`, or the tray.
    void command(const QString &name, const QStringList &args);

private:
    void post(std::function<void()> fn);
    void buildTray();

    Windows m_win;
    Store m_store;
    std::unique_ptr<AppBars> m_bars;
    Hooks m_hooks;
    Motion m_motion{ &m_win };
    QSet<HWND> m_stashes;
    QList<HWND> m_backdrops;
    QVariantList m_monitors;
    QTimer m_displayT;
    QSystemTrayIcon *m_tray = nullptr;
    QAction *m_enableAct = nullptr;
    bool m_taskbarHidden = false;
    void showTaskbars(bool show);
};
