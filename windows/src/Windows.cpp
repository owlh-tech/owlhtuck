#include "Windows.h"
#include "SideThread.h"

#include <QCoreApplication>
#include <QFileInfo>
#include <appmodel.h>
#include <dwmapi.h>
#include <knownfolders.h>
#include <shellscalingapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <algorithm>
#include <memory>
#include <vector>

namespace {

// Shell surfaces that look like ordinary top-level windows but must never be
// stashed or count as "a window under the pointer".
const wchar_t *const kShellClasses[] = {
    L"Shell_TrayWnd", L"Shell_SecondaryTrayWnd", L"Progman", L"WorkerW",
    L"Windows.UI.Core.CoreWindow", L"XamlExplorerHostIslandWindow",
    L"TopLevelWindowForOverflowXamlIsland", L"NotifyIconOverflowWindow",
    L"MultitaskingViewFrame", L"ForegroundStaging", L"Xaml_WindowedPopupClass",
    L"#32768",
};

bool shellClass(const wchar_t *cls)
{
    for (auto c : kShellClasses)
        if (wcscmp(cls, c) == 0) return true;
    return false;
}

QVariantMap rectMap(const RECT &r)
{
    return { { "x", int(r.left) }, { "y", int(r.top) },
             { "w", int(r.right - r.left) }, { "h", int(r.bottom - r.top) } };
}

QVariantList pair(LONG a, LONG b) { return { int(a), int(b) }; }

bool covers(const RECT &outer, const RECT &inner)
{
    return outer.left <= inner.left && outer.top <= inner.top
        && outer.right >= inner.right && outer.bottom >= inner.bottom;
}

// The program's own name for itself ("Windows Terminal"), from its version
// resource; empty when it has none.
QString fileDescription(const wchar_t *path)
{
    DWORD dummy = 0, size = GetFileVersionInfoSizeW(path, &dummy);
    if (!size) return {};
    QByteArray buf(int(size), 0);
    if (!GetFileVersionInfoW(path, 0, size, buf.data())) return {};
    struct Lang { WORD lang, cp; } *langs = nullptr;
    UINT len = 0;
    if (!VerQueryValueW(buf.data(), L"\\VarFileInfo\\Translation", reinterpret_cast<void **>(&langs), &len) || len < sizeof(Lang))
        return {};
    wchar_t key[64];
    swprintf(key, 64, L"\\StringFileInfo\\%04x%04x\\FileDescription", langs[0].lang, langs[0].cp);
    wchar_t *val = nullptr;
    if (!VerQueryValueW(buf.data(), key, reinterpret_cast<void **>(&val), &len) || !len) return {};
    return QString::fromWCharArray(val).trimmed();
}

bool selfElevated()
{
    HANDLE tok = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &tok)) return false;
    TOKEN_ELEVATION e{};
    DWORD len = 0;
    bool r = GetTokenInformation(tok, TokenElevation, &e, sizeof(e), &len) && e.TokenIsElevated;
    CloseHandle(tok);
    return r;
}

// rcNormalPosition is in workspace coordinates (relative to the work area of
// the window's monitor) for every window without WS_EX_TOOLWINDOW.
POINT workspaceOffset(HWND h)
{
    if (GetWindowLongW(h, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return { 0, 0 };
    MONITORINFO mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mi);
    return { mi.rcWork.left - mi.rcMonitor.left, mi.rcWork.top - mi.rcMonitor.top };
}

// PKEY_AppUserModel_ID, spelled out so no GUID library is needed.
const PROPERTYKEY kAumid = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 5 };

// The app a window names for itself (its AppUserModelID): a packaged app in
// ApplicationFrameHost's frame, an installed web app in its browser's
// process. Empty for most windows, which go by their exe.
QString windowAppId(HWND h)
{
    QString id;
    IPropertyStore *ps = nullptr;
    if (FAILED(SHGetPropertyStoreForWindow(h, IID_PPV_ARGS(&ps)))) return id;
    PROPVARIANT v;
    PropVariantInit(&v);
    if (SUCCEEDED(ps->GetValue(kAumid, &v)) && v.vt == VT_LPWSTR) id = QString::fromWCharArray(v.pwszVal);
    PropVariantClear(&v);
    ps->Release();
    return id;
}

