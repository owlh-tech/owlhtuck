#include "Instance.h"

#include <QSet>

namespace Instance {

bool standaloneRunning()
{
    return FindWindowW(kAppClass, nullptr) != nullptr;
}

bool hostedRunning()
{
    return FindWindowW(kHostedClass, nullptr) != nullptr;
}

bool send(const QString &command, const wchar_t *cls)
{
    HWND app = FindWindowW(cls, nullptr);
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

// Not message-only: FindWindow skips those.
CommandWindow::CommandWindow(const wchar_t *cls, QObject *parent) : QObject(parent)
{
    static QSet<QString> registered;
    HINSTANCE inst = GetModuleHandleW(nullptr);
    QString name = QString::fromWCharArray(cls);
    if (!registered.contains(name)) {
        WNDCLASSW c{};
        c.lpfnWndProc = proc;
        c.hInstance = inst;
        c.lpszClassName = cls;
        RegisterClassW(&c);
        registered.insert(name);
    }
    m_h = CreateWindowExW(WS_EX_TOOLWINDOW, cls, L"Pocket", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
    SetWindowLongPtrW(m_h, GWLP_USERDATA, LONG_PTR(this));
}

CommandWindow::~CommandWindow()
{
    DestroyWindow(m_h);
}

LRESULT CALLBACK CommandWindow::proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_COPYDATA) {
        auto *self = reinterpret_cast<CommandWindow *>(GetWindowLongPtrW(h, GWLP_USERDATA));
        auto *cd = reinterpret_cast<const COPYDATASTRUCT *>(lp);
        if (!self || cd->dwData != kCommandData) return FALSE;
        QString command = QString::fromWCharArray(static_cast<const wchar_t *>(cd->lpData), int(cd->cbData / sizeof(wchar_t)));
        // Run after the sender is answered: it waits on this message.
        QMetaObject::invokeMethod(self, [self, command] { emit self->received(command); }, Qt::QueuedConnection);
        return TRUE;
    }
    return DefWindowProcW(h, msg, wp, lp);
}

} // namespace Instance
