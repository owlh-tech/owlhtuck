#pragma once

#include <condition_variable>
#include <functional>
#include <mutex>
#include <thread>

// The built-in panel's brightness, through WMI (WmiMonitorBrightness), the
// same path Windows' own slider takes. WMI calls take tens of milliseconds,
// so they run on a worker thread of their own: a drag of the slider only
// leaves the latest value pending, and the worker applies that one.
// `onRead` gets 0..100, or -1 with no built-in panel; it is called on the
// worker thread.
class Brightness
{
public:
    explicit Brightness(std::function<void(int)> onRead);
    ~Brightness();

    void refresh();
    void set(int percent);

private:
    void run();

    std::function<void(int)> m_onRead;
    std::mutex m_lock;
    std::condition_variable m_wake;
    int m_pending = -1;
    bool m_refresh = true, m_stop = false;
    std::thread m_thread;
};