// An app's name as Start shows it, by its AppUserModelID; empty for an id
// Start doesn't list. Asks the shell's Apps folder, which can take long.
QString startName(const QString &aumid)
{
    QString name;
    IShellItem *item = nullptr;
    if (SUCCEEDED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, reinterpret_cast<const wchar_t *>(aumid.utf16()),
                                            IID_PPV_ARGS(&item)))) {
        wchar_t *s = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &s)) && s) {
            name = QString::fromWCharArray(s).trimmed();
            CoTaskMemFree(s);
        }
        item->Release();
    }
    return name;
}

} // namespace

Windows::Windows() : m_selfElevated(selfElevated()) {}

QString Windows::hex(HWND h)
{
    return QString::number(quintptr(h), 16);
}

HWND Windows::fromHex(const QString &s)
{
    bool ok = false;
    auto v = s.toULongLong(&ok, 16);
    return ok ? HWND(quintptr(v)) : nullptr;
}

bool Windows::visibleRect(HWND h, RECT &out)
{
    if (SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &out, sizeof(out)))
        && out.right > out.left)
        return true;
    return GetWindowRect(h, &out);
}

namespace {

bool seeThrough(HWND h)
{
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) return true;
    if (!(GetWindowLongW(h, GWL_EXSTYLE) & WS_EX_LAYERED)) return false;
    // Only a window that set a constant alpha answers; one drawn with
    // UpdateLayeredWindow is hit tested by its pixels already.
    BYTE alpha = 255;
    DWORD flags = 0;
    return GetLayeredWindowAttributes(h, nullptr, &alpha, &flags) && (flags & LWA_ALPHA) && alpha == 0;
}

} // namespace

HWND Windows::rootAt(POINT p)
{
    HWND h = WindowFromPoint(p);
    HWND root = h ? GetAncestor(h, GA_ROOT) : nullptr;
    if (!root || !seeThrough(root)) return root;
    // Down the z-order from it to the first window there that shows.
    for (HWND w = GetWindow(root, GW_HWNDNEXT); w; w = GetWindow(w, GW_HWNDNEXT)) {
        RECT r;
        if (!IsWindowVisible(w) || !GetWindowRect(w, &r) || !PtInRect(&r, p)) continue;
        if (GetWindowLongW(w, GWL_EXSTYLE) & WS_EX_TRANSPARENT) continue;   // click-through, as WindowFromPoint has it
        if (!seeThrough(w)) return w;
    }
    return nullptr;
}

bool Windows::isShellWindow(HWND h)
{
    wchar_t cls[256];
    return GetClassNameW(h, cls, 256) && shellClass(cls);
}

HWND Windows::explorerTray()
{
    for (HWND h = nullptr; (h = FindWindowExW(nullptr, h, L"Shell_TrayWnd", nullptr));)
        if (!ownProcess(h)) return h;
    return nullptr;
}

bool Windows::ownProcess(HWND h)
{
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    return pid == GetCurrentProcessId();
}

void Windows::sendUnassignedKey()
{
    INPUT in[2]{};
    in[0].type = in[1].type = INPUT_KEYBOARD;
    in[0].ki.wVk = in[1].ki.wVk = 0xE8;
    in[1].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(2, in, sizeof(INPUT));
}

Windows::Proc Windows::procOf(DWORD pid)
{
    auto it = m_procs.constFind(pid);
    if (it != m_procs.cend()) return *it;
    Proc p;
    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!ph) {
        // Access denied: a protected or elevated process. Either way our
        // moves would fail without a word, so treat it as elevated.
        p.elevated = true;
    } else {
        wchar_t buf[MAX_PATH * 2];
        DWORD n = DWORD(std::size(buf));
        if (QueryFullProcessImageNameW(ph, 0, buf, &n)) {
            p.exe = QFileInfo(QString::fromWCharArray(buf, int(n))).fileName().toLower();
            p.app = fileDescription(buf);
        }
        UINT32 an = UINT32(std::size(buf));
        if (GetApplicationUserModelId(ph, &an, buf) == ERROR_SUCCESS) p.aumid = QString::fromWCharArray(buf);
        HANDLE tok = nullptr;
        if (OpenProcessToken(ph, TOKEN_QUERY, &tok)) {
            TOKEN_ELEVATION e{};
            DWORD len = 0;
            if (GetTokenInformation(tok, TokenElevation, &e, sizeof(e), &len)) p.elevated = e.TokenIsElevated;
            CloseHandle(tok);
        } else {
            p.elevated = true;
        }
        CloseHandle(ph);
    }
    m_procs.insert(pid, p);
    return p;
}

