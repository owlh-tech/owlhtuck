#include "Backend.h"
#include "Autostart.h"
#include "Mica.h"
#include "Surface.h"

#include <QAction>
#include <QApplication>
#include <QDesktopServices>
#include <QFileInfo>
#include <QJSValue>
#include <QMenu>
#include <QPainter>
#include <QScreen>
#include <QSystemTrayIcon>
#include <QTimer>
#include <QUrl>
#include <QWindow>
#include <dwmapi.h>
#include <shellapi.h>
#include <algorithm>

namespace {

// Tray icon: the Mac app's owl, white on a dark taskbar and black on a light
// one, as the shell's own icons are. Off draws it faded.
QIcon trayIcon(bool on, bool lightTaskbar)
{
    QImage owl(QStringLiteral(":/assets/tray-owl.png"));
    owl = owl.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    QPainter p(&owl);
    p.setCompositionMode(QPainter::CompositionMode_SourceIn);
    p.fillRect(owl.rect(), lightTaskbar ? Qt::black : Qt::white);
    p.end();
    // Each size scaled from the 64 px source, so 125 to 200 % stay crisp.
    QIcon icon;
    for (int s : { 16, 20, 24, 32, 40, 48, 64 }) {
        QPixmap pm(s, s);
        pm.fill(Qt::transparent);
        QPainter q(&pm);
        q.setRenderHint(QPainter::SmoothPixmapTransform);
        q.setOpacity(on ? 1.0 : 140 / 255.0);
        q.drawImage(QRect(0, 0, s, s), owl.scaled(s, s, Qt::KeepAspectRatio, Qt::SmoothTransformation));
        q.end();
        icon.addPixmap(pm);
    }
    return icon;
}

} // namespace

