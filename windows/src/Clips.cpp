#include "Clips.h"
#include "ClipHosts.h"
#include "Motion.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace {

const wchar_t *const PROP = L"OwlhTuck.Clipped";
const wchar_t *const HOST = L"OwlhTuckClipHost";

// How often the windows at rest are looked at (one may have been moved or
// resized by something else), and how long after a batch of moves they are
// still followed every frame.
constexpr DWORD WATCH_MS = 250;
constexpr double TRAIL_MS = 300;

// PROP's value: what a start after a crash has to undo. The styles we
// added, and the alpha the window had if it was layered already.
constexpr quintptr P_SET = 1, P_LAYERED = 2, P_TRANSPARENT = 4;

// A press on a strip goes to the stash, as a press on a real one would:
// its program comes to the front, and the hooks report the press.
LRESULT CALLBACK hostProc(HWND w, UINT msg, WPARAM wp, LPARAM lp)
{
    switch (msg) {
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
    case WM_MBUTTONDOWN:
        if (HWND s = ClipHosts::stashOf(w)) SetForegroundWindow(s);
        return 0;
    }
    return DefWindowProcW(w, msg, wp, lp);
}

// The window rect and what shows of it (without the invisible resize frame).
bool rects(HWND h, RECT &wr, RECT &vr)
{
    if (!GetWindowRect(h, &wr)) return false;
    if (FAILED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &vr, sizeof(vr))) || vr.right <= vr.left) vr = wr;
    return true;
}

RECT unionOf(const RECT &a, const RECT &b)
{
    return { std::min(a.left, b.left), std::min(a.top, b.top), std::max(a.right, b.right), std::max(a.bottom, b.bottom) };
}

// The host just above its window in the stack: the picture is covered by
// what covers the window, and lies on the window when the two change places.
void above(HWND host, HWND h)
{
    HWND prev = GetWindow(h, GW_HWNDPREV);
    if (prev == host) return;
    // Not after an always-on-top window: that would make the host one.
    const bool top = prev && (GetWindowLongW(prev, GWL_EXSTYLE) & WS_EX_TOPMOST)
                  && !(GetWindowLongW(h, GWL_EXSTYLE) & WS_EX_TOPMOST);
    SetWindowPos(host, !prev || top ? HWND_TOP : prev, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void pump()
{
    MSG msg;
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&msg);
}

} // namespace

Clips::Clips()
    : m_wake(CreateEventW(nullptr, FALSE, FALSE, nullptr)), m_idle(CreateEventW(nullptr, TRUE, TRUE, nullptr))
{
    sweep();
    m_thread = std::thread([this] { run(); });
}

Clips::~Clips()
{
    release();
    m_quit = true;
    SetEvent(m_wake);
    m_thread.join();
    CloseHandle(m_wake);
    CloseHandle(m_idle);
}

// Transparent and click-through. False when the window won't have it.
bool Clips::hide(HWND h, State &st)
{
    const LONG ex = GetWindowLongW(h, GWL_EXSTYLE);
    st.added = (WS_EX_LAYERED | WS_EX_TRANSPARENT) & ~ex;
    SetPropW(h, PROP, HANDLE(P_SET | (st.added & WS_EX_LAYERED ? P_LAYERED : 0)
                             | (st.added & WS_EX_TRANSPARENT ? P_TRANSPARENT : 0) | (quintptr(st.alpha) << 8)));
    SetWindowLongW(h, GWL_EXSTYLE, ex | WS_EX_LAYERED | WS_EX_TRANSPARENT);
    if (SetLayeredWindowAttributes(h, 0, 0, LWA_ALPHA)) return true;
    SetWindowLongW(h, GWL_EXSTYLE, ex);
    RemovePropW(h, PROP);
    st.added = 0;
    return false;
}

void Clips::show(HWND h, const State &st)
{
    if (st.layered) SetLayeredWindowAttributes(h, st.key, st.alpha, st.flags);
    else SetLayeredWindowAttributes(h, 0, 255, LWA_ALPHA);
    SetWindowLongW(h, GWL_EXSTYLE, GetWindowLongW(h, GWL_EXSTYLE) & ~st.added);
    RemovePropW(h, PROP);
}

void Clips::sweep()
{
    EnumWindows([](HWND h, LPARAM) -> BOOL {
        const quintptr n = quintptr(GetPropW(h, PROP));
        if (!n || IsHungAppWindow(h)) return TRUE;
        SetLayeredWindowAttributes(h, 0, n & P_LAYERED ? BYTE(255) : BYTE(n >> 8), LWA_ALPHA);
        const LONG added = (n & P_LAYERED ? WS_EX_LAYERED : 0) | (n & P_TRANSPARENT ? WS_EX_TRANSPARENT : 0);
        SetWindowLongW(h, GWL_EXSTYLE, GetWindowLongW(h, GWL_EXSTYLE) & ~added);
        RemovePropW(h, PROP);
        return TRUE;
    }, 0);
}

