#include "SystemInfo.h"

#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QMutex>
#include <QStandardPaths>
#include <atomic>
#include <mutex>

// winsock2 before windows.h, or the adapter structures don't declare.
#include <winsock2.h>
#include <ws2ipdef.h>
#include <windows.h>
#include <iphlpapi.h>
#include <lm.h>
#include <sddl.h>
#include <wlanapi.h>
#define SECURITY_WIN32
#include <security.h>

namespace {

const wchar_t kCurrentVersion[] = L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";

QString regString(HKEY root, const wchar_t *path, const wchar_t *name)
{
    wchar_t buf[1024];
    DWORD size = sizeof(buf);
    if (RegGetValueW(root, path, name, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, nullptr, buf, &size) != ERROR_SUCCESS)
        return {};
    return QString::fromWCharArray(buf).trimmed();
}

DWORD regDword(HKEY root, const wchar_t *path, const wchar_t *name)
{
    DWORD v = 0, size = sizeof(v);
    if (RegGetValueW(root, path, name, RRF_RT_REG_DWORD, nullptr, &v, &size) != ERROR_SUCCESS) return 0;
    return v;
}

QString userName()
{
    wchar_t buf[UNLEN + 1];
    DWORD n = DWORD(std::size(buf));
    return GetUserNameW(buf, &n) ? QString::fromWCharArray(buf) : qEnvironmentVariable("USERNAME");
}

// The directory's display name for a domain or Entra account, else the
// "Full name" a local or Microsoft account keeps in the local user database.
// GetUserNameExW fails (ERROR_NONE_MAPPED) for local accounts.
QString displayName(const QString &user)
{
    wchar_t buf[256];
    ULONG n = ULONG(std::size(buf));
    if (GetUserNameExW(NameDisplay, buf, &n) && n) {
        const QString s = QString::fromWCharArray(buf, int(n)).trimmed();
        if (!s.isEmpty()) return s;
    }
    USER_INFO_2 *info = nullptr;
    QString full;
    if (NetUserGetInfo(nullptr, reinterpret_cast<const wchar_t *>(user.utf16()), 2, reinterpret_cast<BYTE **>(&info)) == NERR_Success
        && info) {
        if (info->usri2_full_name) full = QString::fromWCharArray(info->usri2_full_name).trimmed();
        NetApiBufferFree(info);
    }
    return full.isEmpty() ? user : full;
}

QString machineName()
{
    wchar_t buf[256];
    DWORD n = DWORD(std::size(buf));
    if (GetComputerNameExW(ComputerNameDnsHostname, buf, &n) && n) return QString::fromWCharArray(buf, int(n));
    n = DWORD(std::size(buf));
    if (GetComputerNameExW(ComputerNamePhysicalNetBIOS, buf, &n)) return QString::fromWCharArray(buf, int(n));
    return qEnvironmentVariable("COMPUTERNAME");
}

QString currentSid()
{
    HANDLE tok = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok)) return {};
    QString sid;
    BYTE buf[256];
    DWORD len = 0;
    if (GetTokenInformation(tok, TokenUser, buf, sizeof(buf), &len)) {
        LPWSTR s = nullptr;
        if (ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER *>(buf)->User.Sid, &s)) {
            sid = QString::fromWCharArray(s);
            LocalFree(s);
        }
    }
    CloseHandle(tok);
    return sid;
}

bool isFile(const QString &path)
{
    return !path.isEmpty() && QFileInfo(path).isFile();
}

// shell32 #810, undocumented but stable since Windows 8 (Open-Shell uses it):
//   HRESULT SHGetUserPicturePathEx(LPCWSTR userOrPicName, DWORD flags,
//       LPCWSTR desiredSrcExt, LPWSTR picPath, UINT picPathLen,
//       LPWSTR srcPath, UINT srcPathLen);
// With no user it means the current one; SGUPP_CREATEPICTURESDIR lets it
// write the picture out (a .bmp under %TEMP%) when there is none yet.
QString shellPicture()
{
    using Fn = HRESULT(WINAPI *)(LPCWSTR, DWORD, LPCWSTR, LPWSTR, UINT, LPWSTR, UINT);
    constexpr DWORD kCreatePicturesDir = 0x80000000;
    HMODULE shell = GetModuleHandleW(L"shell32.dll");
    if (!shell) shell = LoadLibraryW(L"shell32.dll");
    auto fn = shell ? reinterpret_cast<Fn>(GetProcAddress(shell, MAKEINTRESOURCEA(810))) : nullptr;
    if (!fn) return {};
    wchar_t path[MAX_PATH * 2] = {};
    if (FAILED(fn(nullptr, kCreatePicturesDir, nullptr, path, UINT(std::size(path)), nullptr, 0))) return {};
    const QString p = QString::fromWCharArray(path);
    return isFile(p) ? QDir::toNativeSeparators(p) : QString();
}