Backend::Backend(QObject *parent) : QObject(parent)
{
    qApp->installNativeEventFilter(this);

    // Borders a crash left coloured go back to Windows' own; the stashes
    // still stashed get theirs again with the service's first tracking.
    StashBorders::restore(m_store.read(QStringLiteral("borders.json")).toStringList());
    m_store.remove(QStringLiteral("borders.json"));
    // An app that sets its own border colour (Windows Terminal and Claude, on
    // every activation and deactivation) paints over a stash's, measured some
    // 35 ms after the foreground changed. So for a while after each change
    // the colours are set again every 10 ms: the app's own shows a frame at
    // most, where one late pass left it up for 300 ms (a flash on every peek).
    m_bordersT.setTimerType(Qt::PreciseTimer);
    m_bordersT.setInterval(10);
    connect(&m_bordersT, &QTimer::timeout, this, [this] {
        m_borders.reassert();
        if (m_bordersSince.elapsed() > 700) m_bordersT.stop();
    });
    if (!tuckOff("borders")) connect(this, &Backend::foreground, this, [this] {
        m_borders.reassert();
        m_bordersSince.start();
        m_bordersT.start();
    });

    // Names and colours that take the shell long come after they were
    // asked for; whoever shows them asks again.
    auto later = [this](std::function<void()> fn) { post(std::move(fn)); };
    m_win.setLookups(&m_lookups, later, [this] { emit appsResolved(); });
    m_borders.setLookups(&m_lookups, later, [this] { emit appsResolved(); });

    m_displayT.setSingleShot(true);
    m_displayT.setInterval(150);
    connect(&m_displayT, &QTimer::timeout, this, [this] {
        QElapsedTimer t;
        t.start();
        refreshMonitors();
        if (debug() && t.elapsed() > 100) qWarning("[slow] refreshMonitors %lld ms", t.elapsed());
        emit displaysChanged();
    });
    // A tick every 100 ms: one that comes much later means this thread was
    // held up (and with it the service, the rails and Pocket).
    if (debug()) {
        m_stall = std::make_unique<StallWatch>();
        m_stallT.setInterval(100);
        m_stallAt.start();
        connect(&m_stallT, &QTimer::timeout, this, [this] {
            m_stall->beat();
            const qint64 gap = m_stallAt.restart();
            const QStringList looks = m_stall->take();
            if (gap <= 500) return;
            qWarning("[slow] main thread held up %lld ms", gap);
            for (const QString &l : looks) qWarning("[slow]   %s", qPrintable(l));
        });
        m_stallT.start();
    }
    // The names go at once, not when the burst has settled: a monitor
    // swapped for another on the same output keeps its GDI name, and a
    // snapshot meanwhile would hand the service the old one's key (and with
    // it the old one's on or off).
    // With TUCK_DEBUG, what started a burst (the first of it only).
    auto displays = [this](const char *why) {
        if (!m_displayT.isActive()) {
            if (debug()) qWarning("[display] change: %s", why);
            emit displaysChanging();
        }
        m_win.forgetMonitorNames();
        m_displayT.start();
    };
    connect(qApp, &QGuiApplication::screenAdded, this, [displays] { displays("screen added"); });
    connect(qApp, &QGuiApplication::screenRemoved, this, [displays] { displays("screen removed"); });
    connect(qApp, &QGuiApplication::primaryScreenChanged, this, [displays] { displays("primary changed"); });

    m_bars = std::make_unique<AppBars>(AppBars::Events{
        [displays] { displays("appbar window (display, dpi, work area or explorer)"); },
        [this](const QString &cmd) {
            QStringList parts = cmd.split(' ', Qt::SkipEmptyParts);
            if (!parts.isEmpty()) emit command(parts.takeFirst(), parts);
        },
        [this] { m_status.refreshPower(); },
        [this] {
            m_status.refreshTheme();
            Surface::refreshAll();
            // The tray owl follows the taskbar: black on a light one.
            if (m_tray) m_tray->setIcon(trayIcon(m_enableAct->isChecked(), Surface::lightOn()));
        },
    });
    m_monitors = m_win.monitors();

    connect(&m_store, &Store::changed, this, &Backend::fileChanged);

    auto H = [](HWND h) { return h ? Windows::hex(h) : QString(); };
    Hooks::Events ev;
    ev.pointer = [=](HWND h, const QString &w) { post([=] { emit pointer(H(h), w); }); };
    ev.pressed = [=](HWND h) { post([=] { emit pressed(H(h)); }); };
    ev.released = [=] { post([=] { emit released(); }); };
    ev.dragHover = [=](const QString &z, int x, int y, HWND h, int cx, int cy, bool armed) {
        post([=] { emit dragHover(z, x, y, H(h), cx, cy, armed); });
    };
    ev.dragBegin = [=](HWND h) { post([=] { m_motion.cancel(h); }); };   // in the hand now
    ev.dragIdle = [=] { post([=] { emit dragIdle(); }); };
    // The other tiles are moved on every one of these, so they must not
    // queue up behind a busy Qt thread: one is on its way at most, and it
    // carries the newest rect.
    ev.tileResizing = [=](HWND h, int x, int y, int w, int ht) {
        {
            std::lock_guard<std::mutex> g(m_tileMx);
            m_tileRect = { h, x, y, w, ht };
        }
        if (m_tileDue.exchange(true)) return;
        post([=] {
            m_tileDue = false;
            TileRect r;
            {
                std::lock_guard<std::mutex> g(m_tileMx);
                r = m_tileRect;
            }
            emit tileResizing(H(r.hwnd), r.x, r.y, r.w, r.h);
        });
    };
    ev.dropped = [=](const Hooks::Drop &o) {
        QVariantMap m{ { "addr", H(o.hwnd) }, { "x", o.x }, { "y", o.y }, { "moved", o.moved },
                       { "cx", o.cx }, { "cy", o.cy }, { "maxd", o.maxd }, { "ax", o.ax }, { "ay", o.ay },
                       { "w0", o.w0 }, { "h0", o.h0 }, { "armed", o.armed }, { "resized", o.resized },
                       { "maximized0", o.maximized0 } };
        post([=] { emit dropped(m); });
    };
    ev.shaken = [=](HWND h) { post([=] { emit shaken(H(h)); }); };
    ev.hotkey = [=](const QString &n) { post([=] { emit hotkey(n); }); };
    ev.hotkeysTaken = [=](const QStringList &ids) {
        post([=] {
            if (ids == m_hotkeysTaken) return;
            m_hotkeysTaken = ids;
            emit hotkeysTakenChanged();
        });
    };
    ev.recorded = [=](UINT mods, UINT vk) { post([=] { emit keyRecorded(int(mods), int(vk)); }); };
    m_recordT.setSingleShot(true);
    m_recordT.setInterval(30000);
    connect(&m_recordT, &QTimer::timeout, this, [this] {
        m_hooks.record(false);
        emit recordingEnded();
    });
    ev.swap = [=](HWND h) { post([=] { emit swap(H(h)); }); };
    ev.gone = [=](HWND h, bool destroyed) { post([=] { emit windowGone(H(h), destroyed); }); };
    ev.foreground = [=](HWND h) { post([=] { emit foreground(H(h)); }); };
    ev.minimized = [=](HWND h) { post([=] { emit minimized(H(h)); }); };
    ev.picked = [=](HWND h, bool restored) { post([=] { emit picked(H(h), restored); }); };
    ev.maximized = [=](HWND h) { post([=] { emit maximized(H(h)); }); };
    ev.opened = [=](HWND h, int x, int y) { post([=] { emit windowOpened(H(h), x, y); }); };
    ev.moved = [=](HWND h) { post([=] { emit monitorChanged(H(h)); }); };
    ev.dialog = [=](HWND h, HWND owner, int x, int y) {
        post([=] { emit dialogOpened(H(h), owner ? H(owner) : QString(), x, y); });
    };
    ev.title = [=](HWND h, const QString &t) { post([=] { emit titleChanged(H(h), t); }); };
    // At most one windowsChanged per beat, however busy the event stream;
    // the flag keeps the hook thread from posting once per event meanwhile.
    m_windowsT.setSingleShot(true);
    m_windowsT.setInterval(120);
    connect(&m_windowsT, &QTimer::timeout, this, [this] {
        m_windowsDue = false;
        emit windowsChanged();
    });
    ev.windows = [=] {
        if (!m_windowsDue.exchange(true)) post([=] { m_windowsT.start(); });
    };
    ev.fullscreen = [=](const QString &m) { post([=] { emit fullscreen(m); }); };
    // Quick Settings opened while the taskbar is hidden comes up without
    // focus, and a flyout without focus never closes on a click elsewhere.
    ev.flyoutShown = [=](HWND h) { post([=] { if (GetForegroundWindow() != h) m_win.focus(h); }); };
    ev.anyPress = [=](int x, int y) { post([=] { emit anyPress(x, y); }); };
    ev.taskbarShown = [=] { post([=] { if (m_taskbarHidden) showTaskbars(false); }); };
    ev.log = [=](const QString &s) { post([=] { qWarning("[hooks] %s", qPrintable(s)); }); };
    m_hooks.start(std::move(ev));

    refreshTouchpad();
    listenTouchpad();
    watchTouchpad();

    buildTray();
}

