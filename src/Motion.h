#pragma once

#include <QElapsedTimer>
#include <QHash>
#include <QTimer>
#include <QVariant>
#include <windows.h>

class Windows;

// Phase 4: smooth moves. Every window that changes place travels on tuck's
// one long ease-out, cubic-bezier(0.23, 1, 0.32, 1): it leaves at once, so
// it answers the hand, and spends the rest of its time settling.
//
// The real window is stepped with posted (async) SetWindowPos calls, so a
// slow app can never stall us; a pure move costs the app nothing, DWM just
// shifts its surface. A size change is applied once at the start, around
// the window's centre, and only the position travels: resizing every frame
// would make every app re-lay itself out 60 times a second.
//
// An event mid-flight retargets from where the window is now; nothing ever
// waits for an animation to finish.
//
// (The plan's first choice, DWM thumbnails flown over a parked window, is
// kept as a spike in tools/spike-thumbnail.ps1: it can't be checked from a
// screenshot, because GDI capture doesn't see thumbnails.)
class Motion
{
public:
    explicit Motion(Windows *w);

    // The same ops as Windows::apply. Moves of windows in the normal state
    // animate over `ms`; everything else (show, maximize, keep, z) is
    // carried out at once.
    void animate(const QVariantList &ops, int ms);
    // Stop animating these windows where they are (a drag took one, or an
    // instant move is about to place it).
    void cancel(HWND h);
    void cancelMoves(const QVariantList &ops);

private:
    struct Track { RECT from, to; qint64 start; int ms; };
    void tick();

    Windows *m_win;
    QHash<HWND, Track> m_tracks;
    QTimer m_timer;
    QElapsedTimer m_clock;
};
