#pragma once

#include "ParkedProbe.h"
#include "ShakeDetector.h"

#include <QString>
#include <QStringList>
#include <atomic>
#include <deque>
#include <functional>
#include <mutex>
#include <thread>
#include <unordered_map>
#include <unordered_set>
#include <utility>
#include <vector>

#include <windows.h>

// The input half: everything that REPORTS what happened. It never moves a
// window and never decides what a stash does; StashService does that.
//
// One dedicated thread owns the low-level mouse hook, the WinEvent hooks and
// the hotkeys (all three need a message loop on the thread that installed
// them). The mouse hook callback stays tiny: Windows silently unhooks a
// low-level hook that takes too long (LowLevelHooksTimeout). Real work runs
// from the thread's own timers and posted messages, and every report goes to
// the Qt thread through the callbacks in Events (queued by Backend).
//
// Ported from tuck's hypr/stash.lua: the pointer tracker (a state must hold
// for 3 samples 50 ms apart before it is reported), the click watch, and the
// drag tracker. Unlike stash.lua there is no hold to commit: a stash over
// the stage after TRAVEL 80 px is armed at once, and letting go there takes
// it out (pixel constants scaled by the primary's DPI).
class Hooks
{
public:
    // One per monitor that stashes, each with its own sides and its own
    // judgement of an arriving window (byCenter: the monitor is wide).
    struct Zone { int x0, x1, y0, y1, uy, fl, fr; bool left, right; bool byCenter = true; };
    struct Tracking {
        bool enabled = false;
        bool byCenter = true;          // wide screens judge an arriving window by its centre (outside every zone)
        bool shake = true;             // a stage window shaken while dragged stashes the others
        double scale = 1.0;            // primary DPI / 96
        std::vector<Zone> zones;
        std::unordered_set<HWND> stashes;
        // Tiling on the stage (the setting `tiling`): the windows that share
        // the stage as tiles. Their drags stream over the stage and their
        // resizes are reported as they go, so the other tiles can follow.
        std::unordered_set<HWND> tiles;
        bool tiling = false;
    };
    struct Drop {
        HWND hwnd; int x, y, moved, cx, cy, maxd, ax, ay, w0, h0; bool armed, resized, maximized0;
    };
    // A shortcut (the setting `hotkeys`, Settings.js): RegisterHotKey's
    // modifiers and key, and the command it sends. A `tile` one is
    // registered only while the stage tiles; vk 0 is none.
    struct Binding {
        QString id, action;
        UINT mods = 0, vk = 0;
        bool tile = false;
        bool operator==(const Binding &) const = default;
    };
    struct Events {
        std::function<void(HWND, const QString &)> pointer;      // hwnd or null; on | stage | edge
        std::function<void(HWND)> pressed;                        // a stash, or null: a press elsewhere
        std::function<void()> released;
        std::function<void(const QString &, int, int, HWND, int, int, bool)> dragHover;
        std::function<void(HWND)> dragBegin;
        std::function<void()> dragIdle;
        // A tile being resized, as it goes: its visible rect (x, y, w, h),
        // only when it changed. `dropped` (resized) ends it.
        std::function<void(HWND, int, int, int, int)> tileResizing;
        std::function<void(const Drop &)> dropped;
        std::function<void(HWND)> shaken;                         // shaken while dragged (ShakeDetector.h)
        std::function<void(const QString &)> hotkey;
        // The bindings Windows refused to register (another program has the
        // key), by id, whenever that changes.
        std::function<void(const QStringList &)> hotkeysTaken;
        // While recording: a key pressed, with the modifiers held
        // (RegisterHotKey's flags). It went no further.
        std::function<void(UINT, UINT)> recorded;
        std::function<void(HWND)> swap;                           // Win+Alt+click on a stash
        std::function<void(HWND, bool)> gone;                     // destroyed, or hidden
        std::function<void(HWND)> foreground, minimized, maximized;
        // A window picked in Windows' own switchers (a click on its taskbar
        // button, Alt+Tab, Task View): it came to the front straight after
        // one of them had the keyboard. `restored`: it was minimized.
        std::function<void(HWND, bool)> picked;
        std::function<void(HWND, const QString &)> title;
        // A top-level app window shown for the first time (not a dialog, a
        // popup or a tool window), and where the pointer was then.
        std::function<void(HWND, int, int)> opened;
        // The window with the keyboard came to lie on another monitor
        // without being dragged there (Win+Shift+Arrow, or its app's doing).
        std::function<void(HWND)> moved;
        // A dialog or settings-style window (Windows::dialogLike) shown for
        // the first time: the window that owns it at the root (or null), and
        // where the pointer was then.
        std::function<void(HWND, HWND, int, int)> dialog;
        std::function<void()> windows;                            // a top-level window came, went or changed state
        std::function<void(const QString &)> fullscreen;          // monitors showing a fullscreen window, joined by '|', or ""
        std::function<void()> taskbarShown;                       // Explorer showed a taskbar
        std::function<void(HWND)> flyoutShown;                    // Quick Settings appeared
        std::function<void(int, int)> anyPress;                   // every left press (closes popovers)
        std::function<void(const QString &)> log;
    };

