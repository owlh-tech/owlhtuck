#pragma once

#include "AppBar.h"
#include "Hooks.h"
#include "Clips.h"
#include "Motion.h"
#include "PocketHosting.h"
#include "Translations.h"
#include "StallWatch.h"
#include "StashBorders.h"
#include "Status.h"
#include "Store.h"
#include "TaskbarBadges.h"
#include "Touchpad.h"
#include <QWinEventNotifier>
#include "Tray.h"
#include "Updates.h"
#include "Version.h"
#include "Windows.h"

#include <QAbstractNativeEventFilter>
#include <QElapsedTimer>
#include <QObject>
#include <QPointer>
#include <QSet>
#include <QTimer>
#include <QVariant>
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>

class QSystemTrayIcon;
class QAction;
class QWindow;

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
    // Start at sign-in (Autostart.h): read from and written to the registry.
    Q_PROPERTY(bool autostart READ autostart WRITE setAutostart NOTIFY autostartChanged)
    // A Precision Touchpad is here, and Windows' 3-finger swipes are set to
    // "Nothing" so tuck's take effect (Touchpad.h). Read afresh by
    // refreshTouchpad.
    Q_PROPERTY(bool touchpad READ touchpad NOTIFY touchpadChanged)
    Q_PROPERTY(bool threeFingerFree READ threeFingerFree NOTIFY touchpadChanged)
    // This build's version (Version.h, from CMakeLists.txt), and the check
    // for a newer one (Updates.h), which asks only when told to.
    Q_PROPERTY(QString version READ version CONSTANT)
    Q_PROPERTY(QObject *updates READ updates CONSTANT)
    // The languages tuck-win has and the one in effect (Translations.h):
    // i18n.languages, i18n.language, i18n.systemLanguage().
    Q_PROPERTY(QObject *i18n READ i18n CONSTANT)
    // The shortcuts Windows refused to register, by binding id (another
    // program has the key). Known only while the mode is on.
    Q_PROPERTY(QStringList hotkeysTaken READ hotkeysTaken NOTIFY hotkeysTakenChanged)

