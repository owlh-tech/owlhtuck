#include "AppBar.h"

#include <shellapi.h>

namespace {

constexpr UINT kBarCallback = WM_APP + 10;
constexpr const wchar_t *kBarClass = L"TuckWinAppBar";
AppBars *s_self = nullptr;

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
    for (auto &b : m_bar) {
        b.h = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED | WS_EX_TRANSPARENT,
                              kBarClass, L"tuck-win gutter", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
        SetLayeredWindowAttributes(b.h, 0, 0, LWA_ALPHA);   // fully clear; only the reservation counts
    }
}

AppBars::~AppBars()
{
    for (int s = 0; s < 2; ++s) {
        unregister(s);
        DestroyWindow(m_bar[s].h);
    }
    DestroyWindow(m_host);
    s_self = nullptr;
}

void AppBars::set(int left, int right)
{
    int w[2] = { left, right };
    for (int s = 0; s < 2; ++s) {
        if (w[s] == m_bar[s].want && (w[s] == 0 || m_bar[s].registered)) continue;
        m_bar[s].want = w[s];
        if (w[s] <= 0) unregister(s);
        else place(s, true);
    }
}

void AppBars::unregister(int side)
{
    Bar &b = m_bar[side];
    if (!b.registered) return;
    APPBARDATA abd{ sizeof(abd) };
    abd.hWnd = b.h;
    SHAppBarMessage(ABM_REMOVE, &abd);
    ShowWindow(b.h, SW_HIDE);
    b.registered = false;
    b.rc = {};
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
        if (!SHAppBarMessage(ABM_NEW, &abd)) return;
        b.registered = true;
        force = true;
    }
    abd.uEdge = side == 0 ? ABE_LEFT : ABE_RIGHT;
    abd.rc = primaryMonitor();
    if (side == 0) abd.rc.right = abd.rc.left + b.want;
    else abd.rc.left = abd.rc.right - b.want;
    SHAppBarMessage(ABM_QUERYPOS, &abd);
    if (side == 0) abd.rc.right = abd.rc.left + b.want;
    else abd.rc.left = abd.rc.right - b.want;
    if (!force && EqualRect(&abd.rc, &b.rc)) return;
    SHAppBarMessage(ABM_SETPOS, &abd);
    b.rc = abd.rc;
    SetWindowPos(b.h, HWND_BOTTOM, b.rc.left, b.rc.top, b.rc.right - b.rc.left, b.rc.bottom - b.rc.top,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
}

LRESULT CALLBACK AppBars::hostProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (s_self) {
        if (msg == s_self->m_taskbarCreated && msg != 0) {
            for (int s = 0; s < 2; ++s) {
                s_self->m_bar[s].registered = false;
                s_self->place(s, true);
            }
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            return 0;
        }
        switch (msg) {
        case WM_DISPLAYCHANGE:
        case WM_DPICHANGED:
            if (s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            break;
        case WM_SETTINGCHANGE:
            if (wp == SPI_SETWORKAREA && s_self->m_ev.displaysChanged) s_self->m_ev.displaysChanged();
            break;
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

LRESULT CALLBACK AppBars::barProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (s_self) {
        int side = h == s_self->m_bar[0].h ? 0 : h == s_self->m_bar[1].h ? 1 : -1;
        APPBARDATA abd{ sizeof(abd) };
        abd.hWnd = h;
        switch (msg) {
        case kBarCallback:
            if (wp == ABN_POSCHANGED && side >= 0) s_self->place(side, false);
            return 0;
        case WM_ACTIVATE:
            SHAppBarMessage(ABM_ACTIVATE, &abd);
            break;
        case WM_WINDOWPOSCHANGED:
            SHAppBarMessage(ABM_WINDOWPOSCHANGED, &abd);
            break;
        case WM_MOUSEACTIVATE:
            return MA_NOACTIVATE;
        }
    }
    return DefWindowProcW(h, msg, wp, lp);
}