// Where Settings keeps the picture it cut for each size, under
// C:\Users\Public\AccountPictures\<SID>. The biggest that a card can use
// without being huge.
QString registryPicture()
{
    const QString sid = currentSid();
    if (sid.isEmpty()) return {};
    const QString key = QStringLiteral("SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\AccountPicture\\Users\\") + sid;
    for (const wchar_t *name : { L"Image448", L"Image424", L"Image240", L"Image208", L"Image192", L"Image1080", L"Image96" }) {
        const QString p = regString(HKEY_LOCAL_MACHINE, reinterpret_cast<const wchar_t *>(key.utf16()), name);
        if (isFile(p)) return p;
    }
    return {};
}

// An .accountpicture-ms file is a property store with the picture in it as
// JPEG (or PNG) data, at 96 and 448 px. Each start of an image is tried and
// the biggest that decodes is written out to a file in Pocket's temp folder,
// since callers want a path.
QString extractAccountPicture(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly) || f.size() > 16 * 1024 * 1024) return {};
    const QByteArray data = f.readAll();
    QImage best;
    const QByteArray markers[] = { QByteArray("\xFF\xD8\xFF", 3), QByteArray("\x89PNG\r\n\x1A\n", 8) };
    for (const QByteArray &m : markers) {
        for (qsizetype at = data.indexOf(m); at >= 0; at = data.indexOf(m, at + 1)) {
            QImage img;
            if (img.loadFromData(QByteArrayView(data).mid(at)) && img.width() > best.width()) best = img;
        }
    }
    if (best.isNull()) return {};
    const QString dir = QStandardPaths::writableLocation(QStandardPaths::TempLocation);
    const QString out = QDir(dir).filePath(QStringLiteral("pocket-account-picture.png"));
    if (!best.save(out, "PNG")) return {};
    return QDir::toNativeSeparators(out);
}

// The newest picture the user has chosen: plain images, or the
// .accountpicture-ms files Windows 10 and 11 keep there.
QString roamingPicture()
{
    const QString dir = qEnvironmentVariable("APPDATA") + QStringLiteral("\\Microsoft\\Windows\\AccountPictures");
    const QFileInfoList files = QDir(dir).entryInfoList(
        { QStringLiteral("*.accountpicture-ms"), QStringLiteral("*.jpg"), QStringLiteral("*.jpeg"),
          QStringLiteral("*.png"), QStringLiteral("*.bmp") },
        QDir::Files | QDir::Hidden, QDir::Time);
    for (const QFileInfo &fi : files) {
        if (fi.suffix().compare(QLatin1String("accountpicture-ms"), Qt::CaseInsensitive) != 0)
            return QDir::toNativeSeparators(fi.absoluteFilePath());
        const QString out = extractAccountPicture(fi.absoluteFilePath());
        if (!out.isEmpty()) return out;
    }
    return {};
}

// The WLAN service's handle, opened on first use and kept for the life of
// the process: opening it is the slow part of asking. Null when there is no
// WLAN service (no Wi-Fi hardware, service stopped).
HANDLE wlanHandle()
{
    static const HANDLE h = [] {
        HANDLE w = nullptr;
        DWORD ver = 0;
        return WlanOpenHandle(2, nullptr, &ver, &w) == ERROR_SUCCESS ? w : nullptr;
    }();
    return h;
}

