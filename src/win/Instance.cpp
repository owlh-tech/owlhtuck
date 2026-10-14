#include "Instance.h"

#include <windows.h>

namespace Instance {

bool standaloneRunning()
{
    return FindWindowW(kAppClass, nullptr) != nullptr;
}

bool send(const QString &command)
{
    HWND app = FindWindowW(kAppClass, nullptr);
    if (!app) return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(app, &pid);
    AllowSetForegroundWindow(pid);
    std::wstring s = command.toStdWString();
    COPYDATASTRUCT cd{ kCommandData, DWORD(s.size() * sizeof(wchar_t)), s.data() };
    DWORD_PTR r = 0;
    SendMessageTimeoutW(app, WM_COPYDATA, 0, LPARAM(&cd), SMTO_ABORTIFHUNG, 2000, &r);
    return true;
}

} // namespace Instance