// The invisible frame: window rect minus visible bounds, per side, as
// positive numbers. Measured live in the normal state and remembered, because
// a maximized or minimized window can't be measured.
RECT Windows::margins(HWND h)
{
    if (!IsIconic(h) && !IsZoomed(h)) {
        RECT wr, vr;
        if (GetWindowRect(h, &wr) && SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &vr, sizeof(vr)))) {
            RECT m{ vr.left - wr.left, vr.top - wr.top, wr.right - vr.right, wr.bottom - vr.bottom };
            m_margins.insert(h, m);
            return m;
        }
    }
    auto it = m_margins.constFind(h);
    if (it != m_margins.cend()) return *it;
    RECT m{};
    if (GetWindowLongW(h, GWL_STYLE) & WS_THICKFRAME) {
        UINT dpi = GetDpiForWindow(h);
        int f = GetSystemMetricsForDpi(SM_CXSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
        m = { f, 0, f, f };
    }
    return m;
}

RECT Windows::normalRect(HWND h, const WINDOWPLACEMENT &wp)
{
    POINT o = workspaceOffset(h);
    RECT m = margins(h);
    RECT r = wp.rcNormalPosition;
    return { r.left + o.x + m.left, r.top + o.y + m.top, r.right + o.x - m.right, r.bottom + o.y - m.bottom };
}

void Windows::setNormal(HWND h, const RECT &v, UINT showCmd)
{
    WINDOWPLACEMENT wp{};
    wp.length = sizeof(wp);
    if (!GetWindowPlacement(h, &wp)) return;
    POINT o = workspaceOffset(h);
    RECT m = margins(h);
    wp.rcNormalPosition = { v.left - o.x - m.left, v.top - o.y - m.top, v.right - o.x + m.right, v.bottom - o.y + m.bottom };
    wp.showCmd = showCmd;
    wp.flags = 0;
    SetWindowPlacement(h, &wp);
}

// The window rect for visible bounds: the invisible frame added back.
RECT Windows::outer(HWND h, const RECT &v)
{
    RECT m = margins(h);
    return { v.left - m.left, v.top - m.top, v.right + m.right, v.bottom + m.bottom };
}

HMONITOR Windows::monitorById(const QString &id)
{
    if (id.isEmpty()) return nullptr;
    struct Ctx { const QString *id; HMONITOR found; } ctx{ &id, nullptr };
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR hm, HDC, LPRECT, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (!GetMonitorInfoW(hm, &mi) || QString::fromWCharArray(mi.szDevice) != *c->id) return TRUE;
        c->found = hm;
        return FALSE;
    }, LPARAM(&ctx));
    return ctx.found;
}

// Each active display path joins a source (the GDI device, `\\.\DISPLAY1`)
// to a target (the monitor): the target knows the monitor's device path,
// which stays the same across reconnects and reboots, and its own name. A
// cloned source has several targets; the first one names it.
void Windows::loadMonitorNames() const
{
    m_names.clear();
    std::vector<DISPLAYCONFIG_PATH_INFO> paths;
    std::vector<DISPLAYCONFIG_MODE_INFO> modes;
    LONG rc = ERROR_INSUFFICIENT_BUFFER;
    for (int tries = 0; rc == ERROR_INSUFFICIENT_BUFFER && tries < 3; ++tries) {
        UINT32 np = 0, nm = 0;
        if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &np, &nm) != ERROR_SUCCESS) break;
        paths.resize(np);
        modes.resize(nm);
        rc = QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &np, paths.data(), &nm, modes.data(), nullptr);
        paths.resize(np);
    }
    if (rc != ERROR_SUCCESS) paths.clear();
    for (const auto &p : paths) {
        DISPLAYCONFIG_SOURCE_DEVICE_NAME src{};
        src.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
        src.header.size = sizeof(src);
        src.header.adapterId = p.sourceInfo.adapterId;
        src.header.id = p.sourceInfo.id;
        if (DisplayConfigGetDeviceInfo(&src.header) != ERROR_SUCCESS) continue;
        const QString gdi = QString::fromWCharArray(src.viewGdiDeviceName);
        if (m_names.contains(gdi)) continue;
        DISPLAYCONFIG_TARGET_DEVICE_NAME tgt{};
        tgt.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
        tgt.header.size = sizeof(tgt);
        tgt.header.adapterId = p.targetInfo.adapterId;
        tgt.header.id = p.targetInfo.id;
        if (DisplayConfigGetDeviceInfo(&tgt.header) != ERROR_SUCCESS) continue;
        Names n{ QString::fromWCharArray(tgt.monitorDevicePath).trimmed(),
                 QString::fromWCharArray(tgt.monitorFriendlyDeviceName).trimmed() };
        // No path (an indirect or virtual display): the display device's
        // interface path, as for a monitor this lookup can't name at all.
        if (n.key.isEmpty()) {
            DISPLAY_DEVICEW dd{};
            dd.cb = sizeof(dd);
            if (EnumDisplayDevicesW(src.viewGdiDeviceName, 0, &dd, EDD_GET_DEVICE_INTERFACE_NAME) && dd.DeviceID[0])
                n.key = QString::fromWCharArray(dd.DeviceID);
        }
        m_names.insert(gdi, n);
    }
}

