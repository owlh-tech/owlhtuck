#include "Autostart.h"

#include <QDir>
#include <windows.h>

namespace Autostart {

namespace {

constexpr const wchar_t *kKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t *kValue = L"Pocket";

} // namespace

bool isOn()
{
    return RegGetValueW(HKEY_CURRENT_USER, kKey, kValue, RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS;
}

void set(bool on, const QString &exePath)
{
    HKEY k;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kKey, 0, KEY_SET_VALUE, &k) != ERROR_SUCCESS) return;
    if (on) {
        std::wstring cmd = (u'"' + QDir::toNativeSeparators(exePath) + u'"').toStdWString();
        RegSetValueExW(k, kValue, 0, REG_SZ, reinterpret_cast<const BYTE *>(cmd.c_str()),
                       DWORD((cmd.size() + 1) * sizeof(wchar_t)));
    } else {
        RegDeleteValueW(k, kValue);
    }
    RegCloseKey(k);
}

} // namespace Autostart