    ~Hooks();
    void start(Events ev);
    void stop();
    void setTracking(const Tracking &t);
    // What is under the pointer changed without it moving: report afresh.
    void resetPointer();
    // The shortcuts to register (while the mode is on).
    void setHotkeys(std::vector<Binding> b);
    // Recording a shortcut (the settings window): tuck's own shortcuts let
    // go, and every key pressed with no other key down is reported
    // (`recorded`) and kept from everything else, Windows' own shortcuts
    // included. Modifiers alone pass.
    void record(bool on);

private:
    static LRESULT CALLBACK mouseProc(int code, WPARAM wp, LPARAM lp);
    static LRESULT CALLBACK keyProc(int code, WPARAM wp, LPARAM lp);
    static void CALLBACK winEventProc(HWINEVENTHOOK, DWORD ev, HWND h, LONG obj, LONG child, DWORD, DWORD);
    // The keyboard going to one of tuck's own windows (Pocket, the rail),
    // which winEventProc never hears of: only m_fgApp is kept up to date.
    static void CALLBACK ownForegroundProc(HWINEVENTHOOK, DWORD ev, HWND h, LONG obj, LONG child, DWORD, DWORD);

    void run();
    void onMessage(MSG &msg);
    void startTimer(HANDLE t, bool &on, int ms);
    void stopTimer(HANDLE t, bool &on);
    bool onDown(POINT p);
    bool onUp();
    void onMove();
    void onPress(POINT p);
    void onRelease();
    void onWinEvent(DWORD ev, HWND h);
    void noteMove(POINT p, DWORD flags);
    // TUCK_DEBUG only (hook thread): where the last move left the pointer,
    // and a jump waiting to be told (noteMove).
    POINT m_lastMove{};
    bool m_moveSeen = false, m_jumpDue = false;
    struct { POINT from, to; bool injected; } m_jump{};
    void pointerTick();
    void dragBegin(HWND h);
    void dragTick();
    void dragEnd(HWND h);
    void tileResize();
    bool releaseClip(RECT &was);
    void unclip();
    std::pair<int, int> dragCentre(POINT p);
    void checkFullscreen();
    void onShown(HWND h);
    static bool isAppWindow(HWND h);
    void syncHotkeys();
    void rehookMouse();

    // Where a point is among the zones: a gutter, the stage between them
    // ("focus"), or outside every zone. Unset only starts a drag.
    enum class Area { Unset, None, Left, Right, Focus };
    static const char *name(Area a);
    bool armTick(Area a);

    HWND stashAt(POINT p);
    HWND stashAt(HWND root);          // root, or the first of its owners that is a stash
    bool isStash(HWND h);
    bool isTile(HWND h);
    void fgMoved(HWND h);
    void noteForeground();
    void watchFrame(HWND h);
    void askFrames();
    void frameParked(HWND h, unsigned gen);
    template <typename F> void alone(F work);
    Area zoneAt(int x, int y);
    int zoneIndexAt(int x, int y);
    bool onStage(POINT p);
    int px(int v) const { return int(v * m_t.scale + 0.5); }
    void debug(const QString &s) { if (m_debug && m_ev.log) m_ev.log(s); }
    bool m_debug = false;

    Events m_ev;
    std::thread m_thread;
    std::atomic<DWORD> m_tid{ 0 };
    std::atomic<bool> m_enabled{ false };
    std::mutex m_mx;
    Tracking m_t;                     // guarded by m_mx
    std::atomic<bool> m_tiling{ false };
    std::vector<Binding> m_bindings;  // guarded by m_mx: what the setting says
    std::vector<Binding> m_registered; // hook thread: what is registered now, id = index + 1
    QStringList m_taken;              // hook thread: the ones Windows refused, last told
    std::atomic<bool> m_recording{ false };
    DWORD m_recVk = 0;                // hook thread: the key a recording swallowed, until it comes up
    HHOOK m_mouse = nullptr;
    HANDLE m_topTimer = nullptr;      // one-shot: put the mouse hook back on top

