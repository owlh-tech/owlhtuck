#include "AppBar.h"
#include "Windows.h"
#include "Tray.h"

#include <shellapi.h>

namespace {

constexpr UINT kBarCallback = WM_APP + 10;
constexpr const wchar_t *kBarClass = L"TuckWinAppBar";
AppBars *s_self = nullptr;
// GUID_BATTERY_PERCENTAGE_REMAINING, spelled out so no GUID library is needed.
const GUID kBatteryPercent = { 0xA7AD8041, 0xB45A, 0x4CAE, { 0x87, 0xA3, 0xEE, 0xCB, 0xB4, 0x68, 0xA9, 0xE1 } };

RECT primaryMonitor()
{
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(MonitorFromPoint({ 0, 0 }, MONITOR_DEFAULTTOPRIMARY), &mi);
    return mi.rcMonitor;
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
    for (auto &b : m_bar) {
        b.h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TRANSPARENT,
                              kBarClass, L"tuck-win gutter", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
        SetLayeredWindowAttributes(b.h, 0, 0, LWA_ALPHA);   // fully clear; only the reservation counts
    }
}

AppBars::~AppBars()
{
    for (int s = 0; s < 3; ++s) {
        unregister(s);
        DestroyWindow(m_bar[s].h);
    }
    if (m_batteryNotify) UnregisterPowerSettingNotification(m_batteryNotify);
    DestroyWindow(m_host);
    s_self = nullptr;
}

void AppBars::set(int left, int right)
{
    resize(Left, left);
    resize(Right, right);
}

void AppBars::setTop(int height, bool bottom)
{
    // Moving to the other edge keeps the size, so resize alone wouldn't
    // place it again.
    const bool moved = bottom != m_railBottom;
    m_railBottom = bottom;
    if (moved && height > 0 && height == m_bar[Top].want && m_bar[Top].registered) place(Top, true);
    else resize(Top, height);
}

void AppBars::resize(int side, int size)
{
    Bar &b = m_bar[side];
    if (size == b.want && (size == 0 || b.registered)) return;
    b.want = size;
    if (size <= 0) unregister(side);
    else place(side, true);
}

void AppBars::unregister(int side)
{
    Bar &b = m_bar[side];
    if (!b.registered) return;
    Tray::stepAside();
    APPBARDATA abd{ sizeof(abd) };
    abd.hWnd = b.h;
    SHAppBarMessage(ABM_REMOVE, &abd);
    b.registered = false;
    b.rc = {};
    ShowWindow(b.h, SW_HIDE);
}

// QUERYPOS lets the shell move the proposed rect clear of the taskbar and
// other bars, then the width is put back and SETPOS reserves it. `force`
// false (a notification from the shell) sets nothing when the answer is the
// same, so two bars can't keep notifying each other.
void AppBars::place(int side, bool force)
{
    Bar &b = m_bar[side];
    if (b.want <= 0) return;
    APPBARDATA abd{ sizeof(abd) };
    abd.hWnd = b.h;
    if (!b.registered) {
        abd.uCallbackMessage = kBarCallback;
        Tray::stepAside();
        if (!SHAppBarMessage(ABM_NEW, &abd)) return;
        b.registered = true;
        force = true;
    }
    abd.uEdge = side == Left ? ABE_LEFT : side == Right ? ABE_RIGHT : m_railBottom ? ABE_BOTTOM : ABE_TOP;
    auto fit = [&] {
        if (side == Left) abd.rc.right = abd.rc.left + b.want;
        else if (side == Right) abd.rc.left = abd.rc.right - b.want;
        else if (m_railBottom) abd.rc.top = abd.rc.bottom - b.want;
        else abd.rc.bottom = abd.rc.top + b.want;
    };
    abd.rc = primaryMonitor();
    fit();
    SHAppBarMessage(ABM_QUERYPOS, &abd);
    fit();
    if (!force && EqualRect(&abd.rc, &b.rc)) return;
    Tray::stepAside();   // only a change: Explorer nudges every bar now and then
    SHAppBarMessage(ABM_SETPOS, &abd);
    b.rc = abd.rc;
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
            for (int s = 0; s < 3; ++s) {
                s_self->m_bar[s].registered = false;
                s_self->place(s, true);
            }
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            return 0;
        }
        switch (msg) {
        case WM_DISPLAYCHANGE:
            // The shell doesn't tell AppBars that the screen changed size
            // (ABN_POSCHANGED is for the taskbar and other bars), and a bar
            // whose width stays the same is never set again: fit them now.
            for (int s = 0; s < 3; ++s)
                if (s_self->m_bar[s].registered) s_self->place(s, false);
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            break;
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
    int side = -1;
    if (s_self)
        for (int s = 0; s < 3; ++s) if (h == s_self->m_bar[s].h && s_self->m_bar[s].registered) side = s;
    if (side >= 0) {
        APPBARDATA abd{ sizeof(abd) };
        abd.hWnd = h;
        switch (msg) {
        case kBarCallback:
            if (wp == ABN_POSCHANGED) s_self->place(side, false);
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
