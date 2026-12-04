#pragma once

#include "SideThread.h"

#include <QMap>
#include <QString>
#include <functional>
#include <memory>
#include <mutex>
#include <utility>
#include <vector>
#include <windows.h>

// The reserved strips, per monitor: one AppBar per stashing side of each
// monitor that stashes (the gutters) and one along its top or bottom (the
// rail's; `Top` names it either way), so maximized windows keep to each
// stage. Each bar is an invisible, click-through window; only its
// reservation matters. Windows' AppBar API is per monitor already: a bar's
// rect lies on its monitor's edge and only that monitor's work area shrinks.
// Monitors go by their GDI device name (`\\.\DISPLAY1`), as everywhere else.
//
// The bars and every AppBar call live on a thread of their own (SideThread):
// each call is a message to Explorer's taskbar that returns when Explorer
// has answered, and at a start or a display change that takes seconds,
// which the Qt thread used to stand still for. setSides and setTops wait a
// moment for Explorer, long enough when it is not busy; when it is, they
// return without it and `displaysChanged` follows once the bars are placed.
//
// Also owns the hidden host window that hears what top-level windows hear:
// TaskbarCreated (Explorer restarted and dropped every AppBar: register
// again), display and work-area changes, power and theme changes, and
// commands from a second `tuck-win.exe <command>` (WM_COPYDATA).
class AppBars
{
public:
    struct Events {
        std::function<void()> displaysChanged;
        std::function<void(const QString &)> command;
        std::function<void()> power;          // AC, charging or battery level changed
        std::function<void()> theme;          // colours, transparency or animation effects changed
    };

    enum Side { Left = 0, Right = 1, Top = 2 };

    explicit AppBars(Events ev);
    ~AppBars();

    // Sizes in physical pixels, by monitor id: widths (left, right) for the
    // gutters, heights for the rail's strip. A listed monitor gets bars of
    // those sizes (0 removes one), every other monitor none. False: Explorer
    // has not answered yet, and `displaysChanged` says when it has.
    bool setSides(const QMap<QString, std::pair<int, int>> &widths);
    bool setTops(const QMap<QString, int> &heights, bool bottom = false);
    // Where the shell put a monitor's bar (all 0 when it has none).
    RECT rect(const QString &monitor, int side) const;
    // Every monitor's gutters that has one: id -> (left, right).
    QMap<QString, std::pair<RECT, RECT>> sideRects() const;

    static constexpr const wchar_t *kHostClass = L"TuckWinHost";

private:
    struct Bar {
        QString mon;
        int side = Left;
        HWND h = nullptr;
        int want = 0;
        bool registered = false;
        RECT rc{};
    };

    static LRESULT CALLBACK hostProc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    static LRESULT CALLBACK barProc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    // On the bars' thread, all of these.
    Bar *find(const QString &monitor, int side) const;
    Bar &bar(const QString &monitor, int side);
    void resize(Bar &b, int size);
    void place(Bar &b, bool force);
    void unregister(Bar &b);
    void sidesNow(const QMap<QString, std::pair<int, int>> &widths);
    void topsNow(const QMap<QString, int> &heights, bool bottom);
    void placeAll(bool again);
    // `work` on the bars' thread, waited for up to `waitMs`; false when it
    // was not done in time. Done later and with a bar somewhere else than
    // before, the Qt thread is told (`displaysChanged`).
    bool onBars(std::function<void()> work, int waitMs);

    Events m_ev;
    HWND m_host = nullptr;
    // Made as monitors first want them and kept (hidden, unregistered) when
    // they no longer do: a bar is cheap and the next setting may want it
    // back. In the order they were made.
    // The bars' thread owns them; the Qt thread reads where they are
    // (rect, sideRects), so the list and each bar's `registered` and `rc`
    // change under m_mx.
    std::vector<std::unique_ptr<Bar>> m_bars;
    mutable std::mutex m_mx;
    bool m_moved = false;                 // a bar's place changed during the work at hand
    bool m_railBottom = false;            // the rail's bars sit on the bottom edge
    UINT m_taskbarCreated = 0;
    HWND m_explorer = nullptr;            // Explorer's taskbar when the bars were registered
    HPOWERNOTIFY m_batteryNotify = nullptr;
    // Last, so it ends first: what it still has to do uses the rest.
    SideThread m_side;
};
