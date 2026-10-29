#include "Windows.h"

#include <QFileInfo>
#include <dwmapi.h>
#include <shellscalingapi.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <algorithm>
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

// Whether the window already has the size of window rect `w`, so a move
// can leave its size (and the app's layout) alone.
bool sameSize(HWND h, const RECT &w)
{
    RECT cur;
    return GetWindowRect(h, &cur) && cur.right - cur.left == w.right - w.left && cur.bottom - cur.top == w.bottom - w.top;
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

RECT Windows::step(HWND h, const RECT &v)
{
    if (!IsWindow(h) || IsIconic(h) || IsZoomed(h)) return {};
    RECT w = outer(h, v);
    UINT f = SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS | (sameSize(h, w) ? SWP_NOSIZE : 0);
    if (!SetWindowPos(h, nullptr, w.left, w.top, w.right - w.left, w.bottom - w.top, f)) return {};
    return w;
}

QVariantList Windows::monitors() const
{
    struct Ctx { const Windows *self; QVariantList out; } ctx{ this, {} };
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR hm, HDC, LPRECT, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        MONITORINFOEXW mi{};
        mi.cbSize = sizeof(mi);
        if (!GetMonitorInfoW(hm, &mi)) return TRUE;
        UINT dx = 96, dy = 96;
        GetDpiForMonitor(hm, MDT_EFFECTIVE_DPI, &dx, &dy);
        RECT base = mi.rcWork;
        const RECT &L = c->self->m_barL, &R = c->self->m_barR;
        if (L.right > L.left && L.right == base.left && L.top < base.bottom && L.bottom > base.top) base.left = L.left;
        if (R.right > R.left && R.left == base.right && R.top < base.bottom && R.bottom > base.top) base.right = R.right;
        QString name = QString::fromWCharArray(mi.szDevice);
        QVariantMap m = rectMap(mi.rcMonitor);
        m.insert("id", name);
        m.insert("name", name);
        m.insert("work", rectMap(mi.rcWork));
        m.insert("base", rectMap(base));
        m.insert("dpi", int(dx));
        m.insert("primary", bool(mi.dwFlags & MONITORINFOF_PRIMARY));
        c->out.append(m);
        return TRUE;
    }, LPARAM(&ctx));
    return ctx.out;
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
        c.insert("appId", appId);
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
        c.insert("stashed", stashes.contains(h));
        c.insert("order", order++);
        clients.append(c);
    }
    m_procs = seen;
    for (auto it = m_margins.begin(); it != m_margins.end();)
        it = IsWindow(it.key()) ? std::next(it) : m_margins.erase(it);
    for (auto it = m_appIds.begin(); it != m_appIds.end();)
        it = IsWindow(it.key()) ? std::next(it) : m_appIds.erase(it);

    HWND fg = GetForegroundWindow();
    return { { "clients", clients }, { "monitors", monitors() }, { "active", fg ? hex(fg) : QString() } };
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
        UINT f = flags | (sameSize(o.h, w) ? SWP_NOSIZE : 0);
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
    for (auto &o : list) {
        if (!o.z) continue;
        UINT f = zf | (o.hung ? SWP_ASYNCWINDOWPOS : 0);
        if (o.z < 0) {
            SetWindowPos(o.h, HWND_BOTTOM, 0, 0, 0, 0, f);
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
