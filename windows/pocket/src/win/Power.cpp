#include "Power.h"

#include <thread>
#include <windows.h>
#include <objbase.h>
#include <powrprof.h>
#include <shellapi.h>

namespace {

// ExitWindowsEx only restarts or shuts down for a process that holds the
// shutdown privilege, which every interactive user has but no process has
// switched on by default.
bool enableShutdownPrivilege()
{
    HANDLE tok = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY, &tok)) return false;
    TOKEN_PRIVILEGES tp{};
    tp.PrivilegeCount = 1;
    tp.Privileges[0].Attributes = SE_PRIVILEGE_ENABLED;
    bool ok = LookupPrivilegeValueW(nullptr, SE_SHUTDOWN_NAME, &tp.Privileges[0].Luid)
           && AdjustTokenPrivileges(tok, FALSE, &tp, 0, nullptr, nullptr)
           && GetLastError() == ERROR_SUCCESS;   // ERROR_NOT_ALL_ASSIGNED: not granted
    CloseHandle(tok);
    return ok;
}

bool exitWindows(UINT flags)
{
    // Logged as planned, so the event log doesn't call it unexpected.
    constexpr DWORD reason = SHTDN_REASON_MAJOR_OTHER | SHTDN_REASON_MINOR_OTHER | SHTDN_REASON_FLAG_PLANNED;
    if (!(flags & EWX_LOGOFF) && !enableShutdownPrivilege()) return false;
    return ExitWindowsEx(flags, reason);
}

bool emptyRecycleBin()
{
    // Nothing to do is not a failure, and SHEmptyRecycleBinW calls it one.
    SHQUERYRBINFO info{};
    info.cbSize = sizeof(info);
    if (SUCCEEDED(SHQueryRecycleBinW(nullptr, &info)) && info.i64NumItems == 0) return true;
    std::thread([] {
        const HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        SHEmptyRecycleBinW(nullptr, nullptr, SHERB_NOCONFIRMATION | SHERB_NOPROGRESSUI | SHERB_NOSOUND);
        if (SUCCEEDED(co)) CoUninitialize();
    }).detach();
    return true;
}

} // namespace

bool runSystemCommand(const QString &name)
{
    if (name == QLatin1String("lock")) return LockWorkStation();
    // Not hibernate, no wake events forced off: what Start's Sleep does.
    if (name == QLatin1String("sleep")) return SetSuspendState(FALSE, FALSE, FALSE);
    if (name == QLatin1String("restart")) return exitWindows(EWX_REBOOT);
    if (name == QLatin1String("shutdown")) return exitWindows(EWX_SHUTDOWN | EWX_POWEROFF);
    if (name == QLatin1String("signout")) return exitWindows(EWX_LOGOFF);
    if (name == QLatin1String("emptybin")) return emptyRecycleBin();
    return false;
}
