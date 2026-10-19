#pragma once

#include <QString>
#include <functional>
#include <windows.h>

// The reserved strips on the primary monitor: one AppBar per stashing side
// (the gutters) and one along the top or the bottom (the rail's; `Top` names
// it either way), so maximized windows
// keep to the stage. Each bar is an invisible, click-through window; only
// its reservation matters.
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

    // Sizes in physical pixels (width for the sides, height for the top);
    // 0 removes that bar.
    void set(int left, int right);
    void setTop(int height, bool bottom = false);
    RECT rect(int side) const { return m_bar[side].rc; }

    static constexpr const wchar_t *kHostClass = L"TuckWinHost";

private:
    struct Bar { HWND h = nullptr; int want = 0; bool registered = false; RECT rc{}; };

    static LRESULT CALLBACK hostProc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    static LRESULT CALLBACK barProc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    void resize(int side, int size);
    void place(int side, bool force);
    void unregister(int side);

    Events m_ev;
    HWND m_host = nullptr;
    Bar m_bar[3];
    bool m_railBottom = false;            // the rail's bar sits on the bottom edge
    UINT m_taskbarCreated = 0;
    HWND m_explorer = nullptr;            // Explorer's taskbar when the bars were registered
    HPOWERNOTIFY m_batteryNotify = nullptr;
};
