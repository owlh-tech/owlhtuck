#include "Hooks.h"
#include "ClipHosts.h"
#include "Windows.h"

#include <QStringList>
#include <algorithm>
#include <dwmapi.h>

#include <vector>
#include <cstdlib>

namespace {

Hooks *s_self = nullptr;

enum : UINT {
    MsgReset = WM_APP + 1,
    MsgPress,
    MsgRelease,
    MsgTracking,
    MsgOnTop,
    MsgParked,
    MsgJump,
    MsgHotkeys,
    MsgRecorded,
};

// The shortcuts come from the setting `hotkeys` (Settings.js has the
// bindings and their defaults: Win+Alt plus a key, as in tuck's stash.lua,
// and Win+Alt+Shift plus a key for the tiles).

constexpr int PT_MS = 50, PT_TICKS = 3;
constexpr int DRAG_MS = 16;
constexpr int TOP_MS = 30;
constexpr int TRAVEL = 80;   // how far a stash must have been dragged before the stage takes it

bool down(int vk) { return GetAsyncKeyState(vk) & 0x8000; }

bool modifierKey(DWORD vk)
{
    switch (vk) {
    case VK_LWIN: case VK_RWIN: case VK_SHIFT: case VK_LSHIFT: case VK_RSHIFT:
    case VK_CONTROL: case VK_LCONTROL: case VK_RCONTROL: case VK_MENU: case VK_LMENU: case VK_RMENU:
        return true;
    default:
        return false;
    }
}

// The modifiers held now, as RegisterHotKey's flags.
UINT heldMods()
{
    UINT m = 0;
    if (down(VK_LWIN) || down(VK_RWIN)) m |= MOD_WIN;
    if (down(VK_CONTROL)) m |= MOD_CONTROL;
    if (down(VK_MENU)) m |= MOD_ALT;
    if (down(VK_SHIFT)) m |= MOD_SHIFT;
    return m;
}
bool switcher(HWND h);   // Picks, below

} // namespace

Hooks::~Hooks() { stop(); }

void Hooks::start(Events ev)
{
    m_ev = std::move(ev);
    m_debug = qEnvironmentVariableIsSet("TUCK_DEBUG");
    s_self = this;
    std::atomic<bool> ready{ false };
    m_thread = std::thread([this, &ready] {
        MSG msg;
        PeekMessageW(&msg, nullptr, WM_USER, WM_USER, PM_NOREMOVE);   // create the queue
        m_tid = GetCurrentThreadId();
        ready = true;
        run();
    });
    while (!ready) std::this_thread::yield();
}

void Hooks::stop()
{
    if (!m_thread.joinable()) return;
    PostThreadMessageW(m_tid, WM_QUIT, 0, 0);
    m_thread.join();
    s_self = nullptr;
}

void Hooks::setTracking(const Tracking &t)
{
    {
        std::lock_guard<std::mutex> g(m_mx);
        m_t = t;
    }
    m_enabled = t.enabled;
    m_tiling = t.tiling;
    PostThreadMessageW(m_tid, MsgTracking, 0, 0);
}

void Hooks::resetPointer() { PostThreadMessageW(m_tid, MsgReset, 0, 0); }

void Hooks::setHotkeys(std::vector<Binding> b)
{
    {
        std::lock_guard<std::mutex> g(m_mx);
        m_bindings = std::move(b);
    }
    PostThreadMessageW(m_tid, MsgHotkeys, 0, 0);
}

void Hooks::record(bool on)
{
    if (m_recording.exchange(on) == on) return;
    PostThreadMessageW(m_tid, MsgHotkeys, 0, 0);
}

// TUCK_OFF (a comma list, for finding which part of tuck causes a
// misbehaviour): mousehook, keyhook, winevents leave that hook out.
static bool tuckOff(const char *what)
{
    return qEnvironmentVariable("TUCK_OFF").split(QLatin1Char(',')).contains(QLatin1String(what));
}

void Hooks::run()
{
    if (!tuckOff("mousehook")) m_mouse = SetWindowsHookExW(WH_MOUSE_LL, mouseProc, GetModuleHandleW(nullptr), 0);
    if (!m_mouse && m_ev.log) m_ev.log(QStringLiteral("mouse hook failed or off: %1").arg(GetLastError()));
    HHOOK keys = tuckOff("keyhook") ? nullptr : SetWindowsHookExW(WH_KEYBOARD_LL, keyProc, GetModuleHandleW(nullptr), 0);
    const bool events = !tuckOff("winevents");
    if (!events && m_ev.log) m_ev.log(QStringLiteral("window event hooks off"));
    const DWORD flags = WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS;
    // What is there already is not new. But for the frames of packaged apps
    // that turn out to be parked (watchFrame): the probe says so in a moment.
    m_probe.start(m_tid, MsgParked);
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        auto *self = reinterpret_cast<Hooks *>(lp);
        self->m_known.insert(h);
        self->watchFrame(h);
        return TRUE;
    }, reinterpret_cast<LPARAM>(this));
    auto hook = [events](DWORD a, DWORD b, WINEVENTPROC p, DWORD pid, DWORD f) {
        return events ? SetWinEventHook(a, b, nullptr, p, pid, 0, f) : nullptr;
    };
    HWINEVENTHOOK hooks[] = {
        hook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, winEventProc, 0, flags),
        hook(EVENT_SYSTEM_MOVESIZESTART, EVENT_SYSTEM_MINIMIZEEND, winEventProc, 0, flags),
        hook(EVENT_OBJECT_DESTROY, EVENT_OBJECT_HIDE, winEventProc, 0, flags),
        hook(EVENT_OBJECT_LOCATIONCHANGE, EVENT_OBJECT_NAMECHANGE, winEventProc, 0, flags),
        hook(EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED, winEventProc, 0, flags),
        // Only tuck's own process: the other hooks skip it.
        hook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, ownForegroundProc, GetCurrentProcessId(), WINEVENT_OUTOFCONTEXT),
    };

    // The ticks run on waitable timers the loop waits on next to its
    // messages, objects first. WM_TIMER would be starved: Windows makes one
    // only when the queue is empty, and a busy app on screen keeps it full
    // of WinEvents.
    auto timer = [] {
        HANDLE t = CreateWaitableTimerExW(nullptr, nullptr, CREATE_WAITABLE_TIMER_HIGH_RESOLUTION, TIMER_ALL_ACCESS);
        return t ? t : CreateWaitableTimerExW(nullptr, nullptr, 0, TIMER_ALL_ACCESS);
    };
    m_ptTimer = timer();
    m_dragTimer = timer();
    m_topTimer = timer();
    HANDLE timers[3] = { m_ptTimer, m_dragTimer, m_topTimer };
    MSG msg;
    for (bool quit = false; !quit;) {
        DWORD r = MsgWaitForMultipleObjectsEx(3, timers, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        if (r == WAIT_OBJECT_0) { if (m_ptOn) alone([this] { pointerTick(); }); continue; }
        if (r == WAIT_OBJECT_0 + 1) { if (m_dragOn) alone([this] { dragTick(); }); continue; }
        if (r == WAIT_OBJECT_0 + 2) { rehookMouse(); continue; }
        // A bounded batch, then the timers get a look in again.
        for (int n = 0; n < 64 && PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE); ++n) {
            if (msg.message == WM_QUIT) { quit = true; break; }
            alone([this, &msg] { onMessage(msg); });
        }
    }
    stopTimer(m_ptTimer, m_ptOn);
    stopTimer(m_dragTimer, m_dragOn);
    CloseHandle(m_ptTimer);
    CloseHandle(m_dragTimer);
    CloseHandle(m_topTimer);

    m_enabled = false;
    syncHotkeys();
    for (auto h : hooks) if (h) UnhookWinEvent(h);
    if (keys) UnhookWindowsHookEx(keys);
    if (m_mouse) UnhookWindowsHookEx(m_mouse);
    m_probe.stop();
}