public:
    explicit Backend(QObject *parent = nullptr);
    ~Backend() override;

    QVariantList monitors() const { return m_monitors; }
    QString stateDir() const { return m_store.dir(); }
    bool debug() const { return qEnvironmentVariableIsSet("TUCK_DEBUG"); }
    bool autostart() const;
    void setAutostart(bool on);
    bool touchpad() const { return m_touchpadSeen || m_touchpadKnown; }
    bool threeFingerFree() const { return m_threeFree; }
    Status *status() { return &m_status; }
    Tray *tray() { return &m_notifyArea; }
    QString version() const { return QStringLiteral(TUCK_VERSION); }
    QObject *updates() { return &m_updates; }
    QObject *i18n() { return &m_i18n; }
    Translations *translations() { return &m_i18n; }
    QStringList hotkeysTaken() const { return m_hotkeysTaken; }

    // ── QML → C++ ─────────────────────────────────────────────────────
    // Every eligible-looking top-level window and the monitors (Windows.h).
    Q_INVOKABLE QVariantMap snapshot();
    // One batch of moves, restores, maximizes and restacks (Windows::apply).
    Q_INVOKABLE void apply(const QVariantList &ops);
    // Phase 4: the same ops, animated.
    Q_INVOKABLE void animate(const QVariantList &ops, int ms);
    // The stashes that show as a strip at a shared edge (Clips.h): hwnd ->
    // [l, r, x, right], the part of the window that is its strip, in px
    // across its visible bounds, where on the screen the strip's left edge
    // is, and whether the shared edge is to its right.
    // One clipped now and not named is made whole. The change slides over
    // `ms`, in step with a move animated over the same time.
    Q_INVOKABLE void setClips(const QVariantMap &clips, int ms);
    // The gutters' AppBars, per monitor: [{ id, left, right }] (widths in
    // physical px, 0 for none); a monitor not listed gets none.
    Q_INVOKABLE void setGutters(const QVariantList &list);
    // What the trackers need: { enabled, byCenter, scale, zones: [{ x0, x1,
    // y0, y1, uy, fl, fr, left, right, byCenter? }], stashes: [hwnd],
    // tiles: [hwnd], tiling, borders, borderColors }. `tiles`: the windows
    // sharing the stage as tiles, with the setting `tiling` on. `borders` (the setting `stashColor` is
    // "border"): the stashes get their app's
    // colour as their window border, or the user's own for that program
    // (`borderColors`, lowercase exe -> "#rrggbb"; StashBorders.h). A
    // zone's own `byCenter` (its monitor is wide) stands over the global one.
    Q_INVOKABLE void setTracking(const QVariantMap &t);
    // The shortcuts (Settings.hotkeyList): [{ id, action, mods, vk, tile }],
    // registered while the mode is on; a hotkey sends `action`.
    Q_INVOKABLE void setHotkeys(const QVariantList &list);
    // Recording a shortcut in the settings window (Hooks::record): every
    // key pressed comes as keyRecorded and goes nowhere else. Ends by
    // itself after 30 s, should the window never say so.
    Q_INVOKABLE void recordKeys(bool on);
    // Whether Windows would give tuck this key now (RegisterHotKey, let go
    // at once). Asked while recording, when tuck's own are let go.
    Q_INVOKABLE bool hotkeyFree(int mods, int vk);
    Q_INVOKABLE void resetPointer();
    // With "activate a window by hovering over it" on, Windows puts the
    // pointer on a window picked with Alt+Tab, where the window is then: a
    // stash in its gutter. If it did (the pointer is on the window now, or
    // gets there in a moment), the pointer goes on to (x, y), where the
    // window is about to be, instead of staying behind on whatever takes
    // its place in the gutter. A pointer anywhere else is left alone.
    Q_INVOKABLE void carryPointer(const QString &hwnd, int x, int y);
    Q_INVOKABLE bool focus(const QString &hwnd);
    // A dialog's place, program and monitor (Windows::dialog), and a move
    // that leaves its size alone (Windows::moveOnly): how dialogs are
    // centred on their stage.
    Q_INVOKABLE QVariantMap dialogInfo(const QString &hwnd);
    Q_INVOKABLE void moveWindow(const QString &hwnd, int x, int y);
    // A window's title as it is now: the rail's window list keeps up with
    // tabs and folders while it is open.
    Q_INVOKABLE QString titleOf(const QString &hwnd) const;
    // The colour a stash has ("#rrggbb"): the user's own for its program,
    // else its icon's, as its border would get (StashBorders.h). For the
    // spines, with the setting `stashColor` on "spine".
    Q_INVOKABLE QString stashColor(const QString &hwnd);
    // Our overlays: no activation, never a candidate; `bottom` keeps one
    // under every other window.
    Q_INVOKABLE void initOverlay(QObject *window, bool bottom);
    Q_INVOKABLE QVariant readJson(const QString &name) { return m_store.read(name); }
    // Whether the file is there at all (unreadable counts): none means a
    // first start.
    Q_INVOKABLE bool hasJson(const QString &name) const;
    // Quit as the tray's Quit does, once the command that asked has its
    // answer (`tuck-win.exe quit`, the installer's).
    Q_INVOKABLE void quit();
    Q_INVOKABLE bool writeJson(const QString &name, const QVariant &v);
    Q_INVOKABLE void watchJson(const QString &name) { m_store.watch(name); }
    Q_INVOKABLE void openFile(const QString &name);
    Q_INVOKABLE void setTrayState(bool enabled, int count);
    // The `language` setting: "system" or a language's code (Translations.h).
    Q_INVOKABLE void setLanguage(const QString &setting) { m_i18n.use(setting); }
    // Windows Snap fights drops into the gutters, so it is off while the mode
    // is on. The user's own setting is kept in snap.json until it is put
    // back (mode off, quit, or the next start after a crash).
    Q_INVOKABLE void suppressSnap(bool on);
    // The taskbar, gone while the mode is on (setting `hideTaskbar`): set to
    // auto-hide so its space goes to the work area, then hidden outright and
    // hidden again whenever Explorer shows it, so it never slides up. The
    // user's auto-hide state is kept in taskbar.json until it is put back.
    Q_INVOKABLE void suppressTaskbar(bool on);
    // Explorer's taskbars, for the settings window's preview: one entry per
    // monitor that has one, { monitor (its id), edge (top | bottom | left |
    // right), size (its thickness, physical px), reserves (it takes its
    // room from the work area when it shows: false when the user's own
    // setting is auto-hide) }. Also while tuck hides it.
    Q_INVOKABLE QVariantList taskbars();
    // The rail's strip along the top (or the bottom) of each listed monitor:
    // [{ id, height }] (physical px, 0 for none); a monitor not listed gets
    // none. And where the shell put a monitor's strip: { x, y, w, h }, all 0
    // when it has none.
    Q_INVOKABLE void setTopBars(const QVariantList &list, bool bottom = false);
    Q_INVOKABLE QVariantMap topBar(const QString &id) const;
    // An overlay that needs the keyboard for a moment (a Wi-Fi password):
    // on, it can be activated and is; off, clicks leave focus alone again.
    Q_INVOKABLE void allowFocus(QObject *window, bool on);
    // Give a Qt window the native material beneath it (Surface.h).
    Q_INVOKABLE void attachSurface(QObject *window);
    // Open a piece of Windows' own shell: "start", "quick" (Quick Settings),
    // "notifications", "palette" (PowerToys Command Palette, or Start without
    // it). Works with the taskbar hidden. "pocket" toggles Pocket instead
    // (PocketHosting.h), on the monitor `monitorId` names (the rail whose
    // Start button was clicked; where Pocket opens by itself without one).
    // The others ignore `monitorId`: Windows opens them where it does.
    Q_INVOKABLE void openShell(const QString &what, const QString &monitorId = QString());
    // Pocket is hosted while `startButton` is "pocket" (PocketHosting.h);
    // `motion` is passed on to it.
    Q_INVOKABLE void hostPocket(bool on, bool motion, bool stashing) {
        m_pocket.setWanted(on && !tuckOff("pocket"), motion, stashing);
    }
    // TUCK_OFF (a comma list): parts of tuck left out, for finding which one
    // causes a misbehaviour (pocket, touchpad, borders; the hooks read it too).
    static bool tuckOff(const char *what) {
        return qEnvironmentVariable("TUCK_OFF").split(QLatin1Char(',')).contains(QLatin1String(what));
    }
    // Where Pocket opens: "cursor", "primary" or a monitor's key
    // (PocketHosting::setScreen).
    Q_INVOKABLE void setPocketScreen(const QString &screen) { m_pocket.setScreen(screen); }
    // A page of the Settings app ("" for its home, "sound", "bluetooth", ...).
    Q_INVOKABLE void openSettings(const QString &page);
    // The settings window (SettingsWindow.qml), before its first show: Mica
    // behind it and its title bar dark or light by App mode, kept current
    // when either changes. It gets `dpiScale` (its monitor's DPI / 96) and
    // `micaOn` (false: it paints itself solid) from here.
    Q_INVOKABLE void initSettingsWindow(QObject *window);
    // Shown, restored if minimized, and in front with the keyboard.
    Q_INVOKABLE void presentWindow(QObject *window);
    // Windows' touchpad setting afresh (the settings window, on activation).
    Q_INVOKABLE void refreshTouchpad();
    // The taskbar's buttons, read every 2 s while on (setting `badges`,
    // the mode on and something stashed; TaskbarBadges.h). taskbarBadges
    // brings what they say whenever it changes.
    Q_INVOKABLE void watchBadges(bool on) { m_badges.setOn(on); }

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