Backend::~Backend()
{
    m_clips.release();       // no stash stays hidden behind its strip without us
    m_borders.clear();
    m_win.setPeek(true);
    suppressSnap(false);
    suppressTaskbar(false);
    m_hooks.stop();
    m_touchpad.stop();
    delete m_touchpadWatch;
    m_touchpadWatch = nullptr;
    if (m_touchpadKey) RegCloseKey(m_touchpadKey);
    if (m_touchpadEvent) CloseHandle(m_touchpadEvent);
    m_bars.reset();
    m_pocket.setWanted(false, false, false);   // its windows go while the app is still whole
    qApp->removeNativeEventFilter(this);
    // The menu is a widget, so it has no QObject parent: it goes after the icon.
    if (m_tray) {
        QMenu *menu = m_tray->contextMenu();
        delete m_tray;
        m_tray = nullptr;
        delete menu;
    }
}

void Backend::post(std::function<void()> fn)
{
    QMetaObject::invokeMethod(this, std::move(fn), Qt::QueuedConnection);
}

QVariantMap Backend::snapshot()
{
    QElapsedTimer t;
    t.start();
    QVariantMap s = m_win.snapshot(m_stashes);
    if (debug() && t.elapsed() > 100) qWarning("[slow] snapshot %lld ms", t.elapsed());
    return s;
}

void Backend::apply(const QVariantList &ops)
{
    QElapsedTimer t;
    t.start();
    m_motion.cancelMoves(ops);
    m_clips.follow(0);
    m_win.apply(ops);
    if (debug() && t.elapsed() > 100) qWarning("[slow] apply of %d ops %lld ms", int(ops.size()), t.elapsed());
}

void Backend::animate(const QVariantList &ops, int ms)
{
    m_clips.follow(ms);      // the clipped stashes' pictures go with their windows
    m_motion.animate(ops, ms);
}

void Backend::setClips(const QVariantMap &clips, int ms)
{
    QHash<HWND, Clips::Range> want;
    for (auto it = clips.cbegin(); it != clips.cend(); ++it) {
        HWND h = Windows::fromHex(it.key());
        QVariant v = it.value();
        if (v.metaType() == QMetaType::fromType<QJSValue>()) v = v.value<QJSValue>().toVariant();
        const QVariantList r = v.toList();
        if (!h || r.size() != 4 || r[1].toInt() <= r[0].toInt()) continue;
        want.insert(h, { r[0].toInt(), r[1].toInt(), r[2].toInt(), r[3].toInt() != 0 });
    }
    m_clips.set(want, ms);
}

namespace {

// A JS object in a list handed to a QVariantList parameter can arrive as a
// QJSValue rather than a map.
QVariantMap entry(const QVariant &v)
{
    return v.metaType() == QMetaType::fromType<QJSValue>() ? v.value<QJSValue>().toVariant().toMap() : v.toMap();
}

} // namespace