// ── Packaged apps ──────────────────────────────────────────────────────
// A packaged app (Settings, To Do) opens by being uncloaked in a frame that
// was there all along (ParkedFrames.h), so its frame has to be forgotten
// while it is parked for the uncloak to count as a new window. An uncloak
// of a known window says nothing by itself: a window coming back with its
// virtual desktop is uncloaked too, and so is every other window on that
// desktop.
// Whether a cloaked frame is parked is asked by ParkedProbe, on a thread of
// its own, never here: the asking is a COM call that pumps messages, and on
// this thread the WinEvent hook then runs again inside itself. This thread
// only keeps the list (m_frames) and reads the answer from its own queue
// (MsgParked). Every loop over the list runs over a copy.

// A known top-level window that is cloaked: watched, if it is a frame.
void Hooks::watchFrame(HWND h)
{
    wchar_t cls[32];
    if (!GetClassNameW(h, cls, 32) || wcscmp(cls, L"ApplicationFrameWindow")) return;
    DWORD cloaked = 0;
    DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof cloaked);
    if (!cloaked) return;
    const auto [it, fresh] = m_frames.try_emplace(h, 0u);
    if (fresh) it->second = ++m_frameGen;
    m_probe.ask(h, it->second);
}

// The frames still cloaked are asked about again whenever the keyboard
// moves: Windows takes a moment to take a closed app off its desktop, and
// the probe gives up on a frame after a few looks.
void Hooks::askFrames()
{
    if (m_frames.empty()) return;
    const std::vector<std::pair<HWND, unsigned>> all(m_frames.begin(), m_frames.end());
    for (const auto &f : all) m_probe.ask(f.first, f.second);
}

// The probe's answer: the frame was parked, both times it looked. Only if
// the frame has not been uncloaked since it was asked about (the number is
// that of this cloaking). An uncloak this thread has yet to hear of came
// after the looks, so it is the app opening, and by then the frame is new.
// A stash or a tile whose app was closed this way is gone as one hidden is.
void Hooks::frameParked(HWND h, unsigned gen)
{
    const auto it = m_frames.find(h);
    if (it == m_frames.end() || it->second != gen) return;
    m_frames.erase(it);
    debug(QStringLiteral("parked %1: new when it shows again").arg(Windows::hex(h)));
    m_known.erase(h);
    m_shownAt.erase(h);
    if ((isStash(h) || isTile(h)) && m_ev.gone) m_ev.gone(h, false);
}

// A WinEvent is never handled inside other work of this thread. Windows
// delivers one whenever the thread waits for another (a message sent to an
// app's window, as in dragBegin; asking what is under a point), which would
// run onWinEvent in the middle of a tick, a message or another onWinEvent,
// with the state half changed and the loops over it half way. One that
// arrives meanwhile waits in m_late and is handled, in order, as soon as
// that work is done.
template <typename F>
void Hooks::alone(F work)
{
    if (m_busy) { work(); return; }
    m_busy = true;
    work();
    while (!m_late.empty()) {
        const auto e = m_late.front();
        m_late.pop_front();
        onWinEvent(e.first, e.second);
    }
    m_busy = false;
}

// The window with the keyboard is on another monitor than it was, and no
// hand moved it there (Win+Shift+Arrow, its app): told once.
void Hooks::fgMoved(HWND h)
{
    if (!m_enabled || !m_ev.moved || D.active || m_btn || GetAncestor(h, GA_ROOT) != h || IsIconic(h)) return;
    HMONITOR m = MonitorFromWindow(h, MONITOR_DEFAULTTONULL);
    if (!m) return;
    if (m_fgMonWin != h) { m_fgMonWin = h; m_fgMon = m; return; }
    if (m == m_fgMon) return;
    m_fgMon = m;
    debug(QStringLiteral("moved to another monitor %1").arg(Windows::hex(h)));
    m_ev.moved(h);
}

// fgMoved knows a move only of a window it saw on its old monitor first. The
// keyboard comes to a window with no word of it often enough (picked in a
// switcher, or it had it when tuck started), and then the first that was
// heard of that window was the move itself, which went unsaid. So with
// every window event the window that has the keyboard now is looked at: a
// new one is noted where it lies, before it goes anywhere. Not a switcher
// (see EVENT_SYSTEM_FOREGROUND below), and one found to be none to note is
// not asked about again while it keeps the keyboard.
void Hooks::noteForeground()
{
    HWND f = GetForegroundWindow();
    if (!f || f == m_fgMonWin || f == m_fgNot) return;
    if (GetAncestor(f, GA_ROOT) != f || IsIconic(f) || (switcher(f) && !Windows::ownProcess(f))) { m_fgNot = f; return; }
    m_fgNot = nullptr;
    if (HMONITOR m = MonitorFromWindow(f, MONITOR_DEFAULTTONULL)) { m_fgMonWin = f; m_fgMon = m; }
}

