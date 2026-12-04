#include "StallWatch.h"

#include <QFileInfo>
#include <vector>

namespace {

constexpr ULONGLONG LATE_MS = 300;      // a beat this late is a stall
constexpr ULONGLONG AGAIN_MS = 1000;    // another look while it lasts
constexpr size_t COPY = 96 * 1024;      // of the stack, from its top
// Deep enough to reach tuck-win.exe's own frames under the system's: a
// stall is told by who made the call, not by where Windows waits.
constexpr int FRAMES = 40;

// "module+0xoffset", or the bare address outside every module (JIT code).
QString where(DWORD64 a)
{
    HMODULE m = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(a), &m) || !m)
        return QStringLiteral("0x%1").arg(a, 0, 16);
    wchar_t path[MAX_PATH] = {};
    GetModuleFileNameW(m, path, MAX_PATH);
    return QStringLiteral("%1+0x%2").arg(QFileInfo(QString::fromWCharArray(path)).fileName())
        .arg(a - reinterpret_cast<DWORD64>(m), 0, 16);
}

// Does the code just before `a` end in a call? Then `a` is a return
// address, not just a number that happens to point into a module.
bool afterCall(DWORD64 a)
{
    HMODULE m = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(a), &m) || !m || a < reinterpret_cast<DWORD64>(m) + 8)
        return false;
    MEMORY_BASIC_INFORMATION mbi{};
    if (!VirtualQuery(reinterpret_cast<void *>(a - 7), &mbi, sizeof mbi)
        || !(mbi.Protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ | PAGE_EXECUTE_READWRITE | PAGE_EXECUTE_WRITECOPY)))
        return false;
    const auto *b = reinterpret_cast<const unsigned char *>(a);
    if (b[-5] == 0xE8) return true;                                   // call rel32
    if (b[-6] == 0xFF && b[-5] == 0x15) return true;                  // call [rip+disp32]
    if (b[-2] == 0xFF && (b[-1] & 0x38) == 0x10) return true;         // call reg / [reg]
    if (b[-3] == 0xFF && (b[-2] & 0x38) == 0x10) return true;         // call [reg+disp8]
    if (b[-7] == 0xFF && (b[-6] & 0x38) == 0x10) return true;         // call [reg+disp32]
    return false;
}

} // namespace

StallWatch::StallWatch()
{
    m_main = OpenThread(THREAD_SUSPEND_RESUME | THREAD_GET_CONTEXT | THREAD_QUERY_INFORMATION, FALSE, GetCurrentThreadId());
    GetCurrentThreadStackLimits(&m_stackLow, &m_stackHigh);
    m_beat = GetTickCount64();
    if (m_main) m_thread = std::thread([this] { run(); });
}

StallWatch::~StallWatch()
{
    m_stop = true;
    if (m_thread.joinable()) m_thread.join();
    if (m_main) CloseHandle(m_main);
}

void StallWatch::beat() { m_beat = GetTickCount64(); }

QStringList StallWatch::take()
{
    std::lock_guard<std::mutex> lock(m_mx);
    QStringList out;
    out.swap(m_looks);
    return out;
}

void StallWatch::run()
{
    while (!m_stop) {
        Sleep(50);
        const ULONGLONG now = GetTickCount64(), beat = m_beat;
        if (now - beat < LATE_MS) { m_lastLook = 0; continue; }
        if (m_lastLook && now - m_lastLook < AGAIN_MS) continue;
        m_lastLook = now;
        look();
    }
}

void StallWatch::look()
{
    static std::vector<unsigned char> copy(COPY);
    CONTEXT ctx{};
    ctx.ContextFlags = CONTEXT_CONTROL;
    size_t n = 0;
    ULONG_PTR rsp = 0;
    // Paused: only the context and a memcpy, so nothing here can wait on a
    // lock the main thread holds.
    if (SuspendThread(m_main) == DWORD(-1)) return;
    const bool ok = GetThreadContext(m_main, &ctx);
    if (ok) {
        rsp = ULONG_PTR(ctx.Rsp);
        if (rsp >= m_stackLow && rsp < m_stackHigh) {
            n = std::min<size_t>(COPY, m_stackHigh - rsp);
            memcpy(copy.data(), reinterpret_cast<const void *>(rsp), n);
        }
    }
    ResumeThread(m_main);
    if (!ok) return;

    QStringList frames{ QStringLiteral("at ") + where(ctx.Rip) };
    for (size_t i = 0; i + 8 <= n && frames.size() < FRAMES; i += 8) {
        DWORD64 v;
        memcpy(&v, copy.data() + i, 8);
        if (v > 0x10000 && afterCall(v)) frames << where(v);
    }
    std::lock_guard<std::mutex> lock(m_mx);
    if (m_looks.size() < 20) m_looks << frames.join(QStringLiteral(" < "));
}
