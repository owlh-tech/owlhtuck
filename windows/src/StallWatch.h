#pragma once

#include <QStringList>
#include <atomic>
#include <mutex>
#include <thread>
#include <windows.h>

// TUCK_DEBUG only: what the main thread is doing while it is held up.
// The main thread beats (beat(), from a 100 ms timer); a thread of its own
// looks every 50 ms, and when the beat is late it pauses the main thread
// for a moment, copies its stack (no locks taken, nothing allocated while
// it is paused), lets it go and only then reads the copy: where it was,
// and the return addresses found on the stack, by module and offset. One
// look per stall, and another each second it lasts. take() hands the
// looks to the main thread to log once it runs again.
class StallWatch
{
public:
    StallWatch();
    ~StallWatch();
    void beat();
    QStringList take();

private:
    void run();
    void look();

    HANDLE m_main = nullptr;
    ULONG_PTR m_stackLow = 0, m_stackHigh = 0;
    std::atomic<ULONGLONG> m_beat{ 0 };
    std::atomic<bool> m_stop{ false };
    ULONGLONG m_lastLook = 0;
    std::mutex m_mx;
    QStringList m_looks;
    std::thread m_thread;
};