QVariantList Windows::monitors() const
{
    struct Ctx { const Windows *self; QVariantList out; bool missing; } ctx{ this, {}, false };
    // A monitor the cache doesn't know (the first call, or it came after the
    // last lookup): all are looked up again, once.
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR hm, HDC, LPRECT, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (GetMonitorInfoW(hm, &mi) && !c->self->m_names.contains(QString::fromWCharArray(mi.szDevice))) {
            c->missing = true;
            return FALSE;
        }
        return TRUE;
    }, LPARAM(&ctx));
    if (ctx.missing) {
        loadMonitorNames();
        // What the display configuration couldn't name, the display device
        // can (its interface path), or else the GDI name stands in. Kept so
        // the lookup isn't repeated for every snapshot.
        EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR hm, HDC, LPRECT, LPARAM lp) -> BOOL {
            auto *c = reinterpret_cast<Ctx *>(lp);
            MONITORINFOEXW mi{};
            mi.cbSize = sizeof(mi);
            if (!GetMonitorInfoW(hm, &mi)) return TRUE;
            const QString gdi = QString::fromWCharArray(mi.szDevice);
            if (c->self->m_names.contains(gdi)) return TRUE;
            Names n;
            DISPLAY_DEVICEW dd{};
            dd.cb = sizeof(dd);
            if (EnumDisplayDevicesW(mi.szDevice, 0, &dd, EDD_GET_DEVICE_INTERFACE_NAME) && dd.DeviceID[0])
                n.key = QString::fromWCharArray(dd.DeviceID);
            c->self->m_names.insert(gdi, n);
            return TRUE;
        }, LPARAM(&ctx));
    }
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR hm, HDC, LPRECT, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (!GetMonitorInfoW(hm, &mi)) return TRUE;
        UINT dx = 96, dy = 96;
        GetDpiForMonitor(hm, MDT_EFFECTIVE_DPI, &dx, &dy);
        QString name = QString::fromWCharArray(mi.szDevice);
        // Only this monitor's own gutters are added back: a neighbour's bar
        // can touch this monitor's edge too.
        RECT base = mi.rcWork;
        auto bars = c->self->m_bars.constFind(name);
        if (bars != c->self->m_bars.cend()) {
            const RECT &L = bars->first, &R = bars->second;
            if (L.right > L.left && L.right == base.left && L.top < base.bottom && L.bottom > base.top) base.left = L.left;
            if (R.right > R.left && R.left == base.right && R.top < base.bottom && R.bottom > base.top) base.right = R.right;
        }
        const Names n = c->self->m_names.value(name);
        QVariantMap m = rectMap(mi.rcMonitor);
        m.insert("id", name);
        m.insert("name", name);
        m.insert("key", n.key.isEmpty() ? name : n.key);
        m.insert("label", n.label.isEmpty() ? QCoreApplication::translate("tuck", "Display %1").arg(c->out.size() + 1) : n.label);
        m.insert("work", rectMap(mi.rcWork));
        m.insert("base", rectMap(base));
        m.insert("dpi", int(dx));
        m.insert("primary", bool(mi.dwFlags & MONITORINFOF_PRIMARY));
        c->out.append(m);
        return TRUE;
    }, LPARAM(&ctx));
    return ctx.out;
}

