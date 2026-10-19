#pragma once

#include <QString>
#include <atomic>
#include <functional>
#include <thread>
#include <windows.h>

// 3-finger swipes on a Precision Touchpad, reported once the fingers lift
// (SwipeRecognizer.h has the rules). Listen only: raw input with
// RIDEV_INPUTSINK on a message-only window of its own thread. Nothing is
// swallowed or sent, and Hooks' mouse hook thread never sees the reports.
//
// Raw input can't take a gesture from Windows, so Windows' own setting is
// the switch: a swipe is reported only while Settings > Touchpad >
// Three-finger gestures > Swipes is "Nothing" (threeFingerFree).
class Touchpad
{
public:
    struct Events {
        std::function<void(bool left, double dx, double dy)> swipe;   // mm, y down
        std::function<void()> seen;                                   // the first report from a touchpad
        std::function<void(const QString &)> log;
    };

    ~Touchpad();
    void start(Events ev);
    void stop();

    // Windows' 3-finger swipes are set to "Nothing". The value is absent
    // until the setting is first changed, and absent is Windows' default
    // (switching apps).
    static bool threeFingerFree();
    // Windows keeps Precision Touchpad settings: there is one, or was.
    static bool present();

private:
    void run();
    Events m_ev;
    std::thread m_thread;
    std::atomic<DWORD> m_tid{ 0 };
};