void Clips::set(const QHash<HWND, Range> &want, int ms)
{
    bool any = false;
    {
        std::lock_guard<std::mutex> g(m_lock);
        for (auto it = want.cbegin(); it != want.cend(); ++it) {
            auto have = m_items.find(it.key());
            if (have != m_items.end() && have->clip && have->to == it.value()) continue;
            Item n;
            n.to = it.value();
            n.ms = ms;
            n.gen = have != m_items.end() ? have->gen + 1 : 0;
            m_items.insert(it.key(), n);
            any = true;
        }
        for (auto it = m_items.begin(); it != m_items.end(); ++it) {
            if (!it->clip || want.contains(it.key())) continue;
            Item n;
            n.clip = false;
            n.ms = ms;
            n.gen = it->gen + 1;
            *it = n;
            any = true;
        }
        if (!m_items.isEmpty()) ResetEvent(m_idle);
    }
    if (any) SetEvent(m_wake);
}

void Clips::follow(int ms)
{
    m_followUntil = Frame::now() + ms + TRAIL_MS;
    SetEvent(m_wake);
}

void Clips::release(int waitMs)
{
    set({}, 0);
    WaitForSingleObject(m_idle, DWORD(waitMs));
}

void Clips::run()
{
    WNDCLASSW wc{};
    wc.lpfnWndProc = hostProc;
    wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = HOST;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&wc);

    double last = -1, frame = 1000.0 / 60;
    bool fast = false;
    while (!m_quit) {
        bool none;
        {
            std::lock_guard<std::mutex> g(m_lock);
            none = m_items.isEmpty();
            if (none) SetEvent(m_idle);
        }
        // The hosts' messages are read here too: a window whose thread
        // doesn't read them is taken for hung.
        if (none || !fast) MsgWaitForMultipleObjects(1, &m_wake, FALSE, none ? INFINITE : WATCH_MS, QS_ALLINPUT);
        else Frame::wait();
        pump();
        if (none) { last = -1; fast = true; continue; }   // whatever was asked for starts on the next frame
        const double t = Frame::now();
        if (last >= 0 && t - last > 2 && t - last < 50) frame += (t - last - frame) * 0.1;
        fast = step(t, frame) || t < m_followUntil.load();
        last = fast ? t : -1;
    }
    for (auto it = m_state.begin(); it != m_state.end(); ++it) drop(it.key(), *it);
    m_state.clear();
}

// The picture and its host gone. The window itself is not touched.
void Clips::drop(HWND, State &st)
{
    if (st.thumb) DwmUnregisterThumbnail(st.thumb);
    if (st.host) {
        ClipHosts::drop(st.host);
        DestroyWindow(st.host);
    }
    st.thumb = nullptr;
    st.host = nullptr;
    st.shown = false;
}