signals:
    // ── C++ → QML ─────────────────────────────────────────────────────
    void pointer(const QString &hwnd, const QString &where);
    void pressed(const QString &hwnd);
    void released();
    void dragHover(const QString &zone, int x, int y, const QString &hwnd, int cx, int cy, bool armed);
    void dragIdle();
    // A tile being resized by hand, as it goes: its visible rect now. The
    // newest only: rects the Qt thread had no time for are skipped.
    void tileResizing(const QString &hwnd, int x, int y, int w, int h);
    // { addr, x, y, moved, cx, cy, maxd, ax, ay, w0, h0, armed, resized, maximized0 }
    void dropped(const QVariantMap &d);
    // A stage window shaken while dragged.
    void shaken(const QString &hwnd);
    void hotkey(const QString &name);
    void hotkeysTakenChanged();
    // While recording (recordKeys): a key with the modifiers held, as
    // RegisterHotKey's flags (MOD_WIN 8, MOD_CONTROL 2, MOD_ALT 1, MOD_SHIFT 4).
    void keyRecorded(int mods, int vk);
    // A recording that ended without being told to (the 30 s ran out).
    void recordingEnded();
    void swap(const QString &hwnd);
    // A 3-finger swipe, lifted: "left" or "right", its movement in mm, y down.
    void touchSwipe(const QString &dir, double dx, double dy);
    void windowGone(const QString &hwnd, bool destroyed);
    void foreground(const QString &hwnd);
    void minimized(const QString &hwnd);
    void maximized(const QString &hwnd);
    // Picked in Windows' own switchers: its taskbar button, Alt+Tab or Task
    // View (Hooks::onForeground). `restored`: it was minimized.
    void picked(const QString &hwnd, bool restored);
    // A new app window shown (Hooks::onShown), and where the pointer was.
    void windowOpened(const QString &hwnd, int x, int y);
    // The window with the keyboard is on another monitor than it was, and
    // was not dragged there (Hooks::fgMoved): Win+Shift+Arrow.
    void monitorChanged(const QString &hwnd);
    // A dialog or settings-style window shown for the first time
    // (Hooks::onShown): the window that owns it ("" for none), and where the
    // pointer was.
    void dialogOpened(const QString &hwnd, const QString &owner, int x, int y);
    void titleChanged(const QString &hwnd, const QString &title);
    void fullscreen(const QString &monitor);
    // Windows opened, closed, minimized, restored or focused (throttled).
    void windowsChanged();
    // The first display event of a burst: displaysChanged follows once it
    // has settled. Windows is moving windows about meanwhile.
    void displaysChanging();
    void displaysChanged();
    void monitorsChanged();
    void fileChanged(const QString &name);
    // From a second `tuck-win.exe <name> [args]`, or the tray.
    void command(const QString &name, const QStringList &args);
    void anyPress(int x, int y);
    // Pocket's "Switch to" on a window: StashService puts it on the stage.
    void stageWindow(const QString &hwnd);
    // Open the settings window: the tray's Settings item, a double click on
    // the tray icon, or `tuck-win.exe settings` (StashService emits it).
    void showSettings();
    void autostartChanged();
    void touchpadChanged();
    // An app's name (a snapshot's `name`) or colour (stashColor) that was
    // not at hand when asked for is here now: ask again.
    void appsResolved();
    // What the taskbar's buttons say, when it changed (watchBadges):
    // [{ appId, name, badge }], one per app; `name` is the app's without
    // its window count, `badge` the unread count ("" for none, "99+").
    void taskbarBadges(const QVariantList &buttons);