void Backend::setGutters(const QVariantList &list)
{
    QMap<QString, std::pair<int, int>> widths;
    for (const QVariant &v : list) {
        QVariantMap m = entry(v);
        QString id = m.value("id").toString();
        if (!id.isEmpty()) widths.insert(id, { std::max(0, m.value("left").toInt()), std::max(0, m.value("right").toInt()) });
    }
    if (!m_bars->setSides(widths) && debug()) qWarning("[slow] gutters: Explorer is busy, going on without it");
    refreshMonitors();
}

// The monitors afresh, with the gutters where the shell has them now (it
// can move them on its own: a display change, the taskbar moving).
void Backend::refreshMonitors()
{
    m_win.setAppBarRects(m_bars->sideRects());
    QVariantList m = m_win.monitors();
    if (m != m_monitors) { m_monitors = m; emit monitorsChanged(); }
}

void Backend::setTracking(const QVariantMap &t)
{
    Hooks::Tracking k;
    k.enabled = t.value("enabled").toBool();
    k.byCenter = t.value("byCenter", true).toBool();
    k.shake = t.value("shake", true).toBool();
    k.scale = t.value("scale", 1.0).toDouble();
    for (const QVariant &v : t.value("zones").toList()) {
        QVariantMap z = v.toMap();
        // Each zone's own sides: a monitor's gutters are its own (inner
        // edges, compact or wide), never the primary's.
        k.zones.push_back({ z["x0"].toInt(), z["x1"].toInt(), z["y0"].toInt(), z["y1"].toInt(), z["uy"].toInt(),
                            z["fl"].toInt(), z["fr"].toInt(), z["left"].toBool(), z["right"].toBool(),
                            z.value("byCenter", k.byCenter).toBool() });
    }
    m_stashes.clear();
    for (const QVariant &v : t.value("stashes").toList()) {
        HWND h = Windows::fromHex(v.toString());
        if (h) { m_stashes.insert(h); k.stashes.insert(h); }
    }
    for (const QVariant &v : t.value("tiles").toList()) {
        if (HWND h = Windows::fromHex(v.toString())) k.tiles.insert(h);
    }
    k.tiling = t.value("tiling", false).toBool();
    m_hooks.setTracking(k);
    m_win.setPeek(!k.enabled);
    StashBorders::Overrides own;
    const QVariantMap colours = t.value("borderColors").toMap();
    for (auto it = colours.cbegin(); it != colours.cend(); ++it) {
        const QColor c = QColor::fromString(it.value().toString());
        if (c.isValid()) own.insert(it.key().toLower(), c);
    }
    m_borders.sync(m_stashes, t.value("borders", true).toBool(), own);
}

void Backend::setHotkeys(const QVariantList &list)
{
    std::vector<Hooks::Binding> out;
    for (const QVariant &v : list) {
        const QVariantMap m = entry(v);
        const QString id = m.value("id").toString(), action = m.value("action").toString();
        if (id.isEmpty() || action.isEmpty()) continue;
        out.push_back({ id, action, UINT(m.value("mods").toInt()), UINT(m.value("vk").toInt()), m.value("tile").toBool() });
    }
    m_hooks.setHotkeys(std::move(out));
}

void Backend::recordKeys(bool on)
{
    if (on) m_recordT.start();
    else m_recordT.stop();
    m_hooks.record(on);
}

bool Backend::hotkeyFree(int mods, int vk)
{
    // An id no binding uses (they count from 1), on this thread's queue.
    constexpr int probe = 0xBFFF;
    if (!vk || !RegisterHotKey(nullptr, probe, UINT(mods) | MOD_NOREPEAT, UINT(vk))) return false;
    UnregisterHotKey(nullptr, probe);
    return true;
}

void Backend::resetPointer() { m_hooks.resetPointer(); }

void Backend::carryPointer(const QString &hwnd, int x, int y)
{
    BOOL tracking = FALSE;
    RECT was;
    if (!SystemParametersInfoW(SPI_GETACTIVEWINDOWTRACKING, 0, &tracking, 0) || !tracking
            || !GetWindowRect(Windows::fromHex(hwnd), &was)) return;
    auto carry = [this, hwnd, was, x, y] {
        POINT p;
        if (!GetCursorPos(&p) || !PtInRect(&was, p)) return false;
        if (debug()) qWarning("[pointer] tuck carries it from %ld %ld to %d %d with %s", p.x, p.y, x, y, qPrintable(hwnd));
        SetCursorPos(x, y);
        return true;
    };
    // Windows may move it just after it reports the window in front.
    if (!carry()) QTimer::singleShot(80, this, [carry] { carry(); });
}

void Backend::refreshTouchpad()
{
    bool known = Touchpad::present(), free = Touchpad::threeFingerFree();
    if (known == m_touchpadKnown && free == m_threeFree) return;
    m_touchpadKnown = known;
    m_threeFree = free;
    listenTouchpad();
    emit touchpadChanged();
}