// The app's name as Start shows it, by its AppUserModelID: what a packaged
// app is called ("Microsoft To Do"), where its window's process is only
// the frame every such app shares ("Application Frame Host"). Empty for an
// id Start doesn't list. Asked once per id.
QString Windows::appName(const QString &aumid)
{
    if (aumid.isEmpty()) return {};
    auto it = m_appNames.constFind(aumid);
    if (it != m_appNames.cend()) return *it;
    if (!m_side) {
        const QString name = startName(aumid);
        m_appNames.insert(aumid, name);
        return name;
    }
    if (m_naming.contains(aumid)) return {};
    // Asked on the side thread: the Apps folder answers in a few ms once
    // it is up, and then the name is in this snapshot as before. The first
    // time it can take seconds; the snapshot goes without and the name
    // comes after.
    auto name = std::make_shared<QString>();
    const bool here = m_side->run([name, aumid] { *name = startName(aumid); }, 40, [this, name, aumid] {
        m_later([this, name, aumid] {
            m_naming.remove(aumid);
            m_appNames.insert(aumid, *name);
            if (!name->isEmpty() && m_named) m_named();
        });
    });
    if (!here) {
        m_naming.insert(aumid);
        return {};
    }
    m_appNames.insert(aumid, *name);
    return *name;
}

void Windows::setLookups(SideThread *side, Later later, std::function<void()> named)
{
    m_side = side;
    m_later = std::move(later);
    m_named = std::move(named);
}

void Windows::setPeek(bool on)
{
    if (on == m_peek) return;
    m_peek = on;
    if (!on) return;        // snapshot() tells each window as it lists it
    const BOOL no = FALSE;
    for (HWND h : std::as_const(m_noPeek))
        if (IsWindow(h)) DwmSetWindowAttribute(h, DWMWA_EXCLUDED_FROM_PEEK, &no, sizeof(no));
    m_noPeek.clear();
}

