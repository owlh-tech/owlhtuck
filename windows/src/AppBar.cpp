#include "AppBar.h"
#include "Windows.h"
#include "Tray.h"

#include <shellapi.h>

namespace {

constexpr UINT kBarCallback = WM_APP + 10;
constexpr UINT kBarsPlaced = WM_APP + 11;   // to the host: bars placed after their caller went on
// How long the Qt thread waits for Explorer to answer: more than it takes
// when it is not busy, and too short to be felt when it is.
constexpr int kWaitMs = 250;
constexpr const wchar_t *kBarClass = L"TuckWinAppBar";
AppBars *s_self = nullptr;
// GUID_BATTERY_PERCENTAGE_REMAINING, spelled out so no GUID library is needed.
const GUID kBatteryPercent = { 0xA7AD8041, 0xB45A, 0x4CAE, { 0x87, 0xA3, 0xEE, 0xCB, 0xB4, 0x68, 0xA9, 0xE1 } };

// The rect of the monitor with that GDI device name; false when it isn't
// connected (any more).
bool monitorRect(const QString &id, RECT &out)
{
    struct Ctx { const QString *id; RECT *out; bool found; } ctx{ &id, &out, false };
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR hm, HDC, LPRECT, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (!GetMonitorInfoW(hm, &mi) || QString::fromWCharArray(mi.szDevice) != *c->id) return TRUE;
        *c->out = mi.rcMonitor;
        c->found = true;
        return FALSE;
    }, LPARAM(&ctx));
    return ctx.found;
}

} // namespace