void Backend::listenTouchpad()
{
    const bool want = m_threeFree && !tuckOff("touchpad");
    if (want == m_listening) return;
    m_listening = want;
    if (debug()) qWarning("[touchpad] listener %s", want ? "on" : "off (Windows has the swipes)");
    if (!want) { m_touchpad.stop(); return; }
    m_touchpad.start({
        [=](bool left, double dx, double dy) {
            post([=] { emit touchSwipe(left ? QStringLiteral("left") : QStringLiteral("right"), dx, dy); });
        },
        [=] { post([=] { if (!m_touchpadSeen) { m_touchpadSeen = true; emit touchpadChanged(); } }); },
        [=](const QString &s) { post([=] { qWarning("[touchpad] %s", qPrintable(s)); }); },
    });
}

// RegNotifyChangeKeyValue fires once per arming: re-armed on every change.
void Backend::watchTouchpad()
{
    if (!m_touchpadKey
        && RegOpenKeyExW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\PrecisionTouchPad",
                         0, KEY_NOTIFY, &m_touchpadKey) != ERROR_SUCCESS) {
        m_touchpadKey = nullptr;
        return;
    }
    if (!m_touchpadEvent) {
        m_touchpadEvent = CreateEventW(nullptr, FALSE, FALSE, nullptr);
        m_touchpadWatch = new QWinEventNotifier(m_touchpadEvent, this);
        connect(m_touchpadWatch, &QWinEventNotifier::activated, this, [this] {
            watchTouchpad();
            refreshTouchpad();
        });
    }
    RegNotifyChangeKeyValue(m_touchpadKey, FALSE, REG_NOTIFY_CHANGE_LAST_SET, m_touchpadEvent, TRUE);
}

bool Backend::focus(const QString &hwnd) { return m_win.focus(Windows::fromHex(hwnd)); }

QVariantMap Backend::dialogInfo(const QString &hwnd) { return m_win.dialog(Windows::fromHex(hwnd)); }

void Backend::moveWindow(const QString &hwnd, int x, int y) { Windows::moveOnly(Windows::fromHex(hwnd), x, y); }

bool Backend::hasJson(const QString &name) const { return QFileInfo::exists(m_store.path(name)); }

void Backend::quit() { QTimer::singleShot(0, qApp, &QCoreApplication::quit); }

// Another process's window: Windows answers from its own copy of the title,
// without asking the window, so a hung one can't hold the rail up.
QString Backend::titleOf(const QString &hwnd) const
{
    wchar_t t[512];
    int n = GetWindowTextW(Windows::fromHex(hwnd), t, 512);
    return QString::fromWCharArray(t, n > 0 ? n : 0);
}

QString Backend::stashColor(const QString &hwnd)
{
    HWND h = Windows::fromHex(hwnd);
    const QColor c = h && IsWindow(h) ? m_borders.colourFor(h) : QColor();
    return c.isValid() ? c.name() : QString();
}

