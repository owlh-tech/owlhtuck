#include "Desktop.h"

#include <shellscalingapi.h>

namespace Desktop {

namespace {

HMONITOR primary()
{
    return MonitorFromPoint(POINT{ 0, 0 }, MONITOR_DEFAULTTOPRIMARY);
}

void sendUnassignedKey()
{
    INPUT in[2]{};
    in[0].type = in[1].type = INPUT_KEYBOARD;
    in[0].ki.wVk = in[1].ki.wVk = 0xE8;
    in[1].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(2, in, sizeof(INPUT));
}

} // namespace

QRect primaryWorkArea() { return workArea(nullptr); }

qreal primaryScale() { return scale(nullptr); }

// A monitor handle outlives its monitor (unplugged since): then the primary.
QRect workArea(HMONITOR m)
{
    MONITORINFO mi{ sizeof(mi) };
    if (!m || !GetMonitorInfoW(m, &mi)) {
        mi = { sizeof(mi) };
        if (!GetMonitorInfoW(primary(), &mi)) return QRect(0, 0, 1920, 1080);
    }
    const RECT &r = mi.rcWork;
    return QRect(r.left, r.top, r.right - r.left, r.bottom - r.top);
}

qreal scale(HMONITOR m)
{
    MONITORINFO mi{ sizeof(mi) };
    if (!m || !GetMonitorInfoW(m, &mi)) m = primary();
    UINT dx = 96, dy = 96;
    if (FAILED(GetDpiForMonitor(m, MDT_EFFECTIVE_DPI, &dx, &dy))) return 1.0;
    return dx / 96.0;
}

bool lightOn()
{
    DWORD v = 0, size = sizeof(v);   // missing: dark, as Windows itself has it
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"SystemUsesLightTheme", RRF_RT_REG_DWORD, nullptr, &v, &size);
    return v != 0;
}

QColor accentColor(bool light)
{
    // Eight shades, light to dark, as ABGR DWORDs: Light3, Light2, Light1,
    // the accent, Dark1, Dark2, Dark3, and one unused. Dark-theme Fluent
    // draws its accent text and pills in Light2, light-theme Fluent in Dark1.
    BYTE pal[32];
    DWORD size = sizeof(pal);
    const int at = light ? 16 : 4;
    if (RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Accent",
                     L"AccentPalette", RRF_RT_REG_BINARY, nullptr, pal, &size) != ERROR_SUCCESS || size < DWORD(at + 4))
        return light ? QColor(0x00, 0x5f, 0xb8) : QColor(0x60, 0xcd, 0xff);
    return QColor(pal[at], pal[at + 1], pal[at + 2]);
}

bool transparencyOn()
{
    DWORD v = 1, size = sizeof(v);
    RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"EnableTransparency", RRF_RT_REG_DWORD, nullptr, &v, &size);
    return v != 0;
}

bool animationsOn()
{
    BOOL on = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &on, 0);
    return on;
}

bool takeFocus(HWND h)
{
    if (!h || !IsWindow(h)) return false;
    if (IsIconic(h)) ShowWindow(h, SW_RESTORE);
    if (SetForegroundWindow(h) && GetForegroundWindow() == h) return true;
    sendUnassignedKey();
    return SetForegroundWindow(h);
}

} // namespace Desktop
