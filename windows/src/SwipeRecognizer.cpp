#include "SwipeRecognizer.h"

#include <cmath>

std::optional<SwipeRecognizer::Swipe> SwipeRecognizer::feed(const std::vector<Finger> &down, long long ms)
{
    if (m_state != State::Idle && ms - m_lastMs > GapMs) m_state = State::Idle;
    m_lastMs = ms;
    const size_t n = down.size();

    switch (m_state) {
    case State::Idle:
        if (n == 0) return std::nullopt;
        m_touchMs = ms;
        m_state = State::Gathering;
        [[fallthrough]];
    case State::Gathering:
        if (n == 0) m_state = State::Idle;
        else if (n > 3 || ms - m_touchMs > StartMs) m_state = State::Spent;
        else if (n == 3) {
            m_state = State::Tracking;
            m_spoiled = false;
            m_dx = m_dy = 0;
            m_last = down;
        }
        return std::nullopt;
    case State::Tracking:
        break;
    case State::Spent:
        if (n == 0) m_state = State::Idle;
        return std::nullopt;
    }

    if (n > 3) m_spoiled = true;
    if (n >= 3) {
        track(down);
        return std::nullopt;
    }
    m_state = n == 0 ? State::Idle : State::Spent;
    const double dist = std::hypot(m_dx, m_dy);
    const double deg = std::atan2(-m_dy, std::fabs(m_dx)) * 180 / 3.14159265358979323846;
    if (m_spoiled || dist < MinMm || std::fabs(deg) > MaxDeg) return std::nullopt;
    return Swipe{ m_dx < 0, m_dx, m_dy };
}

// The centre's movement since the last frame, counted only when the same
// three fingers are in both: a finger swapped in would make it jump.
void SwipeRecognizer::track(const std::vector<Finger> &down)
{
    if (down.size() == 3 && m_last.size() == 3) {
        double sx = 0, sy = 0;
        int same = 0;
        for (const Finger &f : down)
            for (const Finger &p : m_last)
                if (p.id == f.id) {
                    sx += f.x - p.x;
                    sy += f.y - p.y;
                    same++;
                }
        if (same == 3) {
            m_dx += sx / 3;
            m_dy += sy / 3;
        }
    }
    m_last = down;
}
