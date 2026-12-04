#pragma once

#include <atomic>
#include <deque>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <windows.h>

// A thread of its own for calls that can hold their caller up for seconds:
// Explorer answering an AppBar call while it is busy (a start, a display
// change), the shell's Apps folder the first time it is asked, an icon
// from a program that is slow to hand it over. Such calls run here, one
// after the other in the order they were asked for, and the Qt thread
// waits for each only so long.
//
// run() hands `work` over and waits up to `waitMs` for it. True: it is
// done, and the caller goes on as if it had made the call itself, which
// is the usual case. False: the caller goes on without it, and `late` (if
// there is one) is called on this thread once the work is done after all,
// to send the news to the caller's thread. A wait of 0 never waits, a
// negative one waits to the end.
//
// While it waits the caller answers messages sent to its windows, as it
// does inside a call to another program's window: Explorer asks things of
// our windows before it answers an AppBar call, and a window made here
// may be moved from here.
//
// The thread has a message loop, so windows made by `work` live on it and
// get their messages, and a COM apartment of its own. What is still
// waiting when it is destroyed is run first.
class SideThread
{
public:
    SideThread();
    ~SideThread();
    SideThread(const SideThread &) = delete;
    SideThread &operator=(const SideThread &) = delete;

    bool run(std::function<void()> work, int waitMs, std::function<void()> late = {});

private:
    enum State { Waited, Done, Left };
    struct Task {
        std::function<void()> work, late;
        std::atomic<int> state{ Waited };
        HANDLE done = nullptr;
        ~Task() { if (done) CloseHandle(done); }
    };

    void loop();

    std::mutex m_mx;
    std::deque<std::shared_ptr<Task>> m_tasks;
    HANDLE m_wake = nullptr;
    std::atomic<bool> m_stop{ false };
    std::thread m_thread;
};
