#pragma once

#include <vector>

// A window shaken while it is dragged: pure, so tests/tst_shake.cpp can pin
// it. Hooks' drag tracker feeds it the cursor every tick.
//
// Ported from tuck's hypr/stash.lua (shake_tick), with the spec's numbers
// (SPEC 6.2): 4 horizontal reversals within 700 ms, each leg at least 60 px
// (the caller scales it by DPI), mostly horizontal (all legs' vertical
// travel under half their horizontal), then a 1 s cooldown that outlasts
// the drag. A leg shorter than that breaks the chain.
class ShakeDetector
{
public:
    static constexpr int Reversals = 4, WindowMs = 700, MinLeg = 60, CooldownMs = 1000;

    // A new drag, starting at (x, y). The cooldown stays.
    void begin(int x, int y);
    // The cursor now: true once, when this sample completes a shake.
    bool feed(int x, int y, long long ms, int minLeg);

private:
    struct Leg { long long t; int h, v; };
    int m_px = 0, m_py = 0, m_dir = 0, m_legX = 0, m_legY = 0;
    std::vector<Leg> m_legs;
    long long m_cooldownUntil = -1;
};
