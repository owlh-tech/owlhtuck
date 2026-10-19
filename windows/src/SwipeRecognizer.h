#pragma once

#include <optional>
#include <vector>

// A 3-finger swipe out of touchpad frames: pure, no Win32, so
// tests/tst_swipe.cpp can pin it. Touchpad.cpp feeds it every frame's
// fingers (tip down and confident: palms never get here), in millimetres
// from the pad's top left, y down.
//
// Design: docs/superpowers/specs/2026-10-19-touchpad-swipes-design.md.
// - Arms only from no fingers down, so fingers leaving one by one after a
//   swipe never start another.
// - Starts when 3 fingers are down within StartMs of the touch's first, so
//   adding fingers to a cursor move or a 2-finger scroll never becomes one.
//   A touch that doesn't start in time is spent until every finger lifts.
// - Tracks the centre, summed only over frames with the same three ids.
// - A 4th finger spoils it. The first frame with fewer than 3 ends it.
// - A gap of GapMs between frames cancels whatever was going on (a lost
//   lift report): nothing fires late.
// - Fires on the end when not spoiled, at least MinMm long and within
//   MaxDeg of horizontal.
class SwipeRecognizer
{
public:
    struct Finger { unsigned id; double x, y; };
    struct Swipe { bool left; double dx, dy; };   // the whole movement, mm, y down

    static constexpr int StartMs = 200;
    static constexpr int GapMs = 250;
    static constexpr double MinMm = 10;
    static constexpr double MaxDeg = 60;

    std::optional<Swipe> feed(const std::vector<Finger> &down, long long ms);

private:
    enum class State { Idle, Gathering, Tracking, Spent };
    State m_state = State::Idle;
    long long m_touchMs = 0, m_lastMs = 0;
    bool m_spoiled = false;
    double m_dx = 0, m_dy = 0;
    std::vector<Finger> m_last;

    void track(const std::vector<Finger> &down);
};
