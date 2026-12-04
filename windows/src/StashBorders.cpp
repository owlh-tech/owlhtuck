#include "StashBorders.h"
#include "AppIcons.h"
#include "Windows.h"

#include <QStringList>
#include <appmodel.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

namespace {

// Windows 11 (build 22000) and later; spelled out for older SDKs.
constexpr DWORD kBorderColor = 34;           // DWMWA_BORDER_COLOR
constexpr COLORREF kDefault = 0xFFFFFFFF;    // DWMWA_COLOR_DEFAULT

// PKEY_AppUserModel_ID, as in AppIcons.cpp.
const PROPERTYKEY kAumid = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 5 };

bool setBorder(HWND h, COLORREF c)
{
    return SUCCEEDED(DwmSetWindowAttribute(h, kBorderColor, &c, sizeof(c)));
}

// What names the app, as the rail groups it: the AppUserModelID the window
// gives (installed web apps, a packaged app's frame), the one its process
// has (packaged apps), or its program file.
QString appKey(HWND h)
{
    IPropertyStore *ps = nullptr;
    if (SUCCEEDED(SHGetPropertyStoreForWindow(h, IID_PPV_ARGS(&ps)))) {
        PROPVARIANT v;
        PropVariantInit(&v);
        QString id;
        if (SUCCEEDED(ps->GetValue(kAumid, &v)) && v.vt == VT_LPWSTR) id = QString::fromWCharArray(v.pwszVal);
        PropVariantClear(&v);
        ps->Release();
        if (!id.isEmpty()) return id;
    }
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!ph) return {};
    QString key;
    wchar_t buf[MAX_PATH * 2];
    UINT32 len = UINT32(std::size(buf));
    if (GetApplicationUserModelId(ph, &len, buf) == ERROR_SUCCESS) key = QString::fromWCharArray(buf);
    DWORD n = DWORD(std::size(buf));
    if (key.isEmpty() && QueryFullProcessImageNameW(ph, 0, buf, &n)) key = QString::fromWCharArray(buf, int(n)).toLower();
    CloseHandle(ph);
    return key;
}

// The program file's name, lowercase, as settings.json names programs.
QString exeOf(HWND h)
{
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!ph) return {};
    QString exe;
    wchar_t buf[MAX_PATH * 2];
    DWORD n = DWORD(std::size(buf));
    if (QueryFullProcessImageNameW(ph, 0, buf, &n)) {
        exe = QString::fromWCharArray(buf, int(n)).toLower();
        exe = exe.mid(exe.lastIndexOf('\\') + 1);
    }
    CloseHandle(ph);
    return exe;
}

COLORREF ref(const QColor &c) { return RGB(c.red(), c.green(), c.blue()); }

} // namespace

QColor StashBorders::colourFor(HWND h)
{
    if (!m_overrides.isEmpty()) {
        const QColor own = m_overrides.value(exeOf(h));
        if (own.isValid()) return own;
    }
    const QString key = appKey(h);
    const QString slot = key.isEmpty() ? QLatin1Char('#') + Windows::hex(h) : key;
    auto it = m_byApp.constFind(slot);
    if (it != m_byApp.cend()) return *it;
    // The icon as the rail shows it. The id's exe part only keys AppIcons'
    // own cache, which this one doesn't use.
    auto read = [h, key] {
        AppIcons icons;
        QSize size;
        const QImage icon = icons.requestImage(Windows::hex(h) + '/', &size, QSize(64, 64));
        return BrandColor::fromIcon(icon, key).color;
    };
    if (!m_side) return *m_byApp.insert(slot, read());
    if (m_reading.contains(slot)) return {};
    auto c = std::make_shared<QColor>();
    const bool here = m_side->run([c, read] { *c = read(); }, 40, [this, c, slot] {
        m_later([this, c, slot] {
            m_reading.remove(slot);
            m_byApp.insert(slot, *c);
            sync(m_stashes, m_on, m_overrides);
            if (m_colouredLate) m_colouredLate();
        });
    });
    if (!here) {
        m_reading.insert(slot);
        return {};
    }
    return *m_byApp.insert(slot, *c);
}

void StashBorders::setLookups(SideThread *side, Later later, std::function<void()> coloured)
{
    m_side = side;
    m_later = std::move(later);
    m_colouredLate = std::move(coloured);
}

void StashBorders::sync(const QSet<HWND> &stashes, bool on, const Overrides &overrides)
{
    const bool recolour = overrides != m_overrides;
    m_overrides = overrides;
    m_stashes = stashes;
    m_on = on;
    const QSet<HWND> want = on ? stashes : QSet<HWND>();
    bool changed = false;
    for (auto it = m_coloured.begin(); it != m_coloured.end();) {
        const HWND h = it.key();
        if (want.contains(h) && IsWindow(h)) {
            // Still a stash: only a change of the user's colours touches it.
            if (recolour) {
                const QColor own = colourFor(h);
                const COLORREF c = own.isValid() ? ref(own) : it.value();
                if (c != it.value() && setBorder(h, c)) it.value() = c;
            }
            ++it;
            continue;
        }
        if (IsWindow(h)) setBorder(h, kDefault);
        it = m_coloured.erase(it);
        changed = true;
    }
    for (HWND h : want) {
        if (m_coloured.contains(h) || !IsWindow(h)) continue;
        const QColor own = colourFor(h);
        if (!own.isValid()) continue;        // its icon is still being read: sync comes again
        const COLORREF c = ref(own);
        if (!setBorder(h, c)) continue;
        m_coloured.insert(h, c);
        changed = true;
    }
    if (!changed || !m_save) return;
    QStringList list;
    for (auto it = m_coloured.cbegin(); it != m_coloured.cend(); ++it) list << Windows::hex(it.key());
    m_save(list);
}

void StashBorders::reassert()
{
    for (auto it = m_coloured.cbegin(); it != m_coloured.cend(); ++it)
        if (IsWindow(it.key())) setBorder(it.key(), it.value());
}

void StashBorders::restore(const QStringList &hwnds)
{
    for (const QString &s : hwnds) {
        const HWND h = Windows::fromHex(s);
        if (h && IsWindow(h)) setBorder(h, kDefault);
    }
}
