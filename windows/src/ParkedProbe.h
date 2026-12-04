#pragma once

#include "ParkedFrames.h"

#include <condition_variable>
#include <mutex>
#include <thread>

#include <windows.h>

// The thread that asks the virtual desktop manager whether a cloaked frame
// is parked (ParkedFrames.h). The asking is a COM call into Explorer, so it
// has a thread to itself, in the multithreaded apartment: a call from there
// blocks this thread and nothing else, pumps no messages, and no hook runs
// on it. The hook thread only hands it window handles (ask: a lock and a
// wake-up, nothing that waits on another process) and gets the answer as a
// thread message, `msg` with the window in wParam and the number it was
// asked under in lParam, which it reads from its own queue like any other.
class ParkedProbe
{
public:
    ~ParkedProbe() { stop(); }
    void start(DWORD tid, UINT msg);
    void stop();
    void ask(HWND h, unsigned gen);

private:
    void run();

    std::mutex m_mx;
    std::condition_variable m_cv;
    Parked::Queue m_q;                // guarded by m_mx
    bool m_quit = false;              // guarded by m_mx
    std::thread m_thread;
    DWORD m_tid = 0;
    UINT m_msg = 0;
};