void Hooks::onMessage(MSG &msg)
{
    switch (msg.message) {
    case WM_HOTKEY: {
        const size_t i = size_t(msg.wParam) - 1;
        if (!m_recording && i < m_registered.size() && m_ev.hotkey) m_ev.hotkey(m_registered[i].action);
        break;
    }
    case MsgHotkeys:
        syncHotkeys();
        break;
    case MsgRecorded:
        // The key never got there, so the modifiers' release would be taken
        // alone: Win's opens Start, Alt's puts the window in its menu.
        if (msg.wParam & (MOD_WIN | MOD_ALT)) Windows::sendUnassignedKey();
        if (m_ev.recorded) m_ev.recorded(UINT(msg.wParam), UINT(msg.lParam));
        break;
    case MsgReset:
        m_sent = {};
        if (m_enabled && !D.active) startTimer(m_ptTimer, m_ptOn, PT_MS);
        break;
    case MsgPress:
        onPress({ LONG(msg.wParam), LONG(msg.lParam) });
        break;
    case MsgJump: {
        m_jumpDue = false;
        HWND fg = GetForegroundWindow();
        wchar_t cls[64] = {};
        if (fg) GetClassNameW(fg, cls, 64);
        debug(QStringLiteral("pointer jumped from %1 %2 to %3 %4%5, foreground %6 %7")
                  .arg(m_jump.from.x).arg(m_jump.from.y).arg(m_jump.to.x).arg(m_jump.to.y)
                  .arg(m_jump.injected ? QStringLiteral(" (injected input)") : QStringLiteral(" (set, not moved)"))
                  .arg(Windows::hex(fg), QString::fromWCharArray(cls)));
        break;
    }
    case MsgRelease:
        onRelease();
        break;
    case MsgOnTop:
        if (m_topTimer) {
            LARGE_INTEGER due;
            due.QuadPart = -LONGLONG(TOP_MS) * 10000;
            SetWaitableTimer(m_topTimer, &due, 0, nullptr, nullptr, FALSE);
        }
        break;
    case MsgParked:
        frameParked(HWND(msg.wParam), unsigned(msg.lParam));
        break;
    case MsgTracking:
        syncHotkeys();
        if (!m_enabled) {
            stopTimer(m_ptTimer, m_ptOn);
            m_cand = m_sent = {}; m_n = 0;
            m_pStash = m_pDown = false;
        }
        break;
    default:
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

void Hooks::startTimer(HANDLE t, bool &on, int ms)
{
    if (on || !t) return;
    LARGE_INTEGER due;
    due.QuadPart = -LONGLONG(ms) * 10000;   // relative, 100 ns units
    on = SetWaitableTimer(t, &due, ms, nullptr, nullptr, FALSE);
}

void Hooks::stopTimer(HANDLE t, bool &on)
{
    if (!on) return;
    CancelWaitableTimer(t);
    on = false;
}

// What should be registered: every binding with a key while the mode is on,
// the tile ones only while the stage tiles, none while a shortcut is being
// recorded. Registered afresh only when that changes, which a change of the
// tracking alone (sent with every stash) never does.
void Hooks::syncHotkeys()
{
    std::vector<Binding> want;
    if (m_enabled && !m_recording) {
        std::lock_guard<std::mutex> g(m_mx);
        for (const auto &b : m_bindings)
            if (b.vk && (!b.tile || m_tiling)) want.push_back(b);
    }
    if (want == m_registered) return;
    for (size_t i = 0; i < m_registered.size(); ++i) UnregisterHotKey(nullptr, int(i) + 1);
    m_registered = std::move(want);
    QStringList taken;
    for (size_t i = 0; i < m_registered.size(); ++i) {
        const Binding &b = m_registered[i];
        if (RegisterHotKey(nullptr, int(i) + 1, b.mods | MOD_NOREPEAT, b.vk)) continue;
        taken << b.id;
        if (m_ev.log) m_ev.log(QStringLiteral("hotkey %1 (mods %2, key %3) is taken by another app")
                                   .arg(b.id).arg(b.mods).arg(b.vk));
    }
    // Recording lets go of them all; that says nothing about who has them.
    if (m_recording || taken == m_taken) return;
    m_taken = taken;
    if (m_ev.hotkeysTaken) m_ev.hotkeysTaken(taken);
}

// ── The low-level mouse hook: keep it tiny ─────────────────────────────

LRESULT CALLBACK Hooks::mouseProc(int code, WPARAM wp, LPARAM lp)
{
    if (code == HC_ACTION && s_self && s_self->m_enabled) {
        auto *m = reinterpret_cast<MSLLHOOKSTRUCT *>(lp);
        if (wp != WM_MOUSEMOVE && wp != WM_MOUSEWHEEL && wp != WM_MOUSEHWHEEL) s_self->m_inputAt = GetTickCount64();
        switch (wp) {
        case WM_MOUSEMOVE:
            if (s_self->m_debug) s_self->noteMove(m->pt, m->flags);
            s_self->onMove();
            break;
        case WM_LBUTTONDOWN: if (s_self->onDown(m->pt)) return 1; break;
        case WM_LBUTTONUP: if (s_self->onUp()) return 1; break;
        }
    }
    return CallNextHookEx(nullptr, code, wp, lp);
}

// Alt+drag tools (AltSnap) install their own mouse hook the moment Alt goes
// down, which puts it ahead of ours and eats the Win+Alt+click before we see
// it. The newest low-level hook runs first, so when Win+Alt comes down we
// hook again, a beat later so we land after theirs.
LRESULT CALLBACK Hooks::keyProc(int code, WPARAM wp, LPARAM lp)
{
    if (code == HC_ACTION && s_self) s_self->m_inputAt = GetTickCount64();
    // Recording a shortcut: the first key that is no modifier is the
    // shortcut, whatever else would take it, and goes nowhere; nor does its
    // release. Input tuck sends itself (sendUnassignedKey) is no key press.
    if (code == HC_ACTION && s_self && s_self->m_recording) {
        const auto *k = reinterpret_cast<KBDLLHOOKSTRUCT *>(lp);
        if (!(k->flags & LLKHF_INJECTED) && !modifierKey(k->vkCode)) {
            if (wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN) {
                if (s_self->m_recVk != k->vkCode)
                    PostThreadMessageW(s_self->m_tid, MsgRecorded, WPARAM(heldMods()), LPARAM(k->vkCode));
                s_self->m_recVk = k->vkCode;
                return 1;
            }
            if (k->vkCode == s_self->m_recVk) { s_self->m_recVk = 0; return 1; }
        }
    } else if (code == HC_ACTION && s_self && s_self->m_recVk && (wp == WM_KEYUP || wp == WM_SYSKEYUP)
               && reinterpret_cast<KBDLLHOOKSTRUCT *>(lp)->vkCode == s_self->m_recVk) {
        // The key that ended a recording comes up after it: it never went down.
        s_self->m_recVk = 0;
        return 1;
    }
    if (code == HC_ACTION && s_self && s_self->m_enabled && (wp == WM_KEYDOWN || wp == WM_SYSKEYDOWN)) {
        DWORD vk = reinterpret_cast<KBDLLHOOKSTRUCT *>(lp)->vkCode;
        bool win = vk == VK_LWIN || vk == VK_RWIN, alt = vk == VK_LMENU || vk == VK_RMENU;
        if ((win && down(VK_MENU)) || (alt && (down(VK_LWIN) || down(VK_RWIN))))
            PostThreadMessageW(s_self->m_tid, MsgOnTop, 0, 0);
    }
    return CallNextHookEx(nullptr, code, wp, lp);
}

void Hooks::rehookMouse()
{
    HHOOK h = SetWindowsHookExW(WH_MOUSE_LL, mouseProc, GetModuleHandleW(nullptr), 0);
    if (!h) return;
    if (m_mouse) UnhookWindowsHookEx(m_mouse);
    m_mouse = h;
}

// TUCK_DEBUG only: the pointer arriving far from where the last move left
// it. A hand moves it a little at a time; a jump was put there (SetCursorPos
// by some program, which the hook never sees, or injected input). Noted here
// and told after the hook returns (MsgJump), with what has the keyboard.
void Hooks::noteMove(POINT p, DWORD flags)
{
    const bool jumped = m_moveSeen && std::abs(p.x - m_lastMove.x) + std::abs(p.y - m_lastMove.y) > px(250);
    if (jumped && !m_jumpDue) {
        m_jump = { m_lastMove, p, (flags & LLMHF_INJECTED) != 0 };
        m_jumpDue = true;
        PostThreadMessageW(m_tid, MsgJump, 0, 0);
    }
    m_lastMove = p;
    m_moveSeen = true;
}

void Hooks::onMove()
{
    if (!D.active) startTimer(m_ptTimer, m_ptOn, PT_MS);
}

// Win+Alt+click on a stash is a swap: swallowed here, so the app never sees
// it. Everything else is only noted and looked at after the hook returns.
// The button state itself is kept right here (the hook runs on this thread):
// the app's move loop can start, and its MOVESIZESTART reach us, before a
// posted press would have been read.
bool Hooks::onDown(POINT p)
{
    if ((down(VK_LWIN) || down(VK_RWIN)) && down(VK_MENU)) {
        if (HWND s = stashAt(p)) {
            m_swallowUp = true;
            Windows::sendUnassignedKey();   // or the Win release opens Start
            if (m_ev.swap) m_ev.swap(s);
            return true;
        }
    }
    m_downAt = p;
    m_btn = true;
    PostThreadMessageW(m_tid, MsgPress, WPARAM(p.x), LPARAM(p.y));
    return false;
}

bool Hooks::onUp()
{
    if (m_swallowUp.exchange(false)) return true;
    m_btn = false;
    PostThreadMessageW(m_tid, MsgRelease, 0, 0);
    return false;
}

// ── Click watch ────────────────────────────────────────────────────────
// A press in a stash says you are working there; only reported when it
// matters: a press on a stash, or the first press elsewhere after one.

void Hooks::onPress(POINT p)
{
    if (m_ev.anyPress) m_ev.anyPress(p.x, p.y);
    // A press on a switcher: what comes to the front next was picked there,
    // as when the switcher takes the keyboard (onForeground). A click on a
    // secondary monitor's taskbar never does (measured), so the press is
    // what says it there.
    const HWND root = Windows::rootAt(p);
    m_pressAt = GetTickCount64();
    m_pressOnShell = root && switcher(root) && !Windows::ownProcess(root);
    if (m_pressOnShell && !m_fgShell) {
        m_pressShell = GetTickCount64();
        m_trailing = false;
        m_before = m_fgApp;
        m_went = nullptr;
        debug(QStringLiteral("press on a switcher, before %1").arg(Windows::hex(m_before)));
    }
    if (HWND s = stashAt(p)) {
        m_pStash = m_pDown = true;
        if (m_ev.pressed) m_ev.pressed(s);
    } else if (m_pStash) {
        m_pStash = false;
        if (m_ev.pressed) m_ev.pressed(nullptr);
    }
}

void Hooks::onRelease()
{
    if (!m_pDown) return;
    m_pDown = false;
    if (m_ev.released) m_ev.released();
}

// ── Pointer tracker ────────────────────────────────────────────────────
// What the pointer rests on: a stash, or off every stash the stage (between
// the hairlines) or somewhere else ("edge"). A state must hold for PT_TICKS
// samples before it is sent, and only changes are sent. The timer runs only
// while something is pending: a move starts it, a settled state stops it.

void Hooks::pointerTick()
{
    if (!m_enabled || D.active) { m_cand = {}; m_n = 0; stopTimer(m_ptTimer, m_ptOn); return; }
    POINT p;
    if (!GetCursorPos(&p)) return;
    HWND root = Windows::rootAt(p);
    // A clipped stash's strip is a window of ours (Clips.h): on it is on
    // the stash.
    if (HWND shown = ClipHosts::stashOf(root)) root = shown;
    // Over our own windows (the tray menu) or a popup menu: says nothing
    // about the stash, so the state stands.
    wchar_t cls[64] = {};
    if (root) GetClassNameW(root, cls, 64);
    bool skip = root && (Windows::ownProcess(root) || wcscmp(cls, L"#32768") == 0 || wcscmp(cls, L"tooltips_class32") == 0);
    if (!skip) {
        HWND s = stashAt(root);
        Rest now{ s, s ? Where::On : onStage(p) ? Where::Stage : Where::Edge };
        // The pointer rests on a stash only while the stash is still: one
        // that is travelling passed under the pointer, the pointer didn't
        // come to it (a window swapped off the stage slides out from under
        // a pointer lying there, and would be taken for hovered and come
        // straight back out). Counted again from where it stops.
        RECT at{};
        if (s) GetWindowRect(s, &at);
        if (now == m_cand && EqualRect(&at, &m_candAt)) ++m_n;
        else { m_cand = now; m_candAt = at; m_n = 1; }
        if (m_n < PT_TICKS) return;
        if (now != m_sent) {
            m_sent = now;
            static const QString names[] = { {}, QStringLiteral("on"), QStringLiteral("stage"), QStringLiteral("edge") };
            if (m_ev.pointer) m_ev.pointer(s, names[int(now.where)]);
        }
    }
    stopTimer(m_ptTimer, m_ptOn);
}

// ── Drag tracker ───────────────────────────────────────────────────────
// A title-bar drag runs Windows' own move loop, bracketed by MOVESIZESTART
// and MOVESIZEEND. In between a timer samples the cursor and streams the
// hovered zone; on release the drop goes to StashService, which decides.
// MOVESIZE also brackets resizes, told apart at the start by what the
// window says is where it was grabbed (its own hit test: apps that draw
// their own frame have resize bands of their own depth), reported as
// `resized`, never as a drop. Without an answer, an edge band (the invisible
// resize frame, or just inside the visible edge) stands in. Alt+drag tools
// (AltSnap) take the press before our hook sees it and resize with the right
// button from anywhere in the window, so a move loop that starts with no
// press of ours and the right button down is a resize. AltSnap's hook eats
// both buttons, though (measured: neither shows as down), so its resizes are
// caught as the window changes size while the loop runs (dragTick). The
// size at the end can't decide it: Windows Snap (if edge snapping is on)
// resizes a moved window just before the move ends.
// The window's rect at the start comes along, since by the time it is dropped
// the window is wherever the hand (or Snap) left it.
// During a move Windows clips the cursor to the work area, which our AppBars
// keep off the gutters: the window would stop at the stage's edge, and a
// stash grabbed in its gutter would have the cursor yanked onto the stage.
// So a move lets go of the clip (unclip); the move loop follows the cursor
// out, and puts the clip back itself when it ends. Resizes keep it.
// The clip can already have pulled the cursor (and the window with it) onto
// the stage by the time we hear of the move, so the drag is measured from
// where the button went down, and the cursor goes back there.
// A tile (tiling on the stage) is followed more closely: its move streams
// its hover over the stage too, so where it would land among the others can
// be shown, and its resize is reported as it goes (tileResize).

void Hooks::dragBegin(HWND h)
{
    if (!m_enabled) return;
    POINT p;
    RECT r;
    if (!GetCursorPos(&p) || !Windows::visibleRect(h, r)) return;
    if (m_btn) p = m_downAt;   // a mouse drag: its grab point (a keyboard move has none)
    D = {};
    D.active = true;
    D.h = h;
    D.p0 = D.prev = p;
    D.ax = r.left; D.ay = r.top;
    D.w0 = r.right - r.left; D.h0 = r.bottom - r.top;
    D.cx0 = r.left + D.w0 / 2; D.cy0 = r.top + D.h0 / 2;
    D.mon0 = MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST);
    D.stashed = isStash(h);
    D.max0 = IsZoomed(h);
    D.tiled = isTile(h);
    D.sent = r;   // nothing to say until it differs from where it started
    DWORD_PTR hit = 0;
    if (D.max0) D.sized = false;
    else if (!m_btn && down(VK_RBUTTON)) D.sized = true;
    else if (m_btn && SendMessageTimeoutW(h, WM_NCHITTEST, 0, MAKELPARAM(p.x, p.y), SMTO_ABORTIFHUNG, 50, &hit))
        D.sized = (LONG(hit) >= HTLEFT && LONG(hit) <= HTBOTTOMRIGHT) || LONG(hit) == HTSIZE;
    else {
        int band = px(6);
        D.sized = p.x < r.left + band || p.x >= r.right - band || p.y >= r.bottom - band || p.y < r.top + px(3);
    }
    m_shake.begin(p.x, p.y);
    if (!D.sized) unclip();
    debug(QStringLiteral("drag begin %1 stashed=%2 sized=%3 hit=%4").arg(Windows::hex(h)).arg(D.stashed).arg(D.sized).arg(LONG(hit)));
    stopTimer(m_ptTimer, m_ptOn);
    startTimer(m_dragTimer, m_dragOn, DRAG_MS);
    if (m_ev.dragBegin) m_ev.dragBegin(h);
}

// The release decides, not a pause: a stash with the pointer over the stage,
// once the drag has travelled TRAVEL, is armed at once (the ghost shows the
// stage) and letting go takes it out. Short of TRAVEL, a click or a nudge on
// a peeking stash puts it back; within its gutter it is rearranging.
// (stash.lua and earlier builds held it still for 450 ms first.)
bool Hooks::armTick(Area z)
{
    if (!D.stashed) return false;
    bool was = D.armed;
    D.armed = !D.sized && z == Area::Focus && D.maxd >= px(TRAVEL);
    return D.armed != was;
}

void Hooks::dragTick()
{
    if (!D.active) return;
    POINT p;
    if (!GetCursorPos(&p)) return;
    ++D.ticks;
    D.maxd = std::max(D.maxd, int(std::abs(p.x - D.p0.x) + std::abs(p.y - D.p0.y)));
    // AltSnap hides its buttons from us (its hook runs first and eats
    // them), so its resizes start out looking like moves. A window that
    // changes size while the loop runs is being resized: a move keeps its
    // size (Snap is off while the mode is on), unless it went to a monitor
    // with another DPI or started maximized (it is restored as it goes).
    // Whatever the drag had streamed is let go.
    if (!D.sized && !D.max0 && D.ticks > 1) {
        RECT r;
        if (Windows::visibleRect(D.h, r) && MonitorFromWindow(D.h, MONITOR_DEFAULTTONEAREST) == D.mon0
                && (std::abs((r.right - r.left) - D.w0) > px(4) || std::abs((r.bottom - r.top) - D.h0) > px(4))) {
            D.sized = true;
            D.armed = false;
            debug(QStringLiteral("drag %1 is a resize").arg(Windows::hex(D.h)));
            if (m_ev.dragIdle) m_ev.dragIdle();
        }
    }
    tileResize();
    // A resize lands nowhere: no hairline flash, no arming.
    if (D.sized) { D.prev = p; return; }
    unclip();
    auto [cx, cy] = dragCentre(p);
    bool byCenter, shake;
    {
        std::lock_guard<std::mutex> g(m_mx);
        // Wide or compact is the monitor's own: the one the cursor is on.
        byCenter = m_t.byCenter;
        for (auto &z : m_t.zones)
            if (p.x >= z.x0 && p.x < z.x1 && p.y >= z.y0 && p.y < z.y1) { byCenter = z.byCenter; break; }
        byCenter = byCenter && !D.stashed;
        shake = m_t.shake && !D.stashed;
    }
    // A window from the stage shaken: the others go to the stash. Title-bar
    // drags and AltSnap's (it announces its moves as a move loop) alike.
    if (shake && m_shake.feed(p.x, p.y, (long long)GetTickCount64(), px(ShakeDetector::MinLeg)) && m_ev.shaken)
        m_ev.shaken(D.h);
    // The cursor in a gutter says that gutter. Otherwise a wide screen goes by
    // the window's centre, so a narrow gutter needn't be hit with the cursor
    // (a wide window can't get its centre over the hairline before the cursor
    // reaches the screen's edge, hence the cursor first).
    Area z = zoneAt(p.x, p.y);
    auto side = [](Area a) { return a == Area::Left || a == Area::Right; };
    if (byCenter && !side(z)) z = zoneAt(cx, cy);
    bool armChanged = armTick(z);
    bool inGutter = side(z) || (D.stashed && z == Area::Focus);
    bool moved = std::abs(p.y - D.lastY) > px(6) || (byCenter && p.x != D.prev.x);
    // A tile over the stage streams as well: which tile it is over, and
    // which side of that one, changes as it goes, sideways as much as up
    // and down.
    if (D.tiled && z == Area::Focus) {
        inGutter = true;
        moved = moved || std::abs(p.x - D.lastX) > px(6);
    }
    // From one monitor's stage onto another's the area stays "focus", but
    // where the window lands does not: the monitor under the cursor counts
    // as much as the area (the service shows the stage it would take).
    const int on = zoneIndexAt(p.x, p.y);
    if (D.zone != z || D.on != on || armChanged || (inGutter && moved && D.ticks - D.lastWrite >= 2)) {
        D.zone = z; D.on = on; D.lastX = p.x; D.lastY = p.y; D.lastWrite = D.ticks;
        if (m_ev.dragHover) m_ev.dragHover(QString::fromLatin1(name(z)), p.x, p.y, D.h, cx, cy, D.armed);
    }
    D.prev = p;
}

// A tile's resize, live: its visible rect, whenever it differs from the one
// last reported. Called as the window says it moved (LOCATIONCHANGE, which
// follows the hand as closely as the app keeps up, closer than the tick) and
// from every drag tick (the frame bounds can settle a moment after the
// event, and the tick is what finds AltSnap's resizes). The other tiles are
// moved to fit from this, so only this window's own rect is ever read:
// theirs changing meanwhile says nothing here. A window that started
// maximized is being restored by its drag, never resized as a tile.
void Hooks::tileResize()
{
    if (!D.active || !D.tiled || !D.sized || D.max0) return;
    RECT r;
    if (!Windows::visibleRect(D.h, r) || EqualRect(&r, &D.sent)) return;
    D.sent = r;
    if (m_ev.tileResizing) m_ev.tileResizing(D.h, r.left, r.top, r.right - r.left, r.bottom - r.top);
}

// Where the dragged window's centre is: where it started plus the cursor's
// travel, kept on the monitor the cursor is on. With the clip released the
// cursor can run on past the point where Windows stops the window at the
// screen's edge, and a centre off the monitor would land in no zone.
std::pair<int, int> Hooks::dragCentre(POINT p)
{
    int cx = D.cx0 + (p.x - D.p0.x), cy = D.cy0 + (p.y - D.p0.y);
    std::lock_guard<std::mutex> g(m_mx);
    for (auto &z : m_t.zones) {
        if (p.x >= z.x0 && p.x < z.x1 && p.y >= z.y0 && p.y < z.y1)
            return { std::clamp(cx, z.x0, z.x1 - 1), std::clamp(cy, z.y0, z.y1 - 1) };
    }
    return { cx, cy };
}

// The move loop sets its clip as it starts, which can be just after
// MOVESIZESTART reaches us, so every drag tick checks it again.
bool Hooks::releaseClip(RECT &c)
{
    RECT vs{ GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN) };
    vs.right = vs.left + GetSystemMetrics(SM_CXVIRTUALSCREEN);
    vs.bottom = vs.top + GetSystemMetrics(SM_CYVIRTUALSCREEN);
    if (!GetClipCursor(&c) || EqualRect(&c, &vs)) return false;
    ClipCursor(nullptr);
    return true;
}

