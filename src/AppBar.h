#pragma once

#include <QString>
#include <functional>
#include <windows.h>

// The gutters: one AppBar per stashing side on the primary monitor, so
// maximized and snapped windows keep to the stage. Each bar is an invisible,
// click-through window; only its reservation matters.
//
// Also owns the hidden host window that hears what top-level windows hear:
// TaskbarCreated (Explorer restarted and dropped every AppBar: register
// again), display and work-area changes, and commands from a second
// `tuck-win.exe <command>` (WM_COPYDATA).
class AppBars
{
public:
    struct Events {
        std::function<void()> displaysChanged;
        std::function<void(const QString &)> command;
    };

    explicit AppBars(Events ev);
    ~AppBars();

    // Widths in physical pixels; 0 removes that side's bar.
    void set(int left, int right);
    RECT rect(int side) const { return m_bar[side].rc; }

    static constexpr const wchar_t *kHostClass = L"TuckWinHost";

private:
    struct Bar { HWND h = nullptr; int want = 0; bool registered = false; RECT rc{}; };

    static LRESULT CALLBACK hostProc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    static LRESULT CALLBACK barProc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    void place(int side, bool force);
    void unregister(int side);

    Events m_ev;
    HWND m_host = nullptr;
    Bar m_bar[2];
    UINT m_taskbarCreated = 0;
};
