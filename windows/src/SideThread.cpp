#include "SideThread.h"

#include <objbase.h>

namespace {

// Waits for `h` up to `ms` (negative: without end), answering messages sent
// to this thread's windows meanwhile. Posted messages stay in the queue.
bool waitAnswering(HANDLE h, int ms)
{
    const ULONGLONG until = GetTickCount64() + ULONGLONG(ms > 0 ? ms : 0);
    for (;;) {
        DWORD left = INFINITE;
        if (ms >= 0) {
            const ULONGLONG now = GetTickCount64();
            left = now < until ? DWORD(until - now) : 0;
        }
        const DWORD r = MsgWaitForMultipleObjectsEx(1, &h, left, QS_SENDMESSAGE, MWMO_INPUTAVAILABLE);
        if (r == WAIT_OBJECT_0) return true;
        if (r != WAIT_OBJECT_0 + 1) return false;       // time is up
        MSG msg;
        PeekMessageW(&msg, nullptr, 0, 0, PM_NOREMOVE | PM_QS_SENDMESSAGE);
    }
}

} // namespace

SideThread::SideThread()
{
    m_wake = CreateEventW(nullptr, FALSE, FALSE, nullptr);
    m_thread = std::thread([this] { loop(); });
}

SideThread::~SideThread()
{
    m_stop = true;
    SetEvent(m_wake);
    // Its last work may still move a window of the thread that waits here.
    waitAnswering(m_thread.native_handle(), -1);
    m_thread.join();
    CloseHandle(m_wake);
}

bool SideThread::run(std::function<void()> work, int waitMs, std::function<void()> late)
{
    auto t = std::make_shared<Task>();
    t->work = std::move(work);
    t->late = std::move(late);
    if (waitMs == 0) t->state = Left;
    else t->done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    {
        std::lock_guard<std::mutex> g(m_mx);
        m_tasks.push_back(t);
    }
    SetEvent(m_wake);
    if (waitMs == 0) return false;
    if (waitAnswering(t->done, waitMs)) return true;
    // Done just as the time ran out counts as done: `late` is not called then.
    int waited = Waited;
    return !t->state.compare_exchange_strong(waited, Left);
}

void SideThread::loop()
{
    const HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    for (;;) {
        for (;;) {
            std::shared_ptr<Task> t;
            {
                std::lock_guard<std::mutex> g(m_mx);
                if (m_tasks.empty()) break;
                t = std::move(m_tasks.front());
                m_tasks.pop_front();
            }
            t->work();
            const bool left = t->state.exchange(Done) == Left;
            if (t->done) SetEvent(t->done);
            if (left && t->late) t->late();
        }
        if (m_stop) break;
        MsgWaitForMultipleObjectsEx(1, &m_wake, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
    }
    if (SUCCEEDED(com)) CoUninitialize();
}