// The first time it lets go, a cursor the clip pulled off the grab point
// goes back to it, and the move loop brings the window back under it.
void Hooks::unclip()
{
    RECT c;
    if (!releaseClip(c) || D.unclipped) return;
    D.unclipped = true;
    if (!PtInRect(&c, D.p0)) {
        debug(QStringLiteral("pointer: tuck puts it back on the drag's grab point %1 %2").arg(D.p0.x).arg(D.p0.y));
        SetCursorPos(D.p0.x, D.p0.y);
    }
}

void Hooks::dragEnd(HWND h)
{
    debug(QStringLiteral("drag end %1 (active=%2 for %3)").arg(Windows::hex(h)).arg(D.active).arg(Windows::hex(D.h)));
    if (!D.active || h != D.h) return;
    D.active = false;
    // Where the hand left it is the drop's to judge, not a move of its own.
    // It has the keyboard now, whatever was last seen taking it (AltSnap's
    // own window, during its drags).
    if (HMONITOR m = MonitorFromWindow(h, MONITOR_DEFAULTTONULL)) { m_fgMonWin = h; m_fgMon = m; }
    stopTimer(m_dragTimer, m_dragOn);
    if (m_ev.dragIdle) m_ev.dragIdle();
    POINT p = D.prev;
    GetCursorPos(&p);
    int moved = std::abs(p.x - D.p0.x) + std::abs(p.y - D.p0.y);
    auto [cx, cy] = dragCentre(p);
    D.maxd = std::max(D.maxd, moved);
    // Where it is let go is what counts, also when the hand got there
    // between two ticks.
    armTick(zoneAt(p.x, p.y));
    if (D.stashed && D.armed) { cx = p.x; cy = p.y; }
    if (m_ev.dropped)
        m_ev.dropped({ h, p.x, p.y, moved, cx, cy, D.maxd, D.ax, D.ay, D.w0, D.h0, D.armed, D.sized, D.max0 });
    m_sent = {};
    if (m_enabled) startTimer(m_ptTimer, m_ptOn, PT_MS);
}