// Whether a Wi-Fi interface is connected, and to which network's name
// (empty for a nameless one).
bool wifiConnected(QString *ssid)
{
    HANDLE wlan = wlanHandle();
    if (!wlan) return false;
    bool connected = false;
    WLAN_INTERFACE_INFO_LIST *list = nullptr;
    if (WlanEnumInterfaces(wlan, nullptr, &list) != ERROR_SUCCESS) return false;
    for (DWORD i = 0; i < list->dwNumberOfItems && !connected; ++i) {
        const auto &info = list->InterfaceInfo[i];
        if (info.isState != wlan_interface_state_connected) continue;
        DWORD n = 0;
        WLAN_CONNECTION_ATTRIBUTES *a = nullptr;
        if (WlanQueryInterface(wlan, &info.InterfaceGuid, wlan_intf_opcode_current_connection, nullptr, &n,
                               reinterpret_cast<void **>(&a), nullptr) == ERROR_SUCCESS) {
            const DOT11_SSID &s = a->wlanAssociationAttributes.dot11Ssid;
            // An SSID is up to 32 bytes, not text; shown as UTF-8.
            *ssid = QString::fromUtf8(reinterpret_cast<const char *>(s.ucSSID),
                                      int(std::min<ULONG>(s.uSSIDLength, DOT11_SSID_MAX_LENGTH)));
            connected = true;
            WlanFreeMemory(a);
        }
    }
    WlanFreeMemory(list);
    return connected;
}

// A real network card, not a virtual switch, VPN tap or filter driver: those
// are "Ethernet" too and often up.
bool hardwareInterface(const NET_LUID &luid)
{
    MIB_IF_ROW2 row{};
    row.InterfaceLuid = luid;
    if (GetIfEntry2(&row) != NO_ERROR) return false;
    return row.InterfaceAndOperStatusFlags.HardwareInterface && !row.InterfaceAndOperStatusFlags.FilterInterface;
}

QString readNetwork()
{
    // Wired first: when a cable is in, Windows routes over it even with
    // Wi-Fi connected. An adapter counts when it is up and has a gateway.
    ULONG size = 16 * 1024;
    QByteArray buf;
    ULONG r = ERROR_BUFFER_OVERFLOW;
    for (int tries = 0; tries < 3 && r == ERROR_BUFFER_OVERFLOW; ++tries) {
        buf.resize(qsizetype(size));
        r = GetAdaptersAddresses(AF_UNSPEC,
                                 GAA_FLAG_INCLUDE_GATEWAYS | GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST
                                     | GAA_FLAG_SKIP_DNS_SERVER | GAA_FLAG_SKIP_FRIENDLY_NAME,
                                 nullptr, reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buf.data()), &size);
    }
    bool ethernet = false, wifi = false, cellular = false;
    if (r == NO_ERROR) {
        for (auto *a = reinterpret_cast<IP_ADAPTER_ADDRESSES *>(buf.data()); a; a = a->Next) {
            if (a->OperStatus != IfOperStatusUp || !a->FirstGatewayAddress) continue;
            if (a->IfType == IF_TYPE_ETHERNET_CSMACD && hardwareInterface(a->Luid)) ethernet = true;
            else if (a->IfType == IF_TYPE_IEEE80211) wifi = true;
            else if (a->IfType == IF_TYPE_WWANPP || a->IfType == IF_TYPE_WWANPP2) cellular = true;
        }
    }
    if (ethernet) return QStringLiteral("Ethernet");
    QString ssid;
    if (wifiConnected(&ssid)) return ssid.isEmpty() ? QStringLiteral("Wi-Fi") : QStringLiteral("Wi-Fi, ") + ssid;
    if (wifi) return QStringLiteral("Wi-Fi");
    if (cellular) return QCoreApplication::translate("Pocket", "Cellular");
    return QCoreApplication::translate("Pocket", "Offline");
}

// Asking for the network costs about 20 ms (the WLAN service alone takes
// 15 of it to describe the current connection), too much for every few
// seconds on the UI thread. So the answer is kept and asked again only when
// Windows says something changed (a Wi-Fi join or drop, an interface or a
// route coming or going), or after a minute in case a change slipped by.
// The callbacks come on system threads and only raise a flag.
std::atomic<bool> g_netDirty{ true };
QMutex g_netLock;
QString g_netText;
QElapsedTimer g_netAge;

void CALLBACK wlanChanged(PWLAN_NOTIFICATION_DATA d, PVOID)
{
    // Not the frequent ones (signal quality, scans), which change nothing shown.
    if (d && d->NotificationSource == WLAN_NOTIFICATION_SOURCE_ACM
        && (d->NotificationCode == wlan_notification_acm_connection_complete
            || d->NotificationCode == wlan_notification_acm_disconnected
            || d->NotificationCode == wlan_notification_acm_interface_arrival
            || d->NotificationCode == wlan_notification_acm_interface_removal))
        g_netDirty = true;
}