// One look at every window: where its picture is now, drawn from where the
// window is. True while any of them is still sliding.
bool Clips::step(double t, double frame)
{
    std::vector<std::pair<HWND, Item>> work;
    {
        std::lock_guard<std::mutex> g(m_lock);
        work.reserve(size_t(m_items.size()));
        for (auto it = m_items.cbegin(); it != m_items.cend(); ++it) work.push_back({ it.key(), it.value() });
    }
    bool fast = false;
    for (auto &[h, it] : work) {
        // Done with the window, unless something new was asked of it
        // meanwhile: then on the next frame.
        auto forget = [&] {
            std::lock_guard<std::mutex> g(m_lock);
            auto now = m_items.find(h);
            if (now != m_items.end() && now->gen == it.gen) m_items.erase(now);
            else fast = true;
        };
        auto known = m_state.find(h);
        if (!IsWindow(h)) {
            if (known != m_state.end()) { drop(h, *known); m_state.erase(known); }
            forget();
            continue;
        }
        // Not now: a program that doesn't answer would hold every other
        // window up.
        if (IsHungAppWindow(h)) continue;
        if (known == m_state.end() && !it.clip) { forget(); continue; }

        State &st = known != m_state.end() ? *known : m_state[h];
        if (!st.genSet || st.gen != it.gen) {
            st.from = st.f;
            st.to = it.clip ? 1 : 0;
            st.ms = it.ms;
            st.start = -1;
            st.gen = it.gen;
            st.genSet = true;
        }
        if (it.clip) st.range = it.to;

        // A minimized one has nothing to draw: its strip waits for it.
        const bool iconic = IsIconic(h);
        if (iconic && it.clip) {
            st.f = st.from = 1;
            if (st.host && st.shown) {
                ShowWindow(st.host, SW_HIDE);
                st.shown = false;
                ClipHosts::put(st.host, h, false);
            }
            continue;
        }

        if (st.start < 0) st.start = t - frame;
        const double p = st.ms > 0 && !iconic ? std::min(1.0, (t - st.start) / st.ms) : 1.0;
        st.f = st.from + (st.to - st.from) * Frame::eased(p);
        const bool arrived = p >= 1.0;

        if (!st.host && !st.unable) {
            // One that draws itself with UpdateLayeredWindow has no alpha
            // to set: it stays as it is.
            if ((GetWindowLongW(h, GWL_EXSTYLE) & WS_EX_LAYERED) && !st.hidden) {
                if (GetLayeredWindowAttributes(h, &st.key, &st.alpha, &st.flags)) st.layered = true;
                else st.unable = true;
            }
            if (!st.unable) {
                st.host = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_NOREDIRECTIONBITMAP, HOST, L"",
                                          WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
                if (!st.host || FAILED(DwmRegisterThumbnail(st.host, h, &st.thumb))) {
                    st.thumb = nullptr;
                    drop(h, st);
                    st.unable = true;
                }
            }
        }
        if (st.unable) {
            if (!it.clip) { m_state.remove(h); forget(); }
            continue;
        }

        RECT wr, vr;
        if (!rects(h, wr, vr)) continue;
        const int W = vr.right - vr.left, H = vr.bottom - vr.top;
        const int strip = std::clamp(st.range.r - st.range.l, 1, std::max(1, W));
        const bool right = st.range.right;
        const double f = st.f;
        // The picture's rect on the screen (`g`) and the part of the window
        // it shows (`sl` to `sr` across its visible bounds). The window as
        // it would hang off the edge slides between where the window is
        // (f 0) and its strip (f 1); what is past the edge is not drawn.
        // The edge counts in full only at rest: a window on its way
        // somewhere past it (another monitor's stage) is shown whole there.
        RECT g;
        int sl, sr;
        if (right) {
            const int edge = st.range.x + strip;
            const int left = int(std::lround(vr.left + f * (st.range.x - vr.left)));
            const int cut = int(std::lround(edge + (1 - f) * std::max(0, int(vr.right) - edge)));
            g = { left, vr.top, std::max(left + 1, std::min(left + W, cut)), vr.bottom };
            sl = 0;
            sr = g.right - g.left;
        } else {
            const int edge = st.range.x;
            const int rightEnd = int(std::lround(vr.right + f * (st.range.x + strip - vr.right)));
            const int cut = int(std::lround(edge - (1 - f) * std::max(0, edge - int(vr.left))));
            g = { std::min(rightEnd - 1, std::max(rightEnd - W, cut)), vr.top, rightEnd, vr.bottom };
            sr = W;
            sl = W - (g.right - g.left);
        }

        // The host: the strip itself at rest (the pointer on it is on the
        // stash). While it slides it holds the whole way, so only the
        // picture moves, which DWM does in one step; it grows if the window
        // goes elsewhere meanwhile.
        RECT at;
        if (arrived) {
            at = g;
            st.wide = false;
        } else {
            const RECT end = st.to > 0 ? RECT{ st.range.x, vr.top, st.range.x + strip, vr.bottom } : vr;
            at = unionOf(st.wide ? st.at : g, unionOf(g, end));
            st.wide = true;
        }
        if (!EqualRect(&at, &st.at) || !st.shown) {
            SetWindowPos(st.host, nullptr, at.left, at.top, at.right - at.left, at.bottom - at.top, SWP_NOZORDER | SWP_NOACTIVATE);
            st.at = at;
        }
        const RECT dest{ g.left - at.left, g.top - at.top, g.right - at.left, g.bottom - at.top };
        // The source counts from the window rect, the invisible frame included.
        const LONG ml = vr.left - wr.left, mt = vr.top - wr.top;
        const RECT src{ ml + sl, mt, ml + sr, mt + H };
        if (!EqualRect(&dest, &st.dest) || !EqualRect(&src, &st.src) || !st.shown) {
            DWM_THUMBNAIL_PROPERTIES tp{};
            tp.dwFlags = DWM_TNP_RECTDESTINATION | DWM_TNP_RECTSOURCE | DWM_TNP_VISIBLE | DWM_TNP_OPACITY | DWM_TNP_SOURCECLIENTAREAONLY;
            tp.rcDestination = dest;
            tp.rcSource = src;
            tp.opacity = 255;
            tp.fVisible = TRUE;
            tp.fSourceClientAreaOnly = FALSE;
            DwmUpdateThumbnailProperties(st.thumb, &tp);
            st.dest = dest;
            st.src = src;
        }
        if (GetWindow(st.host, GW_HWNDNEXT) != h && (!st.shown || t - st.zAt > 100)) {
            above(st.host, h);
            st.zAt = t;
        }
        if (!st.shown) {
            ShowWindow(st.host, SW_SHOWNOACTIVATE);
            st.shown = true;
        }

        if (it.clip && !st.hidden) {
            // The picture first, on the window: then the window goes.
            DwmFlush();
            if (hide(h, st)) {
                st.hidden = true;
            } else {
                drop(h, st);
                st.unable = true;
                continue;
            }
        }
        if (arrived && !it.clip) {
            // The window first, under the picture: then the picture goes.
            if (st.hidden) {
                show(h, st);
                DwmFlush();
                DwmFlush();
            }
            drop(h, st);
            m_state.remove(h);
            forget();
            continue;
        }
        ClipHosts::put(st.host, h, arrived);
        if (!arrived) fast = true;
    }
    return fast;
}