// ── Window lifecycle ───────────────────────────────────────────────────

void CALLBACK Hooks::winEventProc(HWINEVENTHOOK, DWORD ev, HWND h, LONG obj, LONG child, DWORD, DWORD)
{
    if (!s_self || !h || obj != OBJID_WINDOW || child != CHILDID_SELF) return;
    Hooks *self = s_self;
    if (self->m_busy) { self->m_late.emplace_back(ev, h); return; }
    self->alone([=] { self->onWinEvent(ev, h); });
}

namespace {
// A private event number (in the range Windows leaves to apps) for
// ownForegroundProc's events, so they queue in m_late with the rest.
constexpr DWORD EVENT_OWN_FOREGROUND = 0xAF00;
} // namespace

void CALLBACK Hooks::ownForegroundProc(HWINEVENTHOOK, DWORD, HWND h, LONG obj, LONG child, DWORD, DWORD)
{
    if (!s_self || !h || obj != OBJID_WINDOW || child != CHILDID_SELF) return;
    Hooks *self = s_self;
    if (self->m_busy) { self->m_late.emplace_back(EVENT_OWN_FOREGROUND, h); return; }
    self->alone([=] { self->onWinEvent(EVENT_OWN_FOREGROUND, h); });
}

void Hooks::onWinEvent(DWORD ev, HWND h)
{
    noteForeground();
    // What the rail's window list cares about. A destroyed window can't be
    // asked whether it was top-level; Backend throttles the rest.
    switch (ev) {
    case EVENT_OBJECT_DESTROY:
        if (m_ev.windows) m_ev.windows();
        break;
    case EVENT_OBJECT_SHOW: case EVENT_OBJECT_HIDE: case EVENT_OBJECT_CLOAKED: case EVENT_OBJECT_UNCLOAKED:
    case EVENT_SYSTEM_FOREGROUND: case EVENT_SYSTEM_MINIMIZESTART: case EVENT_SYSTEM_MINIMIZEEND:
        if (m_ev.windows && GetAncestor(h, GA_ROOT) == h) m_ev.windows();
        break;
    }

    switch (ev) {
    case EVENT_OBJECT_LOCATIONCHANGE: {
        if (D.active && h == D.h) tileResize();
        if (h == GetForegroundWindow()) { checkFullscreen(); fgMoved(h); }
        // A top-level window going maximized, reported once: a stash leaves
        // the stash, and on the stage it fills instead (StashService's Fill).
        if (!m_enabled) { m_zoomed.clear(); break; }
        if (GetAncestor(h, GA_ROOT) != h) break;
        if (!IsZoomed(h)) { m_zoomed.erase(h); break; }
        if (m_zoomed.insert(h).second && m_ev.maximized) m_ev.maximized(h);
        break;
    }
    case EVENT_OBJECT_NAMECHANGE:
        if (isStash(h) && m_ev.title) {
            wchar_t t[512];
            int n = GetWindowTextW(h, t, 512);
            m_ev.title(h, QString::fromWCharArray(t, n));
        }
        break;
    case EVENT_SYSTEM_FOREGROUND:
        if (m_ev.foreground) m_ev.foreground(h);
        askFrames();
        onForeground(h);
        checkFullscreen();
        // Not a switcher: it gives the keyboard back to the window that had
        // it, or on to the one picked, often with no word of that, and the
        // window tracked would be lost with it (fgMoved).
        if (!m_fgShell && GetAncestor(h, GA_ROOT) == h && !IsIconic(h)) {
            m_fgMonWin = h;
            m_fgMon = MonitorFromWindow(h, MONITOR_DEFAULTTONULL);
        }
        break;
    case EVENT_OWN_FOREGROUND:
        // One of tuck's windows has the keyboard (Pocket, say, which opens
        // an app that doesn't take it): it is what a switcher took it from,
        // so a click there on the window in front before is a pick. Never a
        // pick itself, and nothing else is told.
        if (GetAncestor(h, GA_ROOT) != h) break;
        debug(QStringLiteral("foreground %1 (tuck)").arg(Windows::hex(h)));
        m_fgShell = false;
        m_fgApp = h;
        break;
    case EVENT_SYSTEM_MOVESIZESTART: dragBegin(h); break;
    case EVENT_SYSTEM_MOVESIZEEND: dragEnd(h); break;
    case EVENT_SYSTEM_MINIMIZESTART:
        if (m_debug && GetAncestor(h, GA_ROOT) == h) {
            POINT p{};
            GetCursorPos(&p);
            debug(QStringLiteral("minimized %1, pointer at %2 %3").arg(Windows::hex(h)).arg(p.x).arg(p.y));
        }
        if (h == m_before && (m_fgShell || switcherPressed())) m_went = h;
        // A tile too: it gives its tile back.
        if ((isStash(h) || isTile(h)) && m_ev.minimized) m_ev.minimized(h);
        break;
    case EVENT_SYSTEM_MINIMIZEEND: onRestored(h); break;
    case EVENT_OBJECT_CLOAKED:
        if (GetAncestor(h, GA_ROOT) == h && m_known.count(h)) watchFrame(h);
        break;
    case EVENT_OBJECT_UNCLOAKED:
        m_frames.erase(h);
        [[fallthrough]];
    case EVENT_OBJECT_SHOW: {
        if (ev == EVENT_OBJECT_SHOW && GetAncestor(h, GA_ROOT) == h) m_shownAt[h] = GetTickCount64();
        onShown(h);
        wchar_t cls[32];
        if (!GetClassNameW(h, cls, 32)) break;
        if (!wcscmp(cls, L"ControlCenterWindow")) { if (m_ev.flyoutShown) m_ev.flyoutShown(h); }
        else if (ev == EVENT_OBJECT_SHOW && (!wcscmp(cls, L"Shell_TrayWnd") || !wcscmp(cls, L"Shell_SecondaryTrayWnd")))
            { if (m_ev.taskbarShown) m_ev.taskbarShown(); }
        break;
    }
    case EVENT_OBJECT_DESTROY:
    case EVENT_OBJECT_HIDE:
        if (h == m_before && (m_fgShell || switcherPressed())) m_went = h;
        if (ev == EVENT_OBJECT_DESTROY) { m_zoomed.erase(h); m_known.erase(h); m_shownAt.erase(h); m_frames.erase(h); }
        if (isStash(h) || isTile(h)) {
            if (m_ev.gone) m_ev.gone(h, ev == EVENT_OBJECT_DESTROY);
        }
        break;
    }
}

