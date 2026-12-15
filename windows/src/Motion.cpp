#include "Motion.h"
#include "Windows.h"

#include <dwmapi.h>

#include <algorithm>
#include <cmath>

namespace {

// cubic-bezier(x1, y1, x2, y2): progress for a time fraction t.
double bezier(double t, double x1, double y1, double x2, double y2)
{
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    auto coord = [](double s, double a, double b) {
        return 3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s;
    };
    auto slope = [](double s, double a, double b) {
        return 3 * a * (1 - s) * (1 - s) + 6 * (b - a) * s * (1 - s) + 3 * (1 - b) * s * s;
    };
    double s = t;
    for (int i = 0; i < 8; ++i) {          // Newton on x(s) = t
        double d = slope(s, x1, x2);
        if (std::abs(d) < 1e-6) break;
        s -= (coord(s, x1, x2) - t) / d;
    }
    s = std::clamp(s, 0.0, 1.0);
    return coord(s, y1, y2);
}

double ease(double t) { return bezier(t, 0.23, 1.0, 0.32, 1.0); }

bool sameRect(const RECT &a, const RECT &b)
{
    return std::abs(a.left - b.left) <= 1 && std::abs(a.top - b.top) <= 1
        && std::abs(a.right - b.right) <= 1 && std::abs(a.bottom - b.bottom) <= 1;
}

// How long a posted frame may stay unapplied before the next one goes
// anyway (an app that puts itself somewhere else never matches).
constexpr double LAND_MS = 120;

double nowMs()
{
    static const double perMs = [] { LARGE_INTEGER f; QueryPerformanceFrequency(&f); return f.QuadPart / 1000.0; }();
    LARGE_INTEGER c;
    QueryPerformanceCounter(&c);
    return c.QuadPart / perMs;
}

// Until the next frame DWM composes. Windows 11 has a clock for it; DwmFlush
// (until the next composition) is the fallback, and a sleep if that fails too.
void waitFrame()
{
    using Wait = DWORD (WINAPI *)(UINT, const HANDLE *, DWORD);
    static const Wait wait = [] {
        HMODULE m = LoadLibraryExW(L"dcomp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        return m ? reinterpret_cast<Wait>(GetProcAddress(m, "DCompositionWaitForCompositorClock")) : nullptr;
    }();
    static bool clockFails = false;
    if (wait && !clockFails) {
        if (wait(0, nullptr, 100) != WAIT_FAILED) return;
        clockFails = true;
    }
    if (FAILED(DwmFlush())) Sleep(8);
}

} // namespace

double Frame::now() { return nowMs(); }
void Frame::wait() { waitFrame(); }
double Frame::eased(double t) { return ease(t); }

Motion::Motion(Windows *w) : m_win(w), m_wake(CreateEventW(nullptr, FALSE, FALSE, nullptr))
{
    m_thread = std::thread([this] { run(); });
}

Motion::~Motion()
{
    m_quit = true;
    SetEvent(m_wake);
    m_thread.join();
    CloseHandle(m_wake);
}

void Motion::cancel(HWND h)
{
    std::lock_guard<std::mutex> g(m_lock);
    m_tracks.remove(h);
}

void Motion::cancelMoves(const QVariantList &ops)
{
    for (const QVariant &v : ops) {
        QVariantMap m = v.toMap();
        if (m.contains("x")) cancel(Windows::fromHex(m.value("hwnd").toString()));
    }
}

void Motion::animate(const QVariantList &ops, int ms)
{
    QVariantList now;
    QHash<HWND, Track> start;
    // What is left of an op once its move is taken over here: its show or
    // z part, if it has one.
    auto rest = [&now](QVariantMap m) {
        m.remove("x"); m.remove("y"); m.remove("w"); m.remove("h");
        if (m.size() > 1) now.append(m);
    };
    for (const QVariant &v : ops) {
        QVariantMap m = v.toMap();
        HWND h = Windows::fromHex(m.value("hwnd").toString());
        bool movable = h && m.contains("x") && !m.value("maximize").toBool() && !m.contains("keep")
                    && IsWindowVisible(h) && !IsIconic(h) && !IsZoomed(h) && !IsHungAppWindow(h);
        if (!movable || ms <= 0) {
            if (m.contains("x")) cancel(h);
            now.append(m);
            continue;
        }
        int x = m.value("x").toInt(), y = m.value("y").toInt();
        RECT vto{ x, y, x + m.value("w").toInt(), y + m.value("h").toInt() };
        RECT to = m_win->outer(h, vto);
        {
            std::lock_guard<std::mutex> g(m_lock);
            auto it = m_tracks.constFind(h);
            if (it != m_tracks.cend() && sameRect(it->to, to)) { rest(m); continue; }   // already on its way there
        }
        RECT cur;
        if (!GetWindowRect(h, &cur)) { now.append(m); continue; }
        if (sameRect(cur, to)) { cancel(h); rest(m); continue; }
        // A new size lands at once, around the window's centre; then it travels.
        int w = vto.right - vto.left, hh = vto.bottom - vto.top;
        RECT from = cur;
        if (cur.right - cur.left != to.right - to.left || cur.bottom - cur.top != to.bottom - to.top) {
            RECT vcur;
            if (!Windows::visibleRect(h, vcur)) { now.append(m); continue; }
            int cx = (vcur.left + vcur.right) / 2, cy = (vcur.top + vcur.bottom) / 2;
            RECT vfrom{ cx - w / 2, cy - hh / 2, cx - w / 2 + w, cy - hh / 2 + hh };
            from = m_win->outer(h, vfrom);
            QVariantMap sized{ { "hwnd", m.value("hwnd") }, { "x", int(vfrom.left) }, { "y", int(vfrom.top) },
                               { "w", w }, { "h", hh } };
            now.append(sized);
        }
        start.insert(h, { from, to, -1, ms, {}, -1 });
        rest(m);
    }
    // Resized first, so the frame thread only ever moves them.
    if (!now.isEmpty()) m_win->apply(now);
    if (start.isEmpty()) return;
    {
        std::lock_guard<std::mutex> g(m_lock);
        for (auto it = start.cbegin(); it != start.cend(); ++it) m_tracks.insert(it.key(), it.value());
    }
    SetEvent(m_wake);
}

void Motion::run()
{
    double last = -1, frame = 1000.0 / 60;
    while (!m_quit) {
        bool idle;
        {
            std::lock_guard<std::mutex> g(m_lock);
            idle = m_tracks.isEmpty();
        }
        if (idle) {
            WaitForSingleObject(m_wake, INFINITE);
            // The display's refresh as DWM knows it, until frames measure it.
            DWM_TIMING_INFO ti{};
            ti.cbSize = sizeof(ti);
            if (SUCCEEDED(DwmGetCompositionTimingInfo(nullptr, &ti)) && ti.rateRefresh.uiNumerator
                    && ti.rateRefresh.uiDenominator) {
                double hz = double(ti.rateRefresh.uiNumerator) / ti.rateRefresh.uiDenominator;
                if (hz >= 20 && hz <= 500) frame = 1000.0 / hz;
            }
            last = -1;
            continue;
        }
        waitFrame();
        double t = nowMs();
        // The display's frame time, smoothed; a skipped frame doesn't count.
        if (last >= 0 && t - last > 2 && t - last < 50) frame += (t - last - frame) * 0.1;
        last = t;
        tick(t, frame);
    }
}

void Motion::tick(double t, double frame)
{
    std::lock_guard<std::mutex> g(m_lock);
    for (auto it = m_tracks.begin(); it != m_tracks.end();) {
        HWND h = it.key();
        Track &k = it.value();
        if (!IsWindow(h) || IsIconic(h) || IsZoomed(h)) { it = m_tracks.erase(it); continue; }
        // The app hasn't moved the window to the last frame yet: skip this one.
        RECT cur;
        if (k.sentAt >= 0 && t - k.sentAt < LAND_MS && GetWindowRect(h, &cur)
                && (std::abs(cur.left - k.sent.x) > 1 || std::abs(cur.top - k.sent.y) > 1)) { ++it; continue; }
        // The first frame already takes one frame's worth of the curve.
        if (k.start < 0) k.start = t - frame;
        double p = std::min(1.0, (t - k.start) / k.ms);
        double e = ease(p);
        auto lerp = [e](LONG a, LONG b) { return LONG(std::lround(a + (b - a) * e)); };
        LONG x = lerp(k.from.left, k.to.left), y = lerp(k.from.top, k.to.top);
        // With the size it is travelling at (the one it was given at the
        // start), not SWP_NOSIZE: Revit ignores a move that leaves the size
        // out. The same size again is still a pure move to the app.
        bool posted = SetWindowPos(h, nullptr, x, y, k.to.right - k.to.left, k.to.bottom - k.to.top,
                                   SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS);
        k.sent = { x, y };
        k.sentAt = posted ? t : -1;
        if (p >= 1.0) it = m_tracks.erase(it);
        else ++it;
    }
}