void Backend::initOverlay(QObject *window, bool bottom)
{
    auto *w = qobject_cast<QWindow *>(window);
    if (!w) return;
    HWND h = HWND(w->winId());
    w->setProperty("_q_showWithoutActivating", true);
    SetWindowLongW(h, GWL_EXSTYLE, GetWindowLongW(h, GWL_EXSTYLE) | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW);
    BOOL yes = TRUE;
    DwmSetWindowAttribute(h, DWMWA_TRANSITIONS_FORCEDISABLED, &yes, sizeof(yes));
    DwmSetWindowAttribute(h, DWMWA_EXCLUDED_FROM_PEEK, &yes, sizeof(yes));
    if (bottom && !m_backdrops.contains(h)) {
        m_backdrops.append(h);
        m_win.setBackdrops(m_backdrops);
        connect(w, &QObject::destroyed, this, [this, h] {
            m_backdrops.removeAll(h);
            m_win.setBackdrops(m_backdrops);
        });
        SetWindowPos(h, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
}

// A bottom overlay stays under every window: whatever asks to move it in the
// z-order, it goes to the bottom.
bool Backend::nativeEventFilter(const QByteArray &type, void *message, qintptr *)
{
    if (type != "windows_generic_MSG") return false;
    auto *m = static_cast<MSG *>(message);
    // The settings window moved to a monitor with another DPI: it draws in
    // physical px, so it scales its content itself.
    if (m->message == WM_DPICHANGED && m_settingsWin && m->hwnd == HWND(m_settingsWin->winId()))
        m_settingsWin->setProperty("dpiScale", HIWORD(m->wParam) / 96.0);
    if (m->message == WM_WINDOWPOSCHANGING && m_backdrops.contains(m->hwnd)) {
        auto *wp = reinterpret_cast<WINDOWPOS *>(m->lParam);
        wp->hwndInsertAfter = HWND_BOTTOM;
        wp->flags &= ~SWP_NOZORDER;
    }
    return false;
}

// A JS object handed to a QVariant parameter arrives as a QJSValue.
bool Backend::writeJson(const QString &name, const QVariant &v)
{
    return m_store.write(name, v.metaType() == QMetaType::fromType<QJSValue>() ? v.value<QJSValue>().toVariant() : v);
}

namespace {

// Snap (Windows' window arranging) on or off; true once Windows reads it
// back so. Windows documents the value in pvParam. It went in uiParam here
// before, and the restore then left Snap off, so tuck's own "off" was what
// the next start saved as the user's setting. Should a Windows take it in
// uiParam after all, that form is tried second.
bool setWinArranging(bool on)
{
    auto is = [on] {
        BOOL cur = !on;
        return SystemParametersInfoW(SPI_GETWINARRANGING, 0, &cur, 0) && bool(cur) == on;
    };
    const UINT how = SPIF_UPDATEINIFILE | SPIF_SENDCHANGE;
    SystemParametersInfoW(SPI_SETWINARRANGING, 0, reinterpret_cast<PVOID>(INT_PTR(on)), how);
    if (is()) return true;
    SystemParametersInfoW(SPI_SETWINARRANGING, on, nullptr, how);
    return is();
}

} // namespace

void Backend::suppressSnap(bool on)
{
    const QString name = QStringLiteral("snap.json");
    const QVariantMap saved = m_store.read(name).toMap();
    // The file first (it outlives a crash), else what this run saw: the file
    // may not have been written, or was deleted meanwhile.
    if (saved.contains("winArranging")) m_snapWas = saved.value("winArranging").toBool();
    if (on) {
        // Saved once only, before Snap is first switched off: read again
        // later (a second suppress, a start after a crash) it would be
        // tuck's own "off".
        if (!m_snapWas) {
            BOOL cur = TRUE;
            SystemParametersInfoW(SPI_GETWINARRANGING, 0, &cur, 0);
            m_snapWas = bool(cur);
        }
        if (!saved.contains("winArranging")) m_store.write(name, QVariantMap{ { "winArranging", *m_snapWas } });
        if (!setWinArranging(false)) qWarning("[snap] Windows did not switch Snap off");
    } else if (m_snapWas) {
        // The file goes only once the setting is back: otherwise the next
        // start tries again.
        if (!setWinArranging(*m_snapWas)) {
            qWarning("[snap] Windows did not put Snap back %s", *m_snapWas ? "on" : "off");
            return;
        }
        m_store.remove(name);
        m_snapWas.reset();
    }
}

// Asked of Explorer without waiting for it (ShowWindowAsync): it takes its
// time when it is busy, which is when it shows its taskbar again.
void Backend::showTaskbars(bool show)
{
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        wchar_t cls[32];
        if (!Windows::ownProcess(h) && GetClassNameW(h, cls, 32)
            && (!wcscmp(cls, L"Shell_TrayWnd") || !wcscmp(cls, L"Shell_SecondaryTrayWnd"))) {
            bool show = lp != 0;
            if (bool(IsWindowVisible(h)) != show) ShowWindowAsync(h, show ? SW_SHOWNA : SW_HIDE);
        }
        return TRUE;
    }, LPARAM(show));
}

void Backend::suppressTaskbar(bool on)
{
    const QString name = QStringLiteral("taskbar.json");
    QVariantMap saved = m_store.read(name).toMap();
    Tray::stepAside();   // the taskbar's state is an AppBar call too
    APPBARDATA abd{ sizeof(abd) };
    abd.hWnd = Windows::explorerTray();
    if (on) {
        if (!saved.contains("state")) {
            UINT state = UINT(SHAppBarMessage(ABM_GETSTATE, &abd));
            m_store.write(name, QVariantMap{ { "state", int(state) } });
        }
        abd.lParam = ABS_AUTOHIDE;
        SHAppBarMessage(ABM_SETSTATE, &abd);
        m_taskbarHidden = true;
        showTaskbars(false);
    } else {
        bool was = m_taskbarHidden;
        m_taskbarHidden = false;
        if (saved.contains("state")) {
            abd.lParam = saved.value("state").toInt();
            SHAppBarMessage(ABM_SETSTATE, &abd);
            m_store.remove(name);
            was = true;
        }
        if (was) showTaskbars(true);
    }
}