// ── Picks ──────────────────────────────────────────────────────────────
// Windows' own switchers can't be told what a click in them does, but each
// takes the keyboard while it is used and hands it to the window picked:
// a window that comes to the front straight after one of them was picked
// there. Not the window that had the keyboard before the switcher did: it
// gets it back when the switcher is closed without a choice (Escape in
// Alt+Tab, a click on the clock), and nobody picked that.
// Alt+Tab takes the keyboard once more as it closes, a moment after handing
// it to the pick (measured: 30 ms after), and whatever comes to the front
// after that wasn't picked either: with Windows activating the window
// under the pointer, that was the window just swapped off the stage,
// sliding into its gutter under a pointer lying there, which was then
// swapped straight back.
namespace {

// The taskbar and its thumbnails, Alt+Tab and Task View (and the window
// Windows parks the keyboard on while they are up).
bool switcher(HWND h)
{
    static const wchar_t *const classes[] = {
        L"Shell_TrayWnd", L"Shell_SecondaryTrayWnd", L"TaskListThumbnailWnd", L"XamlExplorerHostIslandWindow",
        L"MultitaskingViewFrame", L"TaskSwitcherWnd", L"ForegroundStaging" };
    wchar_t cls[64];
    HWND root = GetAncestor(h, GA_ROOT);
    if (!root || !GetClassNameW(root, cls, 64)) return false;
    for (const wchar_t *c : classes) if (!wcscmp(cls, c)) return true;
    // The shell's own popups, opened from the taskbar: Start, Search, the
    // notification area's overflow, Quick Settings. Part of the taskbar, as
    // a switcher: closing one hands the keyboard back to the window that
    // had it, which nobody picked (it came out of the stash, measured).
    if (wcscmp(cls, L"Windows.UI.Core.CoreWindow") && wcscmp(cls, L"TopLevelWindowForOverflowXamlIsland")
        && wcscmp(cls, L"ControlCenterWindow") && wcscmp(cls, L"NotifyIconOverflowWindow"))
        return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(root, &pid);
    HANDLE p = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!p) return false;
    wchar_t path[MAX_PATH];
    DWORD n = MAX_PATH;
    const bool got = QueryFullProcessImageNameW(p, 0, path, &n);
    CloseHandle(p);
    if (!got) return false;
    const wchar_t *exe = wcsrchr(path, L'\\');
    exe = exe ? exe + 1 : path;
    static const wchar_t *const shell[] = { L"explorer.exe", L"StartMenuExperienceHost.exe", L"SearchHost.exe",
                                            L"ShellExperienceHost.exe", L"ShellHost.exe" };
    for (const wchar_t *s : shell) if (!_wcsicmp(exe, s)) return true;
    return false;
}