QVariantMap Windows::snapshot(const QSet<HWND> &stashes)
{
    std::vector<HWND> all;
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        reinterpret_cast<std::vector<HWND> *>(lp)->push_back(h);
        return TRUE;
    }, LPARAM(&all));

    QVariantList clients;
    QHash<DWORD, Proc> seen;
    struct Mon { RECT rc; QString name; };
    QHash<HMONITOR, Mon> mons;          // asked once per monitor, not per window
    const DWORD self = GetCurrentProcessId();
    int order = 0;
    for (HWND h : all) {
        if (!IsWindowVisible(h)) continue;
        LONG st = GetWindowLongW(h, GWL_STYLE), ex = GetWindowLongW(h, GWL_EXSTYLE);
        if (st & WS_CHILD) continue;
        if (GetWindow(h, GW_OWNER)) continue;
        if ((ex & WS_EX_TOOLWINDOW) && !(ex & WS_EX_APPWINDOW)) continue;
        if (!(st & (WS_CAPTION | WS_THICKFRAME)) && !(ex & WS_EX_APPWINDOW)) continue;
        wchar_t cls[256];
        GetClassNameW(h, cls, 256);
        if (shellClass(cls)) continue;
        DWORD pid = 0;
        GetWindowThreadProcessId(h, &pid);
        if (pid == self) continue;
        // Window rect and visible bounds, each asked once: together they are
        // also the frame margins (as in visibleRect and margins()).
        RECT wr, vr;
        if (!GetWindowRect(h, &wr)) continue;
        bool framed = SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &vr, sizeof(vr)))
                   && vr.right > vr.left;
        if (!framed) vr = wr;
        bool iconic = IsIconic(h);
        if (!iconic && (vr.right - vr.left < 8 || vr.bottom - vr.top < 8)) continue;

        Proc p = procOf(pid);
        seen.insert(pid, p);
        DWORD cloaked = 0;
        DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof(cloaked));
        bool zoomed = IsZoomed(h);
        RECT normal = vr;
        if (iconic || zoomed) {
            WINDOWPLACEMENT wp{};
            wp.length = sizeof(wp);
            GetWindowPlacement(h, &wp);
            normal = normalRect(h, wp);
        } else if (framed) {
            // Remember the frame while it can be measured.
            m_margins.insert(h, RECT{ vr.left - wr.left, vr.top - wr.top, wr.right - vr.right, wr.bottom - vr.bottom });
        }

        HMONITOR hm = MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST);
        auto mit = mons.find(hm);
        if (mit == mons.end()) {
            MONITORINFOEXW mi{};
            mi.cbSize = sizeof(mi);
            GetMonitorInfoW(hm, &mi);
            mit = mons.insert(hm, { mi.rcMonitor, QString::fromWCharArray(mi.szDevice) });
        }
        wchar_t title[512];
        int tn = GetWindowTextW(h, title, 512);
        // Asked again until there is one: a browser names its web app's
        // window a moment after making it.
        auto aid = m_appIds.constFind(h);
        QString appId = aid != m_appIds.cend() ? *aid : windowAppId(h);
        if (aid == m_appIds.cend() && !appId.isEmpty()) m_appIds.insert(h, appId);

        QVariantMap c;
        c.insert("addr", hex(h));
        c.insert("cls", QString::fromWCharArray(cls));
        c.insert("exe", p.exe);
        c.insert("app", p.app);
        // What the app is called, where Start knows better than the program
        // file does: the app the window names, else its process's own.
        c.insert("name", appName(appId.isEmpty() ? p.aumid : appId));
        c.insert("appId", appId);
        c.insert("procAppId", p.aumid);
        c.insert("title", QString::fromWCharArray(title, tn));
        c.insert("at", pair(vr.left, vr.top));
        c.insert("size", pair(vr.right - vr.left, vr.bottom - vr.top));
        c.insert("normal", rectMap(normal));
        c.insert("maximized", zoomed);
        c.insert("minimized", iconic);
        c.insert("fullscreen", !zoomed && !iconic && covers(wr, mit->rc));
        c.insert("monitor", mit->name);
        c.insert("cloaked", cloaked != 0);
        c.insert("eligible", cloaked == 0 && !p.exe.isEmpty() && (m_selfElevated || !p.elevated)
                             && !IsHungAppWindow(h));
        c.insert("resizable", bool(st & WS_THICKFRAME));
        // Windows scales it itself: its program doesn't follow each
        // monitor's scale. Such a window gets another size and place
        // altogether when its rect reaches over an edge between monitors.
        c.insert("scaled", GetAwarenessFromDpiAwarenessContext(GetWindowDpiAwarenessContext(h))
                               != DPI_AWARENESS_PER_MONITOR_AWARE);
        c.insert("dialog", dialogLike(h));
        c.insert("topmost", bool(ex & WS_EX_TOPMOST));
        c.insert("stashed", stashes.contains(h));
        c.insert("order", order++);
        clients.append(c);
        if (!m_peek && !m_noPeek.contains(h)) {
            const BOOL yes = TRUE;
            DwmSetWindowAttribute(h, DWMWA_EXCLUDED_FROM_PEEK, &yes, sizeof(yes));
            m_noPeek.insert(h);
        }
    }
    m_procs = seen;
    for (auto it = m_margins.begin(); it != m_margins.end();)
        it = IsWindow(it.key()) ? std::next(it) : m_margins.erase(it);
    for (auto it = m_appIds.begin(); it != m_appIds.end();)
        it = IsWindow(it.key()) ? std::next(it) : m_appIds.erase(it);
    for (auto it = m_noPeek.begin(); it != m_noPeek.end();)
        it = IsWindow(*it) ? std::next(it) : m_noPeek.erase(it);

    HWND fg = GetForegroundWindow();
    return { { "clients", clients }, { "monitors", monitors() }, { "active", fg ? hex(fg) : QString() } };
}

HWND Windows::realOwner(HWND h)
{
    HWND o = GetWindow(h, GW_OWNER);
    RECT r;
    if (!o || !IsWindowVisible(o) || !GetWindowRect(o, &r) || r.right - r.left < 8 || r.bottom - r.top < 8)
        return nullptr;
    return o;
}

bool Windows::dialogLike(HWND h)
{
    const LONG st = GetWindowLongW(h, GWL_STYLE), ex = GetWindowLongW(h, GWL_EXSTYLE);
    if (st & WS_CHILD) return false;
    if (ex & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST)) return false;
    if ((st & WS_CAPTION) != WS_CAPTION) return false;
    if (HWND o = realOwner(h)) {
        wchar_t cls[16];
        return (GetClassNameW(h, cls, 16) > 0 && !wcscmp(cls, L"#32770")) || !IsWindowEnabled(o);
    }
    return !(st & WS_MAXIMIZEBOX);
}