void CALLBACK interfaceChanged(PVOID, PMIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE) { g_netDirty = true; }
void CALLBACK routeChanged(PVOID, PMIB_IPFORWARD_ROW2, MIB_NOTIFICATION_TYPE) { g_netDirty = true; }

void watchNetwork()
{
    static std::once_flag once;
    std::call_once(once, [] {
        // Registered for the life of the process, like the WLAN handle.
        if (HANDLE w = wlanHandle())
            WlanRegisterNotification(w, WLAN_NOTIFICATION_SOURCE_ACM, TRUE, &wlanChanged, nullptr, nullptr, nullptr);
        HANDLE h = nullptr;
        NotifyIpInterfaceChange(AF_UNSPEC, &interfaceChanged, nullptr, FALSE, &h);
        h = nullptr;
        NotifyRouteChange2(AF_UNSPEC, &routeChanged, nullptr, FALSE, &h);
    });
}

QString network()
{
    watchNetwork();
    QMutexLocker lock(&g_netLock);
    if (g_netDirty.exchange(false) || !g_netAge.isValid() || g_netAge.hasExpired(60 * 1000)) {
        g_netText = readNetwork();
        g_netAge.start();
    }
    return g_netText;
}

} // namespace

Profile readProfile()
{
    Profile p;
    p.userName = userName();
    p.displayName = displayName(p.userName);
    p.machine = machineName();

    // ProductName never moved past "Windows 10": Windows 11 is told apart by
    // its build number.
    const int build = regString(HKEY_LOCAL_MACHINE, kCurrentVersion, L"CurrentBuild").toInt();
    QString edition = regString(HKEY_LOCAL_MACHINE, kCurrentVersion, L"ProductName");
    if (build >= 22000 && edition.startsWith(QLatin1String("Windows 10")))
        edition.replace(0, 10, QStringLiteral("Windows 11"));
    p.edition = edition.isEmpty() ? QStringLiteral("Windows") : edition;

    QString display = regString(HKEY_LOCAL_MACHINE, kCurrentVersion, L"DisplayVersion");
    if (display.isEmpty()) display = regString(HKEY_LOCAL_MACHINE, kCurrentVersion, L"ReleaseId");
    QString number = build > 0 ? QString::number(build) : QString();
    if (!number.isEmpty()) {
        const DWORD ubr = regDword(HKEY_LOCAL_MACHINE, kCurrentVersion, L"UBR");
        if (ubr) number += QLatin1Char('.') + QString::number(ubr);
    }
    if (display.isEmpty()) p.version = number;
    else if (number.isEmpty()) p.version = display;
    else p.version = display + QStringLiteral(" (") + number + QLatin1Char(')');

    // Settings' own 448 px cut first: the shell's picture is a 126 px
    // bitmap, soft on a card at 150% scale and up.
    p.picturePath = registryPicture();
    if (p.picturePath.isEmpty()) p.picturePath = shellPicture();
    if (p.picturePath.isEmpty()) p.picturePath = roamingPicture();
    return p;
}

Stats readStats()
{
    Stats s;
    s.uptimeMs = qint64(GetTickCount64());

    MEMORYSTATUSEX m{};
    m.dwLength = sizeof(m);
    if (GlobalMemoryStatusEx(&m)) {
        s.memTotal = m.ullTotalPhys;
        s.memUsed = m.ullTotalPhys - m.ullAvailPhys;
    }

    ULARGE_INTEGER freeToUs{}, total{}, totalFree{};
    if (GetDiskFreeSpaceExW(L"C:\\", &freeToUs, &total, &totalFree)) {
        s.diskFree = freeToUs.QuadPart;
        s.diskTotal = total.QuadPart;
    }

    SYSTEM_POWER_STATUS ps{};
    if (GetSystemPowerStatus(&ps) && !(ps.BatteryFlag & BATTERY_FLAG_NO_BATTERY)
        && ps.BatteryFlag != BATTERY_FLAG_UNKNOWN && ps.BatteryLifePercent <= 100) {
        s.battery = ps.BatteryLifePercent;
        s.charging = (ps.BatteryFlag & BATTERY_FLAG_CHARGING) != 0;
    }

    s.network = network();
    return s;
}
