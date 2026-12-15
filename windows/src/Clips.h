#pragma once

#include <QHash>
#include <atomic>
#include <dwmapi.h>
#include <mutex>
#include <thread>
#include <windows.h>

// CLIPPED STASHES: a stash in a gutter on an edge that touches another
// monitor. On a free edge a stash hangs off the screen and only its strip
// shows. At a shared edge the part hanging off would show on the other
// monitor, and Windows would count the window as being there (most of it
// is): it gets that monitor's scale, so with two scales it is resized on
// every tuck and peek, and a window Windows scales itself gets another
// size and place altogether. Windows goes by where the window is, not by
// what shows of it, so cutting the overhang away does not help.
//
// So there the window itself stays on its own monitor, up against the
// shared edge, and is not shown: what shows is a picture of it, drawn where
// the window would be if it hung off the edge.
//
// - The window is made fully transparent (a layered window with alpha 0)
//   and click-through. It stays where it is, at its own scale, and goes on
//   drawing itself: nothing of it shows, no frame and no shadow either.
// - A window of ours (the host: no surface of its own, so it shows nothing
//   itself) carries a DWM thumbnail of it: a live picture, drawn by DWM
//   from the window's own surface. Of that picture only the part on this
//   side of the edge is drawn: at rest the strip, the far end of the
//   window, as on a free edge.
// - A change slides the picture: out of the edge to where the window is (a
//   peek, or back to the stage), or from there into the edge. The window
//   follows its own moves (Motion) unseen; the picture is drawn from where
//   the window is each frame, so the two meet. There the window is shown
//   again and the picture taken away, in that order: the picture lies
//   exactly on the window, so nothing is seen of the change.
//
// What was measured (Windows 11 26300; Edge, Explorer, Calculator, the old
// HTML Help viewer; monitors at 100 % and 150 %):
// - A thumbnail shows a transparent window in full, and live (a page
//   counting tenths of a second went on counting).
// - It does not show what a window region cuts away, and a Chromium
//   window parked off the screen goes black in it: neither hides a window.
// - The thumbnail's source rect counts from the window rect, the invisible
//   resize frame included, though its size is given without.
// - Taken frame by frame off the screen, the change from the picture to
//   the window differs by less than the page's own counting.
// - A transparent window still takes clicks; with WS_EX_TRANSPARENT too
//   they go to what lies under it.
//
// Not hidden, and left whole where it is: a window that draws itself with
// UpdateLayeredWindow (its transparency can't be set from outside).
//
// All of it happens on a thread of its own, which owns the hosts and reads
// their messages: every call here waits for the window's program, and a
// busy one must hold up neither the Qt thread nor the moves (Motion). A
// window that is hung is left for the next look.
//
// A hidden window carries a property (PROP), so a start after a crash
// finds what was left hidden and shows it (sweep).
class Clips
{
public:
    // A window's strip at rest: as wide as from `l` to `r` px across its
    // visible bounds, with its left edge at `x` on the screen. `right`: the
    // shared edge is to its right, so the strip is the window's left end.
    struct Range {
        int l = 0, r = 0, x = 0;
        bool right = false;
        bool operator==(const Range &) const = default;
    };

    Clips();
    ~Clips();

    // Every window that is to be clipped, and to what. One that is clipped
    // now and not named is made whole. The change slides over `ms` (0: at
    // once), on Motion's curve.
    void set(const QHash<HWND, Range> &want, int ms);
    // Windows are about to be moved for `ms`: the pictures follow them
    // every frame that long.
    void follow(int ms);
    // Every window whole again, before it returns (quit). Gives up on a
    // program that doesn't answer within `waitMs`.
    void release(int waitMs = 1500);
    // Whatever an earlier run left hidden is shown.
    static void sweep();

private:
    // What is wanted of a window (guarded by m_lock).
    struct Item {
        bool clip = true;          // clipped to `to`; false: on its way to whole, then forgotten
        Range to;
        int ms = 0;
        unsigned gen = 0;          // bumped by every set() that changed it
    };
    // What the thread has done to a window (its own).
    struct State {
        HWND host = nullptr;
        HTHUMBNAIL thumb = nullptr;
        bool hidden = false;       // the window is transparent, by us
        bool unable = false;       // it can't be hidden: left whole
        LONG added = 0;            // the extended styles we added to hide it
        bool layered = false;      // it was layered before: its own attributes, to put back
        COLORREF key = 0;
        BYTE alpha = 255;
        DWORD flags = 0;
        // How far in the edge it is: 0 whole (the picture lies on the
        // window), 1 at rest (the strip).
        double f = 0, from = 0, to = 0, start = -1;
        int ms = 0;
        unsigned gen = 0;
        bool genSet = false;
        Range range;
        RECT at{};                 // the host's rect
        bool wide = false;         // ... grown to hold a slide
        RECT dest{}, src{};        // the thumbnail's, as last set
        bool shown = false;
        double zAt = 0;            // when the host was last put above the window
    };
    void run();
    bool step(double t, double frame);
    void drop(HWND h, State &st);
    static bool hide(HWND h, State &st);
    static void show(HWND h, const State &st);

    std::mutex m_lock;
    QHash<HWND, Item> m_items;
    QHash<HWND, State> m_state;        // the thread's
    HANDLE m_wake;
    HANDLE m_idle;                     // set while nothing is clipped
    std::atomic<double> m_followUntil{ 0 };
    std::atomic<bool> m_quit{ false };
    std::thread m_thread;
};