QVariantList Backend::taskbars()
{
    // Hidden by tuck, a taskbar is on auto-hide whatever the user chose:
    // what they chose is in taskbar.json. Shown, one that reserves its room
    // lies wholly on its monitor; an auto-hidden one hangs off the edge.
    const QVariantMap saved = m_store.read(QStringLiteral("taskbar.json")).toMap();
    const bool known = m_taskbarHidden && saved.contains("state");
    const bool autoHide = known && (saved.value("state").toInt() & ABS_AUTOHIDE);
    struct Ctx { QVariantList out; bool known, autoHide; } ctx{ {}, known, autoHide };
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        wchar_t cls[32];
        if (Windows::ownProcess(h) || !GetClassNameW(h, cls, 32)
            || (wcscmp(cls, L"Shell_TrayWnd") && wcscmp(cls, L"Shell_SecondaryTrayWnd"))) return TRUE;
        RECT r{};
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (!GetWindowRect(h, &r) || !GetMonitorInfoW(MonitorFromRect(&r, MONITOR_DEFAULTTONEAREST), &mi)) return TRUE;
        const RECT &m = mi.rcMonitor;
        const int w = r.right - r.left, ht = r.bottom - r.top;
        if (w <= 0 || ht <= 0) return TRUE;
        const bool across = w >= ht;
        const QString edge = across ? (r.top + ht / 2 < (m.top + m.bottom) / 2 ? QStringLiteral("top") : QStringLiteral("bottom"))
                                    : (r.left + w / 2 < (m.left + m.right) / 2 ? QStringLiteral("left") : QStringLiteral("right"));
        const bool inside = r.left >= m.left - 2 && r.top >= m.top - 2 && r.right <= m.right + 2 && r.bottom <= m.bottom + 2;
        c->out.append(QVariantMap{ { "monitor", QString::fromWCharArray(mi.szDevice) }, { "edge", edge },
                                   { "size", across ? ht : w },
                                   { "reserves", c->known ? !c->autoHide : inside } });
        return TRUE;
    }, LPARAM(&ctx));
    return ctx.out;
}

void Backend::setTopBars(const QVariantList &list, bool bottom)
{
    QMap<QString, int> heights;
    for (const QVariant &v : list) {
        QVariantMap m = entry(v);
        QString id = m.value("id").toString();
        if (!id.isEmpty()) heights.insert(id, std::max(0, m.value("height").toInt()));
    }
    if (!m_bars->setTops(heights, bottom) && debug()) qWarning("[slow] rail strips: Explorer is busy, going on without it");
    refreshMonitors();
}

QVariantMap Backend::topBar(const QString &id) const
{
    RECT r = m_bars->rect(id, AppBars::Top);
    return { { "x", int(r.left) }, { "y", int(r.top) }, { "w", int(r.right - r.left) }, { "h", int(r.bottom - r.top) } };
}

void Backend::allowFocus(QObject *window, bool on)
{
    auto *w = qobject_cast<QWindow *>(window);
    if (!w) return;
    HWND h = HWND(w->winId());
    LONG ex = GetWindowLongW(h, GWL_EXSTYLE);
    SetWindowLongW(h, GWL_EXSTYLE, on ? ex & ~WS_EX_NOACTIVATE : ex | WS_EX_NOACTIVATE);
    if (on && GetForegroundWindow() != h) m_win.focus(h);
}

void Backend::attachSurface(QObject *window)
{
    if (auto *w = qobject_cast<QWindow *>(window)) new Surface(w);
}

namespace {

// Opens a link without Windows' "look for an app" prompt; false if nothing
// is registered for it. We hold the last input (the click), so the right to
// take focus is passed on: a flyout that opens unfocused never closes on a
// click elsewhere.
bool openLink(const wchar_t *uri)
{
    AllowSetForegroundWindow(ASFW_ANY);
    SHELLEXECUTEINFOW ex{ sizeof(ex) };
    ex.fMask = SEE_MASK_FLAG_NO_UI;
    ex.lpVerb = L"open";
    ex.lpFile = uri;
    ex.nShow = SW_SHOWNORMAL;
    return ShellExecuteExW(&ex);
}

} // namespace

// Not as shortcuts: with the taskbar hidden the shell ignores an injected
// Win and Win+A. Start answers the taskbar's own system command; Quick
// Settings, the notification centre and Command Palette have links of their
// own.
void Backend::openShell(const QString &what, const QString &monitorId)
{
    if (what == "pocket") {
        m_pocket.toggle(Windows::monitorById(monitorId));
        return;
    }
    if (what == "palette" && openLink(L"x-cmdpal:")) return;
    if (what == "start" || what == "palette") {
        if (HWND tray = Windows::explorerTray()) PostMessageW(tray, WM_SYSCOMMAND, SC_TASKLIST, 0);
        return;
    }
    const wchar_t *uri = what == "quick" ? L"ms-actioncenter:controlcenter/&showFooter=true"
                       : what == "notifications" ? L"ms-actioncenter:" : nullptr;
    if (uri) openLink(uri);
}

