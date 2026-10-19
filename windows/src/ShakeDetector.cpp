#include "ShakeDetector.h"

#include <cstdlib>

void ShakeDetector::begin(int x, int y)
{
    m_px = x;
    m_py = y;
    m_dir = 0;
    m_legs.clear();
}

bool ShakeDetector::feed(int x, int y, long long ms, int minLeg)
{
    int dx = x - m_px;
    if (std::abs(dx) >= 2) {
        int d = dx > 0 ? 1 : -1;
        if (m_dir == 0) {
            m_dir = d;
            m_legX = m_px;
            m_legY = m_py;
        } else if (d != m_dir) {
            // The previous sample was the turning point: the leg ends there.
            int h = std::abs(m_px - m_legX), v = std::abs(m_py - m_legY);
            if (h >= minLeg) m_legs.push_back({ ms, h, v });
            else m_legs.clear();
            m_dir = d;
            m_legX = m_px;
            m_legY = m_py;
        }
    }
    m_px = x;
    m_py = y;
    // Only reversals inside the window count.
    std::erase_if(m_legs, [&](const Leg &l) { return ms - l.t > WindowMs; });
    if (int(m_legs.size()) < Reversals || ms < m_cooldownUntil) return false;
    int sh = 0, sv = 0;
    for (const Leg &l : m_legs) {
        sh += l.h;
        sv += l.v;
    }
    if (sv * 2 >= sh) return false;
    m_cooldownUntil = ms + CooldownMs;
    m_legs.clear();
    return true;
}