constexpr ULONGLONG PICK_MS = 1000;   // a pick and its restore belong together within this
constexpr ULONGLONG TRAIL_MS = 300;   // a switcher back this soon after a pick is the same one, closing
constexpr ULONGLONG INPUT_MS = 150;   // a key or click this long before a switcher took the keyboard is its own
constexpr ULONGLONG CLICK_MS = 500;   // a window to the front this soon after a click on a switcher was picked there

} // namespace

bool Hooks::switcherPressed() const
{
    return m_pressShell && GetTickCount64() - m_pressShell < PICK_MS;
}

void Hooks::onForeground(HWND h)
{
    const bool was = m_fgShell;
    m_fgShell = switcher(h) && !Windows::ownProcess(h);
    if (m_debug) {
        wchar_t cls[64] = {};
        GetClassNameW(h, cls, 64);
        POINT p{};
        GetCursorPos(&p);
        const ULONGLONG t = GetTickCount64();
        debug(QStringLiteral("foreground %1 %2%3, pointer at %4 %5, input %6 ms ago, switcher since %7 ms")
                  .arg(Windows::hex(h), QString::fromWCharArray(cls), m_fgShell ? QStringLiteral(" (switcher)") : QString())
                  .arg(p.x).arg(p.y).arg(qint64(t - m_inputAt)).arg(qint64(t - m_shellAt)));
    }
    const ULONGLONG now = GetTickCount64();
    if (m_fgShell) {
        if (!was) {
            m_shellAt = now;
            m_trailing = m_pick.h && now - m_pick.at < TRAIL_MS;
            if (!m_trailing) { m_before = m_fgApp; m_went = nullptr; }
        } else if (m_trailing && now - m_pick.at >= TRAIL_MS) {
            // The switcher on its way out is often the last foreground
            // change there is: the window picked keeps the keyboard and
            // nothing says so. A switcher seen later than that is a new
            // one, opened over the window picked, though none other was
            // seen in between.
            m_trailing = false;
            m_shellAt = now;
            m_before = m_fgApp;
            m_went = nullptr;
        }
        return;
    }
    m_fgApp = h;
    // Or a switcher was pressed a moment ago (a secondary taskbar): this is
    // the change that press made, and the next one is none of its doing.
    const bool pressed = !was && switcherPressed();
    m_pressShell = 0;
    const bool clicked = m_pressOnShell && now - m_pressAt < CLICK_MS;
    if (!(was || pressed) || m_trailing || (h == m_before && !clicked) || !m_enabled || !m_ev.picked || GetAncestor(h, GA_ROOT) != h) return;
    // Windows' "activate a window by hovering over it": the pointer resting
    // on the taskbar (a button, its thumbnail) gave the switcher the
    // keyboard, and resting on this window took it back. A pick is a click
    // or a key (Alt+Tab's release, Enter in Task View), there or just
    // before it (the press the switcher took the keyboard on).
    // Without the mouse hook there is no telling: as before.
    BOOL tracking = FALSE;
    if (was && m_mouse && SystemParametersInfoW(SPI_GETACTIVEWINDOWTRACKING, 0, &tracking, 0) && tracking
            && m_inputAt + INPUT_MS < m_shellAt) {
        debug(QStringLiteral("no pick: %1 took the keyboard on hover").arg(Windows::hex(h)));
        return;
    }
    // The window that had the keyboard went away in this very interaction
    // (minimized or closed from its taskbar button or thumbnail): Windows
    // hands the keyboard to the next window down, and nobody picked that.
    // Only when it was seen going while the switcher had the keyboard
    // (m_went): what m_before is by now says nothing, as it can be any
    // passing window that had the keyboard last.
    if (m_went && m_went == m_before) {
        debug(QStringLiteral("no pick: %1 went away").arg(Windows::hex(m_before)));
        return;
    }
    // A modal dialog in front of the window picked: the pick is its owner's.
    HWND t = h;
    const HWND owner = GetAncestor(h, GA_ROOTOWNER);
    if (owner && owner != h && IsWindowVisible(owner) && !IsWindowEnabled(owner)) t = owner;
    const bool restored = IsIconic(t) || (m_restore.h == t && now - m_restore.at < PICK_MS);
    // A window its app has only just shown (a new one, started from a pinned
    // taskbar button; one brought back by a click on its icon in the
    // notification area) was shown, not picked. It still counts as the last
    // pick for a restore that follows, and for the switcher on its way out.
    // Never a stash: that one is tuck's, and a pick always brings it out.
    const auto shown = m_shownAt.find(t);
    const bool fresh = !isStash(t)
        && (!m_known.count(t) || (shown != m_shownAt.end() && now - shown->second < PICK_MS));
    m_pick = { t, now, restored };
    if (fresh && !restored) {
        debug(QStringLiteral("no pick: %1 was just shown").arg(Windows::hex(t)));
        return;
    }
    m_ev.picked(t, restored);
}