void Backend::openSettings(const QString &page)
{
    // Pages only ("network-wifi", "sound", ...): nothing else gets opened.
    for (QChar c : page)
        if (!c.isLetterOrNumber() && c != '-') return;
    openLink(reinterpret_cast<const wchar_t *>(QString("ms-settings:" + page).utf16()));
}

void Backend::initSettingsWindow(QObject *window)
{
    auto *w = qobject_cast<QWindow *>(window);
    if (!w) return;
    m_settingsWin = w;
    // The attributes go on before the first show, so DWM never paints the
    // window without its backdrop.
    if (!w->handle()) Mica::prepare(w);
    w->create();
    applySettingsLook();
    w->setProperty("dpiScale", GetDpiForWindow(HWND(w->winId())) / 96.0);
    connect(&m_status, &Status::themeChanged, this, &Backend::applySettingsLook, Qt::UniqueConnection);
}

// App mode or transparency effects changed (Status::themeChanged).
void Backend::applySettingsLook()
{
    if (!m_settingsWin) return;
    const bool mica = Mica::apply(HWND(m_settingsWin->winId()), !m_status.property("lightApps").toBool());
    m_settingsWin->setProperty("micaOn", mica);
}

void Backend::presentWindow(QObject *window)
{
    auto *w = qobject_cast<QWindow *>(window);
    if (!w) return;
    if (w->visibility() == QWindow::Minimized) w->showNormal();
    else w->show();
    w->raise();
    m_win.focus(HWND(w->winId()));
}

void Backend::openFile(const QString &name)
{
    QDesktopServices::openUrl(QUrl::fromLocalFile(m_store.path(name)));
}

void Backend::setTrayState(bool enabled, int count)
{
    if (!m_tray) return;
    m_enableAct->setChecked(enabled);
    m_tray->setIcon(trayIcon(enabled, Surface::lightOn()));
    m_trayOn = enabled;
    m_trayCount = count;
    retitleTray();
}

// The tray's texts in the language in effect: now, and whenever it changes.
void Backend::retitleTray()
{
    if (!m_tray) return;
    const QString texts[] = { tr("Settings"), tr("Restore all"), tr("Open settings file"), tr("Quit") };
    for (qsizetype i = 0; i < m_trayActs.size() && i < qsizetype(std::size(texts)); ++i)
        m_trayActs[i]->setText(texts[i]);
    m_enableAct->setText(tr("Stash mode"));
    m_tray->setToolTip(m_trayCount < 0 ? QStringLiteral("OwlhTuck")
                       : m_trayOn ? tr("OwlhTuck: %1 stashed").arg(m_trayCount) : tr("OwlhTuck: off"));
}

bool Backend::autostart() const { return Autostart::enabled(); }

// Written even when it reads the same: off also clears a value a moved
// build left behind. The toggle then reads the registry back.
void Backend::setAutostart(bool on)
{
    Autostart::setEnabled(on);
    emit autostartChanged();
}

void Backend::buildTray()
{
    if (!QSystemTrayIcon::isSystemTrayAvailable()) return;
    m_tray = new QSystemTrayIcon(trayIcon(false, Surface::lightOn()), this);
    // A double click opens the settings, as the first menu item does.
    connect(m_tray, &QSystemTrayIcon::activated, this, [this](QSystemTrayIcon::ActivationReason r) {
        if (r == QSystemTrayIcon::DoubleClick) emit showSettings();
    });
    auto *menu = new QMenu();
    QAction *settings = menu->addAction(QString());
    connect(settings, &QAction::triggered, this, [this] { emit showSettings(); });
    menu->setDefaultAction(settings);   // bold: what a double click does
    menu->addSeparator();
    m_enableAct = menu->addAction(QString());
    m_enableAct->setCheckable(true);
    connect(m_enableAct, &QAction::triggered, this, [this](bool on) {
        emit command(QStringLiteral("enable"), { on ? QStringLiteral("1") : QStringLiteral("0") });
    });
    QAction *restore = menu->addAction(QString());
    connect(restore, &QAction::triggered, this, [this] { emit command(QStringLiteral("rescue"), {}); });
    QAction *file = menu->addAction(QString());
    connect(file, &QAction::triggered, this, [this] { openFile(QStringLiteral("settings.json")); });
    menu->addSeparator();
    QAction *quit = menu->addAction(QString());
    connect(quit, &QAction::triggered, qApp, &QCoreApplication::quit);
    m_trayActs = { settings, restore, file, quit };
    m_tray->setContextMenu(menu);
    retitleTray();
    connect(&m_i18n, &Translations::changed, this, &Backend::retitleTray);
    m_tray->show();
}