QVariantMap Windows::dialog(HWND h)
{
    RECT vr;
    if (!h || !IsWindow(h) || !IsWindowVisible(h) || IsIconic(h) || IsZoomed(h) || !visibleRect(h, vr)) return {};
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    const Proc p = procOf(pid);
    MONITORINFOEXW mi{};
    mi.cbSize = sizeof(mi);
    GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mi);
    QVariantMap m = rectMap(vr);
    m.insert("exe", p.exe);
    m.insert("monitor", QString::fromWCharArray(mi.szDevice));
    m.insert("movable", (m_selfElevated || !p.elevated) && !IsHungAppWindow(h));
    return m;
}

void Windows::moveOnly(HWND h, int x, int y)
{
    RECT wr, vr;
    if (!h || !IsWindow(h) || !GetWindowRect(h, &wr) || !visibleRect(h, vr)) return;
    SetWindowPos(h, nullptr, x - (vr.left - wr.left), y - (vr.top - wr.top), 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS);
}

void Windows::apply(const QVariantList &ops)
{
    struct Op { HWND h; bool hung, show, move, maximize; RECT r; int z; UINT keep; };
    std::vector<Op> list;
    for (const QVariant &v : ops) {
        QVariantMap m = v.toMap();
        HWND h = fromHex(m.value("hwnd").toString());
        if (!h || !IsWindow(h)) continue;
        QString keep = m.value("keep").toString();
        Op o{ h, m.value("async").toBool() || IsHungAppWindow(h), m.value("show").toBool(), m.contains("x"),
              m.value("maximize").toBool(), {}, 0,
              UINT(keep == "min" ? SW_SHOWMINNOACTIVE : keep == "max" ? SW_SHOWMAXIMIZED : keep == "hidden" ? SW_HIDE : 0) };
        if (o.move) {
            int x = m.value("x").toInt(), y = m.value("y").toInt();
            o.r = { x, y, x + m.value("w").toInt(), y + m.value("h").toInt() };
        }
        QString z = m.value("z").toString();
        o.z = z == "top" ? 1 : z == "bottom" ? -1 : 0;
        list.push_back(o);
    }
    if (list.empty()) return;

    // Shown from minimized or maximized: to its new rect when it has one,
    // not first back to its old restored one. The rect is also set again
    // below, as a move: some apps (WinForms, WPF) restore to a size of their
    // own whatever the placement says.
    for (auto &o : list) {
        if (!o.show || o.hung || !(IsIconic(o.h) || IsZoomed(o.h))) continue;
        if (o.move && !o.keep) setNormal(o.h, o.r, IsIconic(o.h) ? SW_SHOWMINNOACTIVE : SW_SHOWMAXIMIZED);
        ShowWindow(o.h, SW_SHOWNOACTIVATE);
    }

    // Moves: windows in the normal state go in one deferred batch; a window
    // still minimized or maximized gets the rect as its restored one; hung
    // ones are posted so they can't block us.
    const UINT flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
    struct Move { HWND h; RECT w; UINT f; };
    std::vector<Move> batch;
    for (auto &o : list) {
        if (!o.move) continue;
        if (o.keep) { if (!o.hung) setNormal(o.h, o.r, o.keep); continue; }
        if (IsIconic(o.h) || IsZoomed(o.h)) {
            if (!o.hung) setNormal(o.h, o.r, IsIconic(o.h) ? SW_SHOWMINNOACTIVE : SW_SHOWMAXIMIZED);
            continue;
        }
        RECT w = outer(o.h, o.r);
        // Always with its size, even when that is the one it has: Revit
        // ignores a move that says SWP_NOSIZE. An unchanged size costs the
        // app nothing (no WM_SIZE).
        UINT f = flags;
        if (o.hung) { SetWindowPos(o.h, nullptr, w.left, w.top, w.right - w.left, w.bottom - w.top, f | SWP_ASYNCWINDOWPOS); continue; }
        batch.push_back({ o.h, w, f });
    }
    if (!batch.empty()) {
        HDWP d = BeginDeferWindowPos(int(batch.size()));
        for (auto &b : batch) {
            if (!d) break;
            d = DeferWindowPos(d, b.h, nullptr, b.w.left, b.w.top, b.w.right - b.w.left, b.w.bottom - b.w.top, b.f);
        }
        if (!d || !EndDeferWindowPos(d)) {
            for (auto &b : batch)
                SetWindowPos(b.h, nullptr, b.w.left, b.w.top, b.w.right - b.w.left, b.w.bottom - b.w.top, b.f);
        }
    }

    for (auto &o : list)
        if (o.maximize && !IsZoomed(o.h)) (o.hung ? ShowWindowAsync : ShowWindow)(o.h, SW_MAXIMIZE);

    bool restacked = false;
    const UINT zf = SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER;
    std::vector<Op *> bottoms;
    for (auto &o : list) {
        if (!o.z) continue;
        UINT f = zf | (o.hung ? SWP_ASYNCWINDOWPOS : 0);
        if (o.z < 0) {
            bottoms.push_back(&o);
            continue;
        } else if (GetWindowLongW(o.h, GWL_EXSTYLE) & WS_EX_TOPMOST) {
            SetWindowPos(o.h, HWND_TOP, 0, 0, 0, 0, f);
        } else {
            // HWND_TOP from a background process stops below the foreground
            // window. Through the topmost band and straight back out lands
            // on top of every ordinary window, still not topmost.
            SetWindowPos(o.h, HWND_TOPMOST, 0, 0, 0, 0, f);
            SetWindowPos(o.h, HWND_NOTOPMOST, 0, 0, 0, 0, f);
        }
        restacked = true;
    }
    // To the bottom, the first of them ending on top of the others. Sent
    // down one by one in that order, the first lay under the rest until
    // each had followed: a pile already in order was scrambled for a few
    // frames on every tuck (its windows flashed through one another). So
    // they are placed from the back, each straight to its final spot, and
    // one that is there already is not touched: no step puts a window on
    // the wrong side of another, and a pile in order costs no call at all.
    if (!bottoms.empty()) {
        // Takes no place in what is seen of the z-order.
        auto unseen = [this](HWND w) {
            if (m_backdrops.contains(w) || !IsWindowVisible(w) || IsIconic(w)) return true;
            DWORD cloaked = 0;
            if (SUCCEEDED(DwmGetWindowAttribute(w, DWMWA_CLOAKED, &cloaked, sizeof cloaked)) && cloaked) return true;
            wchar_t cls[16];
            return GetClassNameW(w, cls, 16) > 0 && (!wcscmp(cls, L"Progman") || !wcscmp(cls, L"WorkerW"));
        };
        auto nextSeen = [&unseen](HWND w) {
            do w = GetWindow(w, GW_HWNDNEXT); while (w && unseen(w));
            return w;
        };
        HWND under = nullptr;   // the one placed last: this one goes right above it
        for (auto it = bottoms.rbegin(); it != bottoms.rend(); ++it) {
            const Op &o = **it;
            UINT f = zf | (o.hung ? SWP_ASYNCWINDOWPOS : 0);
            if (nextSeen(o.h) != under) {
                if (!under) {
                    SetWindowPos(o.h, HWND_BOTTOM, 0, 0, 0, 0, f);
                    restacked = true;
                } else {
                    // Below whatever is right above `under`. Not below a
                    // topmost window, which could take it into that band.
                    HWND above = GetWindow(under, GW_HWNDPREV);
                    if (above != o.h) {
                        bool band = above && !(GetWindowLongW(above, GWL_EXSTYLE) & WS_EX_TOPMOST);
                        SetWindowPos(o.h, band ? above : HWND_TOP, 0, 0, 0, 0, f);
                    }
                }
            }
            under = o.h;
        }
    }
    if (restacked)
        for (HWND b : m_backdrops) SetWindowPos(b, HWND_BOTTOM, 0, 0, 0, 0, zf);
}

bool Windows::focus(HWND h)
{
    if (!h || !IsWindow(h)) return false;
    if (IsIconic(h)) (IsHungAppWindow(h) ? ShowWindowAsync : ShowWindow)(h, SW_RESTORE);
    if (SetForegroundWindow(h) && GetForegroundWindow() == h) return true;
    // The foreground lock lets the process that sent the last input take
    // focus. An unassigned key makes that us, harmlessly.
    sendUnassignedKey();
    return SetForegroundWindow(h);
}