private:
    void post(std::function<void()> fn);
    void buildTray();
    void refreshMonitors();
    void showTaskbars(bool show);
    void applySettingsLook();

    Windows m_win;
    Store m_store;
    std::unique_ptr<AppBars> m_bars;
    Hooks m_hooks;
    Touchpad m_touchpad;
    bool m_touchpadSeen = false, m_touchpadKnown = false, m_threeFree = false;
    // The listener runs only while Windows' 3-finger swipes are "Nothing":
    // listening in the background is what makes Windows' hover activation
    // set the pointer on each window it activates after a touchpad click.
    // Otherwise the swipes are Windows' (a custom shortcut, such as
    // Win+Alt+H / L, reaches tuck as keys) and tuck stays off the touchpad.
    bool m_listening = false;
    void listenTouchpad();
    // Windows' touchpad settings key, watched so a change there takes
    // effect at once.
    HKEY m_touchpadKey = nullptr;
    HANDLE m_touchpadEvent = nullptr;
    QWinEventNotifier *m_touchpadWatch = nullptr;
    void watchTouchpad();
    Motion m_motion{ &m_win };
    Clips m_clips;
    QSet<HWND> m_stashes;
    StashBorders m_borders{ [this](const QStringList &hwnds) {
        if (hwnds.isEmpty()) m_store.remove(QStringLiteral("borders.json"));
        else m_store.write(QStringLiteral("borders.json"), hwnds);
    } };
    // Where app names and icon colours are looked up (Windows::setLookups,
    // StashBorders::setLookups). After both: it ends before they do.
    SideThread m_lookups;
    QTimer m_bordersT;              // reasserts after a foreground change
    QElapsedTimer m_bordersSince;   // ... for this long
    QList<HWND> m_backdrops;
    QVariantList m_monitors;
    QTimer m_displayT;
    // TUCK_DEBUG only: notes when this thread was kept from its events.
    QTimer m_stallT;
    QElapsedTimer m_stallAt;
    std::unique_ptr<StallWatch> m_stall;
    QTimer m_windowsT;
    std::atomic<bool> m_windowsDue{ false };   // a windowsChanged is on its way
    // A tile's resize: the newest rect from the hook thread (guarded by
    // m_tileMx), and whether a tileResizing that will read it is on its way.
    struct TileRect { HWND hwnd = nullptr; int x = 0, y = 0, w = 0, h = 0; };
    std::mutex m_tileMx;
    TileRect m_tileRect;
    std::atomic<bool> m_tileDue{ false };
    QSystemTrayIcon *m_tray = nullptr;
    QAction *m_enableAct = nullptr;
    // The tray menu's other items, in the order made, and what the tooltip
    // says: written again when the language changes (retitleTray).
    QList<QAction *> m_trayActs;
    bool m_trayOn = false;
    int m_trayCount = -1;           // -1: nothing said yet
    void retitleTray();
    bool m_taskbarHidden = false;
    // The user's own Snap setting while tuck has Snap off (snap.json holds
    // it too).
    std::optional<bool> m_snapWas;
    QStringList m_hotkeysTaken;
    QTimer m_recordT;               // ends a recording nobody ended
    Status m_status;
    Tray m_notifyArea;
    Updates m_updates{ QStringLiteral(TUCK_VERSION) };
    Translations m_i18n{ m_store.dir() + QStringLiteral("/i18n") };
    QPointer<QWindow> m_settingsWin;
    PocketHosting m_pocket{ {
        [this](HWND h) { emit stageWindow(Windows::hex(h)); },
        [this](HWND h, bool left) {
            emit command(left ? QStringLiteral("left") : QStringLiteral("right"), { Windows::hex(h) });
        },
        [this](const QString &key) -> HMONITOR {
            for (const QVariant &v : m_win.monitors()) {
                const QVariantMap m = v.toMap();
                if (m.value("key").toString() == key) return Windows::monitorById(m.value("id").toString());
            }
            return nullptr;
        },
        [this](QQmlEngine *engine) { m_i18n.follow(engine); },
    } };
    // Last, so it stops before anything it reports to goes.
    TaskbarBadges m_badges{ [this](const QVariantList &buttons) {
        post([this, buttons] { emit taskbarBadges(buttons); });
    } };
};
