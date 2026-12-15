#pragma once

#include <QHash>
#include <QVariant>
#include <atomic>
#include <mutex>
#include <thread>
#include <windows.h>

class Windows;

// Phase 4: smooth moves. Every window that changes place travels on tuck's
// one long ease-out, cubic-bezier(0.23, 1, 0.32, 1): it leaves at once, so
// it answers the hand, and spends the rest of its time settling.
//
// Frames are paced by the compositor, on a thread of their own: it wakes on
// each tick of DWM's clock (DCompositionWaitForCompositorClock, or DwmFlush
// before Windows 11) and steps every travelling window once. A timer can't
// do this: Windows fires it on the system tick (15.6 ms), which drifts
// against the display's refresh, so some frames got two steps and some
// none, and anything else on the GUI thread held frames up as well.
//
// The real window is stepped with posted (async) SetWindowPos calls, so a
// slow app can never stall us; a pure move costs the app nothing, DWM just
// shifts its surface. A posted move still waits in the app's queue until its
// thread gets to it, ahead of its input, so a frame is posted only once the
// last one has landed: a slow app (Outlook, Teams) gets fewer, longer steps
// instead of a backlog that holds up every click until it is worked off. A
// size change is applied once at the start, around the window's centre, and
// only the position travels: resizing every frame would make every app
// re-lay itself out 60 times a second. Each step still names that size
// (unchanged, so no layout): Revit ignores a move that leaves it out. The
// clock of a move starts on its
// first frame, not when it was asked for, so the time an app takes over
// that resize doesn't eat the head of the curve (where it moves the most).
//
// An event mid-flight retargets from where the window is now; nothing ever
// waits for an animation to finish.
//
// (The plan's first choice, DWM thumbnails flown over a parked window, is
// kept as a spike in tools/spike-thumbnail.ps1: it can't be checked from a
// screenshot, because GDI capture doesn't see thumbnails.)
// The frame clock and the curve, for whatever else moves in step with the
// windows (Clips).
namespace Frame {
double now();              // ms, on a steady clock
void wait();               // until the next frame DWM composes
double eased(double t);    // tuck's ease-out for a time fraction 0..1
}

class Motion
{
public:
    explicit Motion(Windows *w);
    ~Motion();

    // The same ops as Windows::apply. Moves of windows in the normal state
    // animate over `ms`; everything else (show, maximize, keep, z) is
    // carried out at once.
    void animate(const QVariantList &ops, int ms);
    // Stop animating these windows where they are (a drag took one, or an
    // instant move is about to place it).
    void cancel(HWND h);
    void cancelMoves(const QVariantList &ops);

private:
    // Window rects (frame margins included). start: ms on the frame clock,
    // -1 until the first frame. sent: the last left/top posted, while it
    // hasn't landed (sentAt).
    struct Track { RECT from, to; double start; int ms; POINT sent{}; double sentAt = -1; };
    void run();
    void tick(double t, double frame);

    Windows *m_win;
    std::mutex m_lock;                 // m_tracks: the GUI thread sets, the frame thread steps
    QHash<HWND, Track> m_tracks;
    HANDLE m_wake;                     // work for an idle frame thread, or quit
    std::atomic<bool> m_quit{ false };
    std::thread m_thread;
};