AppBars::AppBars(Events ev) : m_ev(std::move(ev))
{
    s_self = this;
    HINSTANCE inst = GetModuleHandleW(nullptr);
    WNDCLASSW hc{};
    hc.lpfnWndProc = hostProc;
    hc.hInstance = inst;
    hc.lpszClassName = kHostClass;
    RegisterClassW(&hc);
    WNDCLASSW bc{};
    bc.lpfnWndProc = barProc;
    bc.hInstance = inst;
    bc.lpszClassName = kBarClass;
    bc.hbrBackground = HBRUSH(GetStockObject(BLACK_BRUSH));
    RegisterClassW(&bc);

    // A real top-level window, never shown: message-only windows miss broadcasts.
    m_host = CreateWindowExW(WS_EX_TOOLWINDOW, kHostClass, L"tuck-win", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
    m_taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
    m_explorer = Windows::explorerTray();
    // PBT_APMPOWERSTATUSCHANGE covers plugging in and out but not every
    // percent the battery drains; this does.
    m_batteryNotify = RegisterPowerSettingNotification(m_host, &kBatteryPercent, DEVICE_NOTIFY_WINDOW_HANDLE);
}

AppBars::~AppBars()
{
    // On their own thread, as a window is destroyed where it was made, and
    // waited for: the reservations must be gone when tuck is.
    onBars([this] {
        for (auto &b : m_bars) {
            unregister(*b);
            DestroyWindow(b->h);
        }
        std::lock_guard<std::mutex> g(m_mx);
        m_bars.clear();
    }, -1);
    if (m_batteryNotify) UnregisterPowerSettingNotification(m_batteryNotify);
    DestroyWindow(m_host);
    s_self = nullptr;
}

AppBars::Bar *AppBars::find(const QString &monitor, int side) const
{
    for (auto &b : m_bars)
        if (b->side == side && b->mon == monitor) return b.get();
    return nullptr;
}

AppBars::Bar &AppBars::bar(const QString &monitor, int side)
{
    if (Bar *b = find(monitor, side)) return *b;
    auto b = std::make_unique<Bar>();
    b->mon = monitor;
    b->side = side;
    b->h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TRANSPARENT,
                           kBarClass, side == Top ? L"tuck-win rail" : L"tuck-win gutter", WS_POPUP, 0, 0, 0, 0,
                           nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    SetLayeredWindowAttributes(b->h, 0, 0, LWA_ALPHA);   // fully clear; only the reservation counts
    std::lock_guard<std::mutex> g(m_mx);
    m_bars.push_back(std::move(b));
    return *m_bars.back();
}

bool AppBars::onBars(std::function<void()> work, int waitMs)
{
    return m_side.run([this, work = std::move(work)] {
        m_moved = false;
        work();
    }, waitMs, [this] {
        if (m_moved) PostMessageW(m_host, kBarsPlaced, 0, 0);
    });
}

bool AppBars::setSides(const QMap<QString, std::pair<int, int>> &widths)
{
    return onBars([this, widths] { sidesNow(widths); }, kWaitMs);
}

bool AppBars::setTops(const QMap<QString, int> &heights, bool bottom)
{
    return onBars([this, heights, bottom] { topsNow(heights, bottom); }, kWaitMs);
}

void AppBars::sidesNow(const QMap<QString, std::pair<int, int>> &widths)
{
    // Monitors no longer listed first, so their space is free before the
    // listed ones ask for theirs.
    for (auto &b : m_bars)
        if (b->side != Top && !widths.contains(b->mon)) resize(*b, 0);
    for (auto it = widths.cbegin(); it != widths.cend(); ++it) {
        if (it->first > 0 || find(it.key(), Left)) resize(bar(it.key(), Left), it->first);
        if (it->second > 0 || find(it.key(), Right)) resize(bar(it.key(), Right), it->second);
    }
}

void AppBars::topsNow(const QMap<QString, int> &heights, bool bottom)
{
    // Moving to the other edge keeps the size, so resize alone wouldn't
    // place it again.
    const bool moved = bottom != m_railBottom;
    m_railBottom = bottom;
    for (auto &b : m_bars)
        if (b->side == Top && !heights.contains(b->mon)) resize(*b, 0);
    for (auto it = heights.cbegin(); it != heights.cend(); ++it) {
        const int height = it.value();
        if (height <= 0 && !find(it.key(), Top)) continue;
        Bar &b = bar(it.key(), Top);
        if (moved && height > 0 && height == b.want && b.registered) place(b, true);
        else resize(b, height);
    }
}

// Every bar that wants a place gets it: where it has one already only if
// the shell would put it elsewhere now, or, with `again` (Explorer started
// anew and knows none of them), registered and placed from scratch. In the
// order the service sets them: the rails' strips, then the gutters.
void AppBars::placeAll(bool again)
{
    if (again) {
        std::lock_guard<std::mutex> g(m_mx);
        for (auto &b : m_bars) b->registered = false;
    }
    for (int s : { Top, Left, Right })
        for (auto &b : m_bars)
            if (b->side == s && (again || b->want > 0)) place(*b, again);
}

RECT AppBars::rect(const QString &monitor, int side) const
{
    std::lock_guard<std::mutex> g(m_mx);
    const Bar *b = find(monitor, side);
    return b ? b->rc : RECT{};
}

QMap<QString, std::pair<RECT, RECT>> AppBars::sideRects() const
{
    QMap<QString, std::pair<RECT, RECT>> out;
    std::lock_guard<std::mutex> g(m_mx);
    for (auto &b : m_bars) {
        if (b->side == Top || !b->registered) continue;
        auto &p = out[b->mon];
        (b->side == Left ? p.first : p.second) = b->rc;
    }
    return out;
}

void AppBars::resize(Bar &b, int size)
{
    if (size == b.want && (size == 0 || b.registered)) return;
    b.want = size;
    if (size <= 0) unregister(b);
    else place(b, true);
}

void AppBars::unregister(Bar &b)
{
    if (!b.registered) return;
    Tray::stepAside();
    APPBARDATA abd{ sizeof(abd) };
    abd.hWnd = b.h;
    SHAppBarMessage(ABM_REMOVE, &abd);
    {
        std::lock_guard<std::mutex> g(m_mx);
        b.registered = false;
        b.rc = {};
    }
    m_moved = true;
    ShowWindow(b.h, SW_HIDE);
}

// QUERYPOS lets the shell move the proposed rect clear of the taskbar and
// other bars, then the width is put back and SETPOS reserves it. `force`
// false (a notification from the shell) sets nothing when the answer is the
// same, so two bars can't keep notifying each other. A bar whose monitor is
// gone gives its reservation up but keeps its size, so it comes back if the
// monitor does.
void AppBars::place(Bar &b, bool force)
{
    if (b.want <= 0) return;
    RECT mon;
    if (!monitorRect(b.mon, mon)) {
        unregister(b);
        return;
    }
    APPBARDATA abd{ sizeof(abd) };
    abd.hWnd = b.h;
    if (!b.registered) {
        abd.uCallbackMessage = kBarCallback;
        Tray::stepAside();
        if (!SHAppBarMessage(ABM_NEW, &abd)) return;
        std::lock_guard<std::mutex> g(m_mx);
        b.registered = true;
        m_moved = true;
        force = true;
    }
    const int side = b.side;
    abd.uEdge = side == Left ? ABE_LEFT : side == Right ? ABE_RIGHT : m_railBottom ? ABE_BOTTOM : ABE_TOP;
    auto fit = [&] {
        if (side == Left) abd.rc.right = abd.rc.left + b.want;
        else if (side == Right) abd.rc.left = abd.rc.right - b.want;
        else if (m_railBottom) abd.rc.top = abd.rc.bottom - b.want;
        else abd.rc.bottom = abd.rc.top + b.want;
    };
    abd.rc = mon;
    fit();
    SHAppBarMessage(ABM_QUERYPOS, &abd);
    fit();
    if (!force && EqualRect(&abd.rc, &b.rc)) return;
    Tray::stepAside();   // only a change: Explorer nudges every bar now and then
    // The Qt thread may look while Explorer is at it: the place asked for
    // is known before the work area gives way to it, so a gutter is never
    // taken for space lost to someone else (Windows::monitors adds a
    // gutter back only where it lies against the work area).
    auto took = [&] {
        std::lock_guard<std::mutex> g(m_mx);
        if (!EqualRect(&abd.rc, &b.rc)) m_moved = true;
        b.rc = abd.rc;
    };
    took();
    SHAppBarMessage(ABM_SETPOS, &abd);
    took();
    SetWindowPos(b.h, HWND_BOTTOM, b.rc.left, b.rc.top, b.rc.right - b.rc.left, b.rc.bottom - b.rc.top,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

LRESULT CALLBACK AppBars::hostProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (s_self) {
        if (msg == s_self->m_taskbarCreated && msg != 0) {
            // Explorer sends this when it starts again, having dropped every
            // AppBar. The rail's tray sends it too (Tray.h), and then the
            // taskbar, and every bar, is still there.
            HWND explorer = Windows::explorerTray();
            if (explorer == s_self->m_explorer) return 0;
            s_self->m_explorer = explorer;
            // Not waited for: Explorer has only just started.
            s_self->onBars([self = s_self] { self->placeAll(true); }, 0);
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            return 0;
        }
        switch (msg) {
        case WM_DISPLAYCHANGE:
            // The shell doesn't tell AppBars that the screen changed size
            // (ABN_POSCHANGED is for the taskbar and other bars), and a bar
            // whose width stays the same is never set again: fit them now.
            // A monitor that went drops its bars' reservations here; one
            // that came back (with the same name) gets them again. Not
            // waited for: Explorer is busy with the change itself.
            s_self->onBars([self = s_self] { self->placeAll(false); }, 0);
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            break;
        case kBarsPlaced:
            // Bars found their place after whoever asked had gone on: the
            // monitors are to be read again, as after any change.
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            return 0;
        case WM_DPICHANGED:
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            break;
        case WM_SETTINGCHANGE:
            if (wp == SPI_SETWORKAREA && s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            // Light or dark, colours, and Windows' animation effects.
            if (((lp && !lstrcmpiW(reinterpret_cast<LPCWSTR>(lp), L"ImmersiveColorSet"))
                 || wp == SPI_SETCLIENTAREAANIMATION) && s_self->m_ev.theme)
                s_self->m_ev.theme();
            break;
        case WM_DWMCOLORIZATIONCOLORCHANGED:
            if (s_self->m_ev.theme) s_self->m_ev.theme();
            break;
        case WM_POWERBROADCAST:
            if ((wp == PBT_APMPOWERSTATUSCHANGE || wp == PBT_POWERSETTINGCHANGE) && s_self->m_ev.power) s_self->m_ev.power();
            return TRUE;
        case WM_COPYDATA: {
            auto *cd = reinterpret_cast<COPYDATASTRUCT *>(lp);
            if (cd && cd->dwData == 0x7475636b && s_self->m_ev.command)   // 'tuck'
                s_self->m_ev.command(QString::fromWCharArray(static_cast<const wchar_t *>(cd->lpData),
                                                             int(cd->cbData / sizeof(wchar_t))));
            return TRUE;
        }
        }
    }
    return DefWindowProcW(h, msg, wp, lp);
}

// What the shell asks of an AppBar, for a bar that is registered (a removed
// one, hidden or moved, is none of its business).
LRESULT CALLBACK AppBars::barProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    Bar *bar = nullptr;
    if (s_self)
        for (auto &b : s_self->m_bars)
            if (h == b->h && b->registered) bar = b.get();
    if (bar) {
        APPBARDATA abd{ sizeof(abd) };
        abd.hWnd = h;
        switch (msg) {
        case kBarCallback:
            if (wp == ABN_POSCHANGED) s_self->place(*bar, false);
            return 0;
        case WM_ACTIVATE:
            SHAppBarMessage(ABM_ACTIVATE, &abd);
            break;
        case WM_WINDOWPOSCHANGED:
            SHAppBarMessage(ABM_WINDOWPOSCHANGED, &abd);
            break;
        }
    }
    return DefWindowProcW(h, msg, wp, lp);
}
