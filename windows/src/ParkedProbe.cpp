#include "ParkedProbe.h"

#include <chrono>
#include <dwmapi.h>
#include <shobjidl.h>
#include <utility>
#include <vector>

void ParkedProbe::start(DWORD tid, UINT msg)
{
    if (m_thread.joinable()) return;
    m_tid = tid;
    m_msg = msg;
    m_quit = false;
    m_thread = std::thread([this] { run(); });
}

void ParkedProbe::stop()
{
    if (!m_thread.joinable()) return;
    {
        std::lock_guard<std::mutex> g(m_mx);
        m_quit = true;
    }
    m_cv.notify_one();
    m_thread.join();
}

void ParkedProbe::ask(HWND h, unsigned gen)
{
    {
        std::lock_guard<std::mutex> g(m_mx);
        m_q.ask(Parked::Queue::Key(h), gen, (long long)GetTickCount64());
    }
    m_cv.notify_one();
}

namespace {

// One look at a frame. The manager is made on first use and made again after
// an answer that says nothing (Explorer restarted: the old one is dead).
Parked::Verdict look(HWND h, IVirtualDesktopManager *&vdm)
{
    DWORD cloaked = 0;
    if (!IsWindow(h) || FAILED(DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof cloaked)) || !cloaked)
        return Parked::Verdict::Gone;
    if (!vdm && FAILED(CoCreateInstance(CLSID_VirtualDesktopManager, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&vdm)))) {
        vdm = nullptr;
        return Parked::Verdict::Unknown;
    }
    GUID id{};
    const HRESULT hr = vdm->GetWindowDesktopId(h, &id);
    const Parked::Verdict v = Parked::verdict(true, hr, IsEqualGUID(id, GUID_NULL) != 0);
    if (v == Parked::Verdict::Unknown) { vdm->Release(); vdm = nullptr; }
    return v;
}

} // namespace

void ParkedProbe::run()
{
    const bool com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED));
    IVirtualDesktopManager *vdm = nullptr;
    std::unique_lock<std::mutex> lk(m_mx);
    while (!m_quit) {
        const long long next = m_q.next();
        if (next < 0) { m_cv.wait(lk); continue; }
        const long long now = (long long)GetTickCount64();
        if (next > now) { m_cv.wait_for(lk, std::chrono::milliseconds(next - now)); continue; }
        const std::vector<Parked::Queue::Ask> due = m_q.due(now);
        // The looks themselves without the lock: the hook thread must never
        // wait behind a call into Explorer.
        lk.unlock();
        std::vector<Parked::Verdict> said;
        said.reserve(due.size());
        for (const auto &a : due) said.push_back(com ? look(HWND(a.h), vdm) : Parked::Verdict::Unknown);
        const long long then = (long long)GetTickCount64();
        lk.lock();
        for (size_t i = 0; i < due.size(); ++i)
            if (m_q.settle(due[i].h, due[i].gen, said[i], then))
                PostThreadMessageW(m_tid, m_msg, WPARAM(due[i].h), LPARAM(due[i].gen));
    }
    lk.unlock();
    if (vdm) vdm->Release();
    if (com) CoUninitialize();
}
