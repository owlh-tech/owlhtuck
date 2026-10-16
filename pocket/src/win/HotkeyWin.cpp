#include "HotkeyWin.h"

#include <QHash>

namespace {

constexpr const wchar_t *kClass = L"PocketHotkey";
constexpr int kId = 1;

UINT virtualKey(const QString &key)
{
    static const QHash<QString, UINT> named = {
        { QStringLiteral("space"), VK_SPACE },      { QStringLiteral("enter"), VK_RETURN },
        { QStringLiteral("tab"), VK_TAB },          { QStringLiteral("esc"), VK_ESCAPE },
        { QStringLiteral("backspace"), VK_BACK },   { QStringLiteral("insert"), VK_INSERT },
        { QStringLiteral("delete"), VK_DELETE },    { QStringLiteral("home"), VK_HOME },
        { QStringLiteral("end"), VK_END },          { QStringLiteral("pageup"), VK_PRIOR },
        { QStringLiteral("pagedown"), VK_NEXT },    { QStringLiteral("up"), VK_UP },
        { QStringLiteral("down"), VK_DOWN },        { QStringLiteral("left"), VK_LEFT },
        { QStringLiteral("right"), VK_RIGHT },      { QStringLiteral("pause"), VK_PAUSE },
    };
    if (auto it = named.constFind(key); it != named.cend()) return *it;
    if (key.size() == 1) return key[0].toUpper().unicode();   // 'A'..'Z', '0'..'9' are their own VKs
    if (key.startsWith(u'f')) return VK_F1 + key.mid(1).toInt() - 1;
    return 0;
}

} // namespace

HotkeyWin::HotkeyWin(QObject *parent) : QObject(parent)
{
    static bool registered = false;
    HINSTANCE inst = GetModuleHandleW(nullptr);
    if (!registered) {
        WNDCLASSW c{};
        c.lpfnWndProc = proc;
        c.hInstance = inst;
        c.lpszClassName = kClass;
        RegisterClassW(&c);
        registered = true;
    }
    m_h = CreateWindowExW(0, kClass, L"pocket hotkey", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, inst, nullptr);
    SetWindowLongPtrW(m_h, GWLP_USERDATA, LONG_PTR(this));
}

HotkeyWin::~HotkeyWin()
{
    clear();
    DestroyWindow(m_h);
}

bool HotkeyWin::set(const HotkeySpec &spec)
{
    clear();
    UINT mods = MOD_NOREPEAT;
    if (spec.ctrl) mods |= MOD_CONTROL;
    if (spec.shift) mods |= MOD_SHIFT;
    if (spec.alt) mods |= MOD_ALT;
    if (spec.win) mods |= MOD_WIN;
    UINT vk = virtualKey(spec.key);
    if (!vk) return false;
    m_registered = RegisterHotKey(m_h, kId, mods, vk);
    return m_registered;
}

void HotkeyWin::clear()
{
    if (m_registered) UnregisterHotKey(m_h, kId);
    m_registered = false;
}

LRESULT CALLBACK HotkeyWin::proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_HOTKEY && wp == kId) {
        if (auto *self = reinterpret_cast<HotkeyWin *>(GetWindowLongPtrW(h, GWLP_USERDATA))) emit self->pressed();
        return 0;
    }
    return DefWindowProcW(h, msg, wp, lp);
}
