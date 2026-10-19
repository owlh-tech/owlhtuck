#include "Autostart.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <windows.h>

namespace Autostart {

namespace {

constexpr const wchar_t *kKey = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t *kValue = L"OwlhTuck";

QString exePath() { return QDir::toNativeSeparators(QCoreApplication::applicationFilePath()); }

} // namespace

bool enabled()
{
    DWORD size = 0;
    if (RegGetValueW(HKEY_CURRENT_USER, kKey, kValue, RRF_RT_REG_SZ, nullptr, nullptr, &size) != ERROR_SUCCESS
        || size < sizeof(wchar_t))
        return false;
    std::wstring buf(size / sizeof(wchar_t), L'\0');
    if (RegGetValueW(HKEY_CURRENT_USER, kKey, kValue, RRF_RT_REG_SZ, nullptr, buf.data(), &size) != ERROR_SUCCESS)
        return false;
    QString cmd = QString::fromWCharArray(buf.c_str()).trimmed();
    cmd.remove(u'"');
    return QFileInfo(cmd).absoluteFilePath().compare(QFileInfo(exePath()).absoluteFilePath(), Qt::CaseInsensitive) == 0;
}

void setEnabled(bool on)
{
    HKEY k;
    if (RegOpenKeyExW(HKEY_CURRENT_USER, kKey, 0, KEY_SET_VALUE, &k) != ERROR_SUCCESS) return;
    if (on) {
        std::wstring cmd = (u'"' + exePath() + u'"').toStdWString();
        RegSetValueExW(k, kValue, 0, REG_SZ, reinterpret_cast<const BYTE *>(cmd.c_str()),
                       DWORD((cmd.size() + 1) * sizeof(wchar_t)));
    } else {
        RegDeleteValueW(k, kValue);
    }
    RegCloseKey(k);
}

} // namespace Autostart
