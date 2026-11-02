#pragma once

#include <QMap>
#include <QString>
#include <functional>
#include <memory>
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
    // those sizes (0 removes one), every other monitor none.
    void setSides(const QMap<QString, std::pair<int, int>> &widths);
    void setTops(const QMap<QString, int> &heights, bool bottom = false);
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
    Bar *find(const QString &monitor, int side) const;
    Bar &bar(const QString &monitor, int side);
    void resize(Bar &b, int size);
    void place(Bar &b, bool force);
    void unregister(Bar &b);

    Events m_ev;
    HWND m_host = nullptr;
    // Made as monitors first want them and kept (hidden, unregistered) when
    // they no longer do: a bar is cheap and the next setting may want it
    // back. In the order they were made.
    std::vector<std::unique_ptr<Bar>> m_bars;
    bool m_railBottom = false;            // the rail's bars sit on the bottom edge
    UINT m_taskbarCreated = 0;
    HWND m_explorer = nullptr;            // Explorer's taskbar when the bars were registered
    HPOWERNOTIFY m_batteryNotify = nullptr;
};