    // Pointer tracker (hook thread only). What the pointer rests on: a stash
    // (on), or off every stash the stage or the edge; None is no state yet.
    enum class Where { None, On, Stage, Edge };
    struct Rest {
        HWND h = nullptr;
        Where where = Where::None;
        bool operator==(const Rest &) const = default;
    };
    HANDLE m_ptTimer = nullptr;
    bool m_ptOn = false;
    Rest m_cand, m_sent;
    int m_n = 0;
    RECT m_candAt{};        // where the stash under the pointer was at the last sample

    // Click watch.
    bool m_pStash = false, m_pDown = false;
    POINT m_downAt{};                 // where the left button last went down
    bool m_btn = false;               // ... and it is still down (both set in the hook itself)
    std::atomic<bool> m_swallowUp{ false };

    // Drag tracker.
    struct {
        bool active = false, stashed = false, armed = false, sized = false, max0 = false, unclipped = false;
        bool tiled = false;           // a tile when the drag began
        RECT sent{};                  // a tile's resize: the rect last reported
        HWND h = nullptr;
        HMONITOR mon0 = nullptr;      // the window's monitor at the start
        int ticks = 0, lastWrite = -100, lastX = -1, lastY = -1;
        POINT p0{}, prev{};
        int cx0 = 0, cy0 = 0, ax = 0, ay = 0, w0 = 0, h0 = 0, maxd = 0;
        Area zone = Area::Unset;
        int on = -1;                  // the zone (monitor) the cursor was on at the last hover
    } D;
    HANDLE m_dragTimer = nullptr;
    bool m_dragOn = false;
    ShakeDetector m_shake;

    std::unordered_set<HWND> m_zoomed;
    // Top-level windows already seen shown (hook thread only): every one
    // there at start, so only a window opened since counts as new.
    std::unordered_set<HWND> m_known;
    QString m_fsMon;
    // Picks (onForeground; hook thread only). m_fgShell: the foreground
    // window is one of Windows' switchers. m_fgApp: the last one that
    // wasn't. m_before: the one that had the keyboard when the switcher took
    // it, which a switcher closed without a choice hands it back to.
    // m_trailing: the switcher has the keyboard again straight after a
    // pick, on its way out (until TRAIL_MS after the pick: a switcher seen
    // later is a new one). m_pick, m_restore: the last pick and the last window that
    // came back from minimized, and when, whichever of the two Windows
    // reports first.
    void onForeground(HWND h);
    void onRestored(HWND h);
    bool m_fgShell = false;
    HWND m_fgApp = nullptr, m_before = nullptr;
    // m_before, once it was seen minimized, hidden or destroyed while the
    // switcher had the keyboard.
    HWND m_went = nullptr;
    bool m_trailing = false;
    // When a switcher was last pressed (onPress), until the change that
    // press makes has been seen: a secondary monitor's taskbar never takes
    // the keyboard, so the press stands in for it.
    ULONGLONG m_pressShell = 0;
    bool switcherPressed() const;
    // When a switcher last took the keyboard, and when a key or a mouse
    // button last went down or up (both hook thread). With Windows' "activate
    // a window by hovering over it" on, hovering the taskbar hands it the
    // keyboard and hovering a window then takes it back: no pick unless a
    // key or button was used in between (onForeground).
    ULONGLONG m_shellAt = 0, m_inputAt = 0;
    // The last press, and whether it landed on a switcher (onPress): a click
    // on a thumbnail picks its window even when that one already had the
    // keyboard (a stash that got it on hover), which a switcher closed
    // without a choice would only hand back.
    ULONGLONG m_pressAt = 0;
    bool m_pressOnShell = false;
    struct Stamp { HWND h = nullptr; ULONGLONG at = 0; bool restored = false; };
    Stamp m_pick, m_restore;
    // When each top-level window last went from hidden to shown: one an app
    // has just shown (a new window, one brought back from its tray icon)
    // was not picked, whatever had the keyboard before it.
    std::unordered_map<HWND, ULONGLONG> m_shownAt;
    // Packaged apps (hook thread only). m_frames: the known frames that are
    // cloaked, each with the number of its cloaking, until they are
    // uncloaked, destroyed or found parked (m_probe asks, on its own
    // thread, and answers with MsgParked).
    std::unordered_map<HWND, unsigned> m_frames;
    unsigned m_frameGen = 0;
    ParkedProbe m_probe;
    // Some work of this thread is under way (alone), and the WinEvents that
    // arrived meanwhile, in order.
    bool m_busy = false;
    std::deque<std::pair<DWORD, HWND>> m_late;
    // The foreground window and the monitor it was last seen on (fgMoved).
    HWND m_fgMonWin = nullptr;
    HMONITOR m_fgMon = nullptr;
    HWND m_fgNot = nullptr;           // the foreground window last found to be none to track (noteForeground)
};