// Back from minimized. Windows reports this before or after the window
// comes to the front: a pick it follows is told again, as a restore.
void Hooks::onRestored(HWND h)
{
    const ULONGLONG now = GetTickCount64();
    m_restore = { h, now, true };
    if (m_pick.h != h || m_pick.restored || now - m_pick.at >= PICK_MS || !m_enabled || !m_ev.picked) return;
    m_pick.restored = true;
    m_ev.picked(h, true);
}

// A top-level window shown, or uncloaked, for the first time: once it is
// visible and not cloaked it is known, and reported if it is an app window.
// Many apps show a window cloaked and uncloak it when it is painted, so a
// cloaked one waits for its uncloak.
// A packaged app's frame is new each time an app shows in it: it was
// forgotten while it was parked (frameParked). It is uncloaked, not shown,
// so it is stamped as just shown here: the foreground change that comes
// with it is no pick. A window coming back with its virtual desktop was
// never forgotten, and one back from minimized was never cloaked.
void Hooks::onShown(HWND h)
{
    if (GetAncestor(h, GA_ROOT) != h || m_known.count(h) || !IsWindowVisible(h)) return;
    DWORD cloaked = 0;
    DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof cloaked);
    if (cloaked) return;
    m_known.insert(h);
    m_shownAt[h] = GetTickCount64();
    if (!m_enabled) return;
    POINT p{};
    GetCursorPos(&p);
    // A dialog is no new app window: it is only centred on its stage. Not
    // one that shows in the middle of a drag (a pane or a tab torn off its
    // window): that one is going where the hand takes it.
    if (Windows::dialogLike(h)) {
        const bool dragged = m_btn && (std::abs(p.x - m_downAt.x) > px(8) || std::abs(p.y - m_downAt.y) > px(8));
        const HWND owner = Windows::realOwner(h) ? GetAncestor(h, GA_ROOTOWNER) : nullptr;
        if (m_ev.dialog && !dragged) m_ev.dialog(h, owner != h ? owner : nullptr, p.x, p.y);
        return;
    }
    if (!m_ev.opened || !isAppWindow(h)) return;
    m_ev.opened(h, p.x, p.y);
}

// A window an app opens as a window of its own: not owned (a dialog, a
// popup of its app), not a tool window, menu or always-on-top overlay, with
// a frame or a caption (not a splash screen) and big enough to be one.
bool Hooks::isAppWindow(HWND h)
{
    if (GetWindow(h, GW_OWNER)) return false;
    const LONG_PTR st = GetWindowLongPtrW(h, GWL_STYLE), ex = GetWindowLongPtrW(h, GWL_EXSTYLE);
    if (st & WS_CHILD) return false;
    if (ex & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST)) return false;
    if ((st & WS_CAPTION) != WS_CAPTION && !(st & WS_THICKFRAME)) return false;
    RECT r{};
    if (!GetWindowRect(h, &r)) return false;
    return r.right - r.left >= 240 && r.bottom - r.top >= 160;
}

// Every monitor whose front window covers it whole (and isn't maximized,
// which also overhangs it) shows something fullscreen, focused or not: a
// video stays fullscreen on one monitor while you work on another. The
// windows are walked front to back; on each monitor the first one that
// counts decides. A small always-on-top window (a picture-in-picture, a
// widget) in front doesn't, nor do ours (the rails are topmost). Reported
// on change only, as the monitors' names joined by '|'.
void Hooks::checkFullscreen()
{
    struct Ctx { DWORD self; std::vector<HMONITOR> decided; QStringList full; } c{ GetCurrentProcessId(), {}, {} };
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        if (!IsWindowVisible(h) || IsIconic(h) || Windows::isShellWindow(h)) return TRUE;
        DWORD pid = 0, cloaked = 0;
        GetWindowThreadProcessId(h, &pid);
        if (pid == c->self) return TRUE;
        DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
        RECT wr;
        if (cloaked || !GetWindowRect(h, &wr) || wr.right - wr.left < 8 || wr.bottom - wr.top < 8) return TRUE;
        HMONITOR hm = MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST);
        if (std::find(c->decided.begin(), c->decided.end(), hm) != c->decided.end()) return TRUE;
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (!GetMonitorInfoW(hm, &mi)) return TRUE;
        const bool covers = !IsZoomed(h) && wr.left <= mi.rcMonitor.left && wr.top <= mi.rcMonitor.top
                         && wr.right >= mi.rcMonitor.right && wr.bottom >= mi.rcMonitor.bottom;
        if (!covers && (GetWindowLongW(h, GWL_EXSTYLE) & WS_EX_TOPMOST)) return TRUE;
        c->decided.push_back(hm);
        if (covers) c->full << QString::fromWCharArray(mi.szDevice);
        return TRUE;
    }, LPARAM(&c));
    c.full.sort();
    const QString mons = c.full.join(u'|');
    if (mons == m_fsMon) return;
    m_fsMon = mons;
    if (m_ev.fullscreen) m_ev.fullscreen(mons);
}

// ── Lookups ────────────────────────────────────────────────────────────

bool Hooks::isStash(HWND h)
{
    std::lock_guard<std::mutex> g(m_mx);
    return m_t.stashes.count(h) > 0;
}

bool Hooks::isTile(HWND h)
{
    std::lock_guard<std::mutex> g(m_mx);
    return m_t.tiles.count(h) > 0;
}

// The stash under a point: the window there, or the stash owning it (a
// dialog of a stash counts as the stash). Anything else hides what is under it.
HWND Hooks::stashAt(POINT p)
{
    return stashAt(Windows::rootAt(p));
}

HWND Hooks::stashAt(HWND root)
{
    if (HWND shown = ClipHosts::stashOf(root)) root = shown;   // a clipped stash's strip (Clips.h)
    for (HWND r = root; r; r = GetWindow(r, GW_OWNER))
        if (isStash(r)) return r;
    return nullptr;
}

const char *Hooks::name(Area a)
{
    switch (a) {
    case Area::Left: return "left";
    case Area::Right: return "right";
    case Area::Focus: return "focus";
    default: return "none";
    }
}

Hooks::Area Hooks::zoneAt(int x, int y)
{
    std::lock_guard<std::mutex> g(m_mx);
    for (auto &z : m_t.zones) {
        if (x >= z.x0 && x < z.x1 && y >= z.y0 && y < z.y1) {
            if (z.left && x < z.fl) return Area::Left;
            if (z.right && x > z.fr) return Area::Right;
            return Area::Focus;
        }
    }
    return Area::None;
}

// Which of the zones (one per monitor tuck runs on) a point is on: its
// place in the list, or -1 on none.
int Hooks::zoneIndexAt(int x, int y)
{
    std::lock_guard<std::mutex> g(m_mx);
    for (size_t i = 0; i < m_t.zones.size(); ++i) {
        const Zone &z = m_t.zones[i];
        if (x >= z.x0 && x < z.x1 && y >= z.y0 && y < z.y1) return int(i);
    }
    return -1;
}

bool Hooks::onStage(POINT p)
{
    std::lock_guard<std::mutex> g(m_mx);
    for (auto &z : m_t.zones) {
        if (p.x >= z.x0 && p.x < z.x1 && p.y >= z.y0 && p.y < z.y1) {
            if ((z.left && p.x < z.fl) || (z.right && p.x > z.fr)) return false;
            return p.y >= z.uy;
        }
    }
    return false;
}
