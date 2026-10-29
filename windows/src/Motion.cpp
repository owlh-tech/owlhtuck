#include "Motion.h"
#include "Windows.h"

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
constexpr qint64 LAND_MS = 120;

} // namespace

Motion::Motion(Windows *w) : m_win(w)
{
    m_timer.setTimerType(Qt::PreciseTimer);
    m_timer.setInterval(8);
    QObject::connect(&m_timer, &QTimer::timeout, [this] { tick(); });
    m_clock.start();
}

void Motion::cancel(HWND h) { m_tracks.remove(h); }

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
    // What is left of an op once its move is taken over here: its show or
    // z part, if it has one.
    auto rest = [&now](QVariantMap m) {
        m.remove("x"); m.remove("y"); m.remove("w"); m.remove("h");
        if (m.size() > 1) now.append(m);
    };
    qint64 t = m_clock.elapsed();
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
        RECT to{ x, y, x + m.value("w").toInt(), y + m.value("h").toInt() };
        auto it = m_tracks.find(h);
        if (it != m_tracks.end() && sameRect(it->to, to)) { rest(m); continue; }   // already on its way there
        RECT cur;
        if (!Windows::visibleRect(h, cur)) { now.append(m); continue; }
        if (sameRect(cur, to)) { cancel(h); rest(m); continue; }
        // A new size lands at once, around the window's centre; then it travels.
        int w = to.right - to.left, hh = to.bottom - to.top;
        RECT from = cur;
        if (cur.right - cur.left != w || cur.bottom - cur.top != hh) {
            int cx = (cur.left + cur.right) / 2, cy = (cur.top + cur.bottom) / 2;
            from = { cx - w / 2, cy - hh / 2, cx - w / 2 + w, cy - hh / 2 + hh };
            QVariantMap sized{ { "hwnd", m.value("hwnd") }, { "x", int(from.left) }, { "y", int(from.top) },
                               { "w", w }, { "h", hh } };
            now.append(sized);
        }
        m_tracks.insert(h, { from, to, t, ms, {}, -1 });
        rest(m);
    }
    if (!now.isEmpty()) m_win->apply(now);
    if (!m_tracks.isEmpty() && !m_timer.isActive()) m_timer.start();
}

void Motion::tick()
{
    // Straight to the window, not through apply's ops: this runs every frame.
    qint64 t = m_clock.elapsed();
    for (auto it = m_tracks.begin(); it != m_tracks.end();) {
        HWND h = it.key();
        Track &k = it.value();
        if (!IsWindow(h)) { it = m_tracks.erase(it); continue; }
        // The app hasn't moved the window to the last frame yet: skip this one.
        RECT cur;
        if (k.sentAt >= 0 && t - k.sentAt < LAND_MS && GetWindowRect(h, &cur) && !sameRect(cur, k.sent)) { ++it; continue; }
        double p = std::min(1.0, double(t - k.start) / k.ms);
        double e = ease(p);
        auto lerp = [e](LONG a, LONG b) { return LONG(std::lround(a + (b - a) * e)); };
        LONG x = lerp(k.from.left, k.to.left), y = lerp(k.from.top, k.to.top);
        k.sent = m_win->step(h, { x, y, x + (k.to.right - k.to.left), y + (k.to.bottom - k.to.top) });
        k.sentAt = k.sent.right > k.sent.left ? t : -1;
        if (p >= 1.0) it = m_tracks.erase(it);
        else ++it;
    }
    if (m_tracks.isEmpty()) m_timer.stop();
}
