#include "Windows.h"

#include "Desktop.h"

#include <QHash>
#include <QImage>
#include <QMutex>
#include <QSet>
#include <appmodel.h>
#include <dwmapi.h>
#include <functional>
#include <knownfolders.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <vector>

namespace {

// The icon pipeline below (up to samePicture) is wintuck's AppIcons, copied:
// it was tuned there against real apps' icons, and the rail and Pocket
// should draw a window the same way.


// PKEY_AppUserModel_ID, spelled out so no GUID library is needed.
const PROPERTYKEY kAumid = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 5 };

// Bitmaps and icons are read here rather than by QImage::fromHBITMAP and
// fromHICON: those turned some icons (Revit's, an Explorer window's) upside
// down, and drop the alpha of a shell bitmap. Here a row's place is taken
// from the bitmap itself, and the alpha is kept.

// Straight (not premultiplied) ARGB rows into a premultiplied image, which is
// what Qt scales and draws without fringes.
QImage premultiplied(QImage straight)
{
    return straight.convertToFormat(QImage::Format_ARGB32_Premultiplied);
}

// A 32-bit DIB section as the shell hands it out: bottom-up unless its height
// says otherwise, and with straight alpha. Measured on every app icon at
// hand, the image factory's icons have colour above alpha at their edges,
// which premultiplied data can't; read as premultiplied they got light
// fringes. Edges that happen to be dark can't tell the two apart, so the
// shell's form is taken for all of them.
QImage fromDib(HBITMAP bmp)
{
    DIBSECTION ds{};
    if (GetObjectW(bmp, sizeof(ds), &ds) != sizeof(ds) || !ds.dsBm.bmBits || ds.dsBm.bmBitsPixel != 32) return {};
    const int w = ds.dsBm.bmWidth, h = ds.dsBm.bmHeight, stride = ds.dsBm.bmWidthBytes;
    const bool bottomUp = ds.dsBmih.biHeight > 0;
    QImage img(w, h, QImage::Format_ARGB32);
    const auto *bits = static_cast<const uchar *>(ds.dsBm.bmBits);
    for (int y = 0; y < h; ++y)
        memcpy(img.scanLine(y), bits + size_t(bottomUp ? h - 1 - y : y) * stride, size_t(w) * 4);
    return premultiplied(img);
}

// A bitmap's pixels as top-down 32-bit rows.
QImage readBitmap(HDC dc, HBITMAP bmp, int w, int h)
{
    BITMAPINFO bi{};
    bi.bmiHeader = { sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB };
    QImage img(w, h, QImage::Format_ARGB32);
    if (GetDIBits(dc, bmp, 0, UINT(h), img.bits(), &bi, DIB_RGB_COLORS) != h) return {};
    return img;
}

// An icon at its own size, read from its bitmaps rather than drawn, so no
// GDI scaling touches it. A 32-bit icon carries straight alpha; an older one
// takes its alpha from its mask (set where the icon is transparent). A
// monochrome icon's mask is twice its height: the mask, then the colour.
QImage fromIcon(HICON icon)
{
    ICONINFO ii{};
    if (!icon || !GetIconInfo(icon, &ii)) return {};
    BITMAP bm{};
    GetObjectW(ii.hbmColor ? ii.hbmColor : ii.hbmMask, sizeof(bm), &bm);
    const int w = bm.bmWidth, h = ii.hbmColor ? bm.bmHeight : bm.bmHeight / 2;
    QImage img;
    HDC dc = GetDC(nullptr);
    if (w > 0 && h > 0) {
        QImage mask = readBitmap(dc, ii.hbmMask, w, ii.hbmColor ? h : h * 2);
        img = ii.hbmColor ? readBitmap(dc, ii.hbmColor, w, h) : mask.copy(0, h, w, h);
        bool alpha = false;
        if (!img.isNull() && ii.hbmColor && bm.bmBitsPixel == 32) {
            for (int y = 0; y < h && !alpha; ++y) {
                const auto *row = reinterpret_cast<const QRgb *>(img.constScanLine(y));
                for (int x = 0; x < w && !alpha; ++x) alpha = qAlpha(row[x]) != 0;
            }
        }
        if (!img.isNull() && !alpha) {
            if (mask.isNull()) img = {};
            for (int y = 0; y < img.height(); ++y) {
                auto *row = reinterpret_cast<QRgb *>(img.scanLine(y));
                const auto *m = reinterpret_cast<const QRgb *>(mask.constScanLine(y));
                for (int x = 0; x < w; ++x) row[x] = (m[x] & 0xFFFFFF) ? 0 : (row[x] | 0xFF000000);
            }
        }
    }
    ReleaseDC(nullptr, dc);
    if (ii.hbmColor) DeleteObject(ii.hbmColor);
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    return img.isNull() ? img : premultiplied(img);
}

// To px square. Smaller goes by area averaging (Qt's smooth scaling when it
// shrinks), on premultiplied pixels so no edge picks up the colour of the
// transparent ones; a source that isn't square is centred.
QImage fit(const QImage &img, int px)
{
    if (img.isNull() || (img.width() == px && img.height() == px)) return img;
    QImage s = img.scaled(px, px, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (s.size() == QSize(px, px)) return s;
    QImage out(px, px, QImage::Format_ARGB32_Premultiplied);
    out.fill(Qt::transparent);
    const int x0 = (px - s.width()) / 2, y0 = (px - s.height()) / 2;
    for (int y = 0; y < s.height(); ++y)
        memcpy(out.scanLine(y0 + y) + x0 * 4, s.constScanLine(y), size_t(s.width()) * 4);
    return out;
}

QImage fromItem(IShellItem *item, int px)
{
    QImage img;
    IShellItemImageFactory *f = nullptr;
    if (SUCCEEDED(item->QueryInterface(IID_PPV_ARGS(&f)))) {
        HBITMAP bmp = nullptr;
        if (SUCCEEDED(f->GetImage({ px, px }, SIIGBF_ICONONLY, &bmp)) && bmp) {
            img = fromDib(bmp);
            DeleteObject(bmp);
        }
        f->Release();
    }
    return img;
}

// Of the sizes on offer, px itself, else the smallest bigger one (shrunk
// well), else the biggest. -1 for none.
int pickSize(const QList<int> &sizes, int px)
{
    int best = -1;
    for (int s : sizes) {
        if (s == px) return s;
        if (best < 0 || (s > px ? (best < px || s < best) : (best < px && s > best))) best = s;
    }
    return best;
}

QString itemString(IShellItem *item, const PROPERTYKEY &key)
{
    QString s;
    IShellItem2 *i2 = nullptr;
    if (SUCCEEDED(item->QueryInterface(IID_PPV_ARGS(&i2)))) {
        LPWSTR v = nullptr;
        if (SUCCEEDED(i2->GetString(key, &v)) && v) { s = QString::fromWCharArray(v); CoTaskMemFree(v); }
        i2->Release();
    }
    return s;
}

// A packaged app's icon as the taskbar draws it: its app list logo in the
// "targetsize-N_altform-unplated" form (no tile plate; the rail is dark, so
// not the lightunplated one), drawn by the app for N px. The shell's own
// image of the app is a rescale of some other size and comes out soft.
QImage fromPackage(IShellItem *item, int px)
{
    // System.AppUserModel.PackageInstallPath and System.Tile.SmallLogoPath.
    static const PROPERTYKEY kInstallPath = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 15 };
    static const PROPERTYKEY kSmallLogo = { { 0x86D40B4D, 0x9069, 0x443C, { 0x81, 0x9A, 0x2A, 0x54, 0x09, 0x0D, 0xCC, 0xEC } }, 2 };
    const QString root = itemString(item, kInstallPath), logo = itemString(item, kSmallLogo);
    if (root.isEmpty() || logo.isEmpty()) return {};
    const QString path = root + '\\' + logo;
    const int slash = path.lastIndexOf('\\'), dot = path.lastIndexOf('.');
    if (dot < slash) return {};
    const QString dir = path.left(slash + 1), base = path.mid(slash + 1, dot - slash - 1), ext = path.mid(dot);
    // "<base>.targetsize-N[_altform-unplated]<ext>"; plated ones only if the
    // app has no unplated set. Anything with other qualifiers (contrast, light)
    // isn't for a dark taskbar.
    QHash<int, QString> unplated, plated;
    WIN32_FIND_DATAW fd;
    const QString pattern = dir + base + ".targetsize-*" + ext;
    HANDLE fh = FindFirstFileW(reinterpret_cast<const wchar_t *>(pattern.utf16()), &fd);
    if (fh == INVALID_HANDLE_VALUE) return {};
    do {
        const QString name = QString::fromWCharArray(fd.cFileName);
        const QStringList q = name.mid(base.size() + 1, name.size() - base.size() - 1 - ext.size()).split('_');
        bool ok = false;
        const int n = q.value(0).mid(11).toInt(&ok);   // after "targetsize-"
        if (!ok || n <= 0) continue;
        if (q.size() == 1) plated.insert(n, name);
        else if (q.size() == 2 && q[1].compare("altform-unplated", Qt::CaseInsensitive) == 0) unplated.insert(n, name);
    } while (FindNextFileW(fh, &fd));
    FindClose(fh);
    const QHash<int, QString> &set = unplated.isEmpty() ? plated : unplated;
    const int n = pickSize(set.keys(), px);
    if (n < 0) return {};
    QImage img(dir + set.value(n));
    return img.isNull() ? img : premultiplied(img);
}

QImage fromAppId(const wchar_t *aumid, int px)
{
    QImage img;
    IShellItem *item = nullptr;
    if (aumid && *aumid && SUCCEEDED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, aumid, IID_PPV_ARGS(&item)))) {
        img = fromPackage(item, px);
        if (img.isNull()) img = fromItem(item, px);
        item->Release();
    }
    return img;
}

// Installed web apps, Electron apps and packaged apps' frame windows
// (ApplicationFrameHost) name their app on the window; the Apps folder has
// its icon, sized by the shell for exactly px. An id the Apps folder doesn't
// know (a browser profile without a shortcut) fails here and falls through.
QImage fromWindowAppId(HWND h, int px)
{
    QImage img;
    IPropertyStore *ps = nullptr;
    if (FAILED(SHGetPropertyStoreForWindow(h, IID_PPV_ARGS(&ps)))) return img;
    PROPVARIANT v;
    PropVariantInit(&v);
    if (SUCCEEDED(ps->GetValue(kAumid, &v)) && v.vt == VT_LPWSTR) img = fromAppId(v.pwszVal, px);
    PropVariantClear(&v);
    ps->Release();
    return img;
}

struct Process {
    QString path;
    QString appId;   // a packaged process's app (Teams, Terminal, Store apps)
};

Process processOf(HWND h)
{
    Process p;
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!ph) return p;
    wchar_t buf[MAX_PATH * 2];
    DWORD n = DWORD(std::size(buf));
    if (QueryFullProcessImageNameW(ph, 0, buf, &n)) p.path = QString::fromWCharArray(buf, int(n));
    UINT32 len = UINT32(std::size(buf));
    if (GetApplicationUserModelId(ph, &len, buf) == ERROR_SUCCESS) p.appId = QString::fromWCharArray(buf);
    CloseHandle(ph);
    return p;
}

QImage fromFile(const QString &path, int px)
{
    QImage img;
    IShellItem *item = nullptr;
    if (!path.isEmpty() && SUCCEEDED(SHCreateItemFromParsingName(reinterpret_cast<const wchar_t *>(path.utf16()), nullptr, IID_PPV_ARGS(&item)))) {
        img = fromItem(item, px);
        item->Release();
    }
    return img;
}

// An icon group in a program file, at the size of its own that suits px
// best (pickSize), unscaled.
QImage fromResource(const wchar_t *module, const wchar_t *res, int px)
{
#pragma pack(push, 2)
    struct Entry { BYTE w, h, colors, reserved; WORD planes, bits; DWORD bytes; WORD id; };
    struct Dir { WORD reserved, type, count; Entry e[1]; };
#pragma pack(pop)
    HMODULE m = LoadLibraryExW(module, nullptr, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_AS_IMAGE_RESOURCE);
    if (!m) return {};
    QImage img;
    HRSRC gr = FindResourceW(m, res, RT_GROUP_ICON);
    const auto *dir = gr ? static_cast<const Dir *>(LockResource(LoadResource(m, gr))) : nullptr;
    if (dir && SizeofResource(m, gr) >= 6 + dir->count * sizeof(Entry)) {
        // Square images only, the deepest colour at each size.
        QHash<int, const Entry *> bySize;
        for (int i = 0; i < dir->count; ++i) {
            const Entry &e = dir->e[i];
            const int s = e.w ? e.w : 256;
            if ((e.h ? e.h : 256) != s) continue;
            if (!bySize.contains(s) || bySize[s]->bits < e.bits) bySize.insert(s, &e);
        }
        const int s = pickSize(bySize.keys(), px);
        HRSRC ir = s > 0 ? FindResourceW(m, MAKEINTRESOURCEW(bySize[s]->id), RT_ICON) : nullptr;
        if (const auto *bits = ir ? static_cast<BYTE *>(LockResource(LoadResource(m, ir))) : nullptr) {
            HICON ic = CreateIconFromResourceEx(const_cast<BYTE *>(bits), SizeofResource(m, ir), TRUE, 0x00030000, s, s, LR_DEFAULTCOLOR);
            if (ic) { img = fromIcon(ic); DestroyIcon(ic); }
        }
    }
    FreeLibrary(m);
    return img;
}

// An icon drawn by DrawIconEx at px, premultiplied. Null for an icon without
// alpha, which DrawIconEx leaves at alpha 0.
QImage drawIcon(HICON icon, int px)
{
    BITMAPINFO bi{};
    bi.bmiHeader = { sizeof(BITMAPINFOHEADER), px, -px, 1, 32, BI_RGB };
    void *bits = nullptr;
    HDC dc = CreateCompatibleDC(nullptr);
    HBITMAP bmp = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    QImage img;
    if (bmp) {
        HGDIOBJ old = SelectObject(dc, bmp);
        DrawIconEx(dc, 0, 0, icon, px, px, 0, nullptr, DI_NORMAL);
        GdiFlush();
        img = QImage(static_cast<const uchar *>(bits), px, px, px * 4, QImage::Format_ARGB32_Premultiplied).copy();
        SelectObject(dc, old);
        DeleteObject(bmp);
    }
    DeleteDC(dc);
    bool alpha = false;
    for (int y = 0; y < img.height() && !alpha; ++y) {
        const auto *row = reinterpret_cast<const QRgb *>(img.constScanLine(y));
        for (int x = 0; x < px && !alpha; ++x) alpha = qAlpha(row[x]) != 0;
    }
    return alpha ? img : QImage();
}

// A window's icon, as found again in the program file it was loaded from
// (where there it can be had at the size wanted), or else as it is.
QImage fromWindowIcon(HICON icon, int px)
{
    ICONINFOEXW ii{ sizeof(ii) };
    if (!GetIconInfoExW(icon, &ii)) return {};
    if (ii.hbmColor) DeleteObject(ii.hbmColor);
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    QImage img;
    if (ii.szModName[0]) img = fromResource(ii.szModName, ii.wResID ? MAKEINTRESOURCEW(ii.wResID) : ii.szResName, px);
    if (!img.isNull()) return img;
    img = fromIcon(icon);
    if (img.isNull() || img.width() == px) return img;
    // Not from a file, but an icon can still carry other sizes of itself
    // (the shell's folder icons do), which DrawIconEx picks from. Where it
    // has none it stretches pixel by pixel instead, adding no colour of its
    // own: then the area average of the one image is the better picture.
    const QImage native = drawIcon(icon, img.width()), drawn = drawIcon(icon, px);
    if (native.isNull() || drawn.isNull()) return img;
    QSet<QRgb> colours;
    for (int y = 0; y < native.height(); ++y) {
        const auto *row = reinterpret_cast<const QRgb *>(native.constScanLine(y));
        for (int x = 0; x < native.width(); ++x) colours.insert(row[x]);
    }
    for (int y = 0; y < px; ++y) {
        const auto *row = reinterpret_cast<const QRgb *>(drawn.constScanLine(y));
        for (int x = 0; x < px; ++x)
            if (!colours.contains(row[x])) return drawn;
    }
    return img;
}

// The icon the window sets: of the ones it has (big, small, its class's),
// the smallest that is still at least px, or else the biggest. Borrowed from
// the window: not ours to destroy.
QImage windowIcon(HWND h, int px)
{
    HICON icons[4] = {};
    DWORD_PTR r = 0;
    if (SendMessageTimeoutW(h, WM_GETICON, ICON_BIG, 0, SMTO_ABORTIFHUNG, 100, &r)) icons[0] = HICON(r);
    r = 0;
    if (SendMessageTimeoutW(h, WM_GETICON, ICON_SMALL2, 0, SMTO_ABORTIFHUNG, 100, &r)) icons[1] = HICON(r);
    icons[2] = HICON(GetClassLongPtrW(h, GCLP_HICON));
    icons[3] = HICON(GetClassLongPtrW(h, GCLP_HICONSM));
    QList<QImage> found;
    QList<int> sizes;
    for (int i = 0; i < 4; ++i) {
        bool seen = false;
        for (int j = 0; j < i; ++j) seen = seen || icons[j] == icons[i];
        QImage img = icons[i] && !seen ? fromWindowIcon(icons[i], px) : QImage();
        if (img.isNull()) continue;
        found.append(img);
        sizes.append(img.width());
    }
    const int s = pickSize(sizes, px);
    return s < 0 ? QImage() : found[sizes.indexOf(s)];
}

// Whether two icons are the same picture, compared small so that two
// renderings of one icon (one sized by the app, one by the shell) still match.
bool samePicture(const QImage &a, const QImage &b)
{
    const QImage x = a.scaled(16, 16, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    const QImage y = b.scaled(16, 16, Qt::IgnoreAspectRatio, Qt::SmoothTransformation);
    qint64 diff = 0;
    for (int r = 0; r < 16; ++r) {
        const auto *p = reinterpret_cast<const QRgb *>(x.constScanLine(r));
        const auto *q = reinterpret_cast<const QRgb *>(y.constScanLine(r));
        for (int c = 0; c < 16; ++c)
            diff += qAbs(qRed(p[c]) - qRed(q[c])) + qAbs(qGreen(p[c]) - qGreen(q[c]))
                  + qAbs(qBlue(p[c]) - qBlue(q[c])) + qAbs(qAlpha(p[c]) - qAlpha(q[c]));
    }
    return diff < 16 * 16 * 4 * 12;
}


// Shell surfaces that look like ordinary top-level windows (wintuck's list).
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

// Names never change while Pocket runs, and asking the Apps folder or
// reading a version resource costs far more than the rest of a listing, so
// each AppUserModelID and each program file is asked once. Keyed "id:" or
// "exe:".
QMutex g_namesLock;
QHash<QString, QString> g_names;

QString cachedName(const QString &key, const std::function<QString()> &read)
{
    {
        QMutexLocker lock(&g_namesLock);
        auto it = g_names.constFind(key);
        if (it != g_names.cend()) return *it;
    }
    const QString name = read();
    QMutexLocker lock(&g_namesLock);
    g_names.insert(key, name);
    return name;
}

// The Apps folder's name for an app ("File Explorer", "Terminal", an
// installed web app's own name); empty for an id it doesn't know.
QString appIdName(const QString &aumid)
{
    if (aumid.isEmpty()) return {};
    return cachedName(QStringLiteral("id:") + aumid, [&] {
        QString name;
        IShellItem *item = nullptr;
        if (SUCCEEDED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, reinterpret_cast<const wchar_t *>(aumid.utf16()),
                                                IID_PPV_ARGS(&item)))) {
            LPWSTR s = nullptr;
            if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &s)) && s) {
                name = QString::fromWCharArray(s);
                CoTaskMemFree(s);
            }
            item->Release();
        }
        // The Apps folder answers an unknown id with the id itself.
        return name == aumid ? QString() : name;
    });
}

QString exeName(const QString &path)
{
    if (path.isEmpty()) return {};
    return cachedName(QStringLiteral("exe:") + path.toLower(), [&] {
        QString name = fileDescription(reinterpret_cast<const wchar_t *>(path.utf16()));
        if (name.isEmpty()) {
            name = path.mid(path.lastIndexOf(QLatin1Char('\\')) + 1);
            if (name.endsWith(QLatin1String(".exe"), Qt::CaseInsensitive)) name.chop(4);
        }
        return name;
    });
}

QString windowAppId(HWND h)
{
    QString id;
    IPropertyStore *ps = nullptr;
    if (FAILED(SHGetPropertyStoreForWindow(h, IID_PPV_ARGS(&ps)))) return id;
    PROPVARIANT v;
    PropVariantInit(&v);
    if (SUCCEEDED(ps->GetValue(kAumid, &v)) && v.vt == VT_LPWSTR && v.pwszVal) id = QString::fromWCharArray(v.pwszVal);
    PropVariantClear(&v);
    ps->Release();
    return id;
}

struct Proc { QString path, appId; };

Proc procOf(DWORD pid)
{
    Proc p;
    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!ph) return p;
    wchar_t buf[MAX_PATH * 2];
    DWORD n = DWORD(std::size(buf));
    if (QueryFullProcessImageNameW(ph, 0, buf, &n)) p.path = QString::fromWCharArray(buf, int(n));
    UINT32 len = UINT32(std::size(buf));
    if (GetApplicationUserModelId(ph, &len, buf) == ERROR_SUCCESS) p.appId = QString::fromWCharArray(buf);
    CloseHandle(ph);
    return p;
}

// A packaged app's window is a frame owned by ApplicationFrameHost with the
// app's own window inside it, in the app's process. A suspended app's window
// can leave its frame; then 0.
DWORD hostedProcess(HWND frame, DWORD framePid)
{
    struct Ctx { DWORD frame, found; } ctx{ framePid, 0 };
    EnumChildWindows(frame, [](HWND ch, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        DWORD pid = 0;
        GetWindowThreadProcessId(ch, &pid);
        if (pid && pid != c->frame) { c->found = pid; return FALSE; }
        return TRUE;
    }, LPARAM(&ctx));
    return ctx.found;
}

// COM for the shell calls, set up for the calling thread if nobody has yet
// and torn down again after; on a thread that already has it (Qt's GUI
// thread) this changes nothing.
struct ComScope {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    ~ComScope() { if (SUCCEEDED(hr)) CoUninitialize(); }
};

} // namespace

QString windowHex(HWND h)
{
    return QString::number(quintptr(h), 16);
}

HWND windowFromHex(const QString &hex)
{
    bool ok = false;
    const auto v = hex.toULongLong(&ok, 16);
    return ok ? HWND(quintptr(v)) : nullptr;
}

QList<Item> openWindows()
{
    std::vector<HWND> all;
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        reinterpret_cast<std::vector<HWND> *>(lp)->push_back(h);
        return TRUE;
    }, LPARAM(&all));

    ComScope com;
    QList<Item> out;
    QHash<DWORD, Proc> procs;          // asked once per process, not per window
    const DWORD self = GetCurrentProcessId();
    for (HWND h : all) {
        if (!IsWindowVisible(h)) continue;
        const LONG st = GetWindowLongW(h, GWL_STYLE), ex = GetWindowLongW(h, GWL_EXSTYLE);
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
        DWORD cloaked = 0;
        if (SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) continue;
        RECT r;
        if (!IsIconic(h) && (!GetWindowRect(h, &r) || r.right - r.left < 8 || r.bottom - r.top < 8)) continue;
        wchar_t title[512];
        const int tn = GetWindowTextW(h, title, 512);
        const QString text = QString::fromWCharArray(title, tn).trimmed();
        if (text.isEmpty()) continue;

        // The app's name, best first: the id the window gives itself (web
        // apps, Explorer, packaged frames), the package of the process, the
        // program's description. A frame window's process is the frame host,
        // so the app's own process stands in for it.
        DWORD appPid = pid;
        if (wcscmp(cls, L"ApplicationFrameWindow") == 0)
            if (DWORD hosted = hostedProcess(h, pid)) appPid = hosted;
        auto pit = procs.find(appPid);
        if (pit == procs.end()) pit = procs.insert(appPid, procOf(appPid));
        QString app = appIdName(windowAppId(h));
        if (app.isEmpty()) app = appIdName(pit->appId);
        if (app.isEmpty() && appPid == pid) app = exeName(pit->path);
        if (app.isEmpty()) app = text;   // a frame whose app has left it: its title is the app's name

        const QString hex = windowHex(h);
        Item it;
        it.kind = ItemKind::Window;
        it.key = QStringLiteral("window:") + hex;
        it.title = text;
        it.subtitle = app;
        it.icon = QStringLiteral("image://pocket-windowicon/") + hex;
        it.target = hex;
        it.data.insert(QStringLiteral("app"), app);
        it.data.insert(QStringLiteral("pid"), int(appPid));
        out.append(it);
    }
    return out;
}

bool switchToWindow(HWND h)
{
    if (!h || !IsWindow(h)) return false;
    // A hung window would hold us up in ShowWindow; the asynchronous form
    // restores it whenever it gets round to it.
    if (IsIconic(h) && IsHungAppWindow(h)) ShowWindowAsync(h, SW_RESTORE);
    return Desktop::takeFocus(h);
}

bool closeWindow(HWND h)
{
    if (!h || !IsWindow(h)) return false;
    return PostMessageW(h, WM_CLOSE, 0, 0);
}

WindowIcons::WindowIcons()
    : QQuickImageProvider(QQuickImageProvider::Image, QQmlImageProviderBase::ForceAsynchronousImageLoading)
{
}

QImage WindowIcons::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    HWND h = windowFromHex(id.section(QLatin1Char('/'), 0, 0));
    const int px = requestedSize.width() > 0 ? requestedSize.width() : 32;
    QImage img;
    if (h && IsWindow(h)) {
        // Qt's image loader threads are pooled: COM is set up once per
        // thread and left in place, not set up and torn down per icon.
        thread_local const HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        Q_UNUSED(co);
        // What the taskbar shows: the app the window names, the package the
        // process belongs to, the window's own icon, the program's. A window
        // icon that has no image of exactly px and is only the program's icon
        // again comes from the program file instead, which the shell draws
        // for px. A packaged app's frame window takes the package of the app
        // inside it.
        img = fromWindowAppId(h, px);
        if (img.isNull()) {
            Process p = processOf(h);
            wchar_t cls[256];
            if (p.appId.isEmpty() && GetClassNameW(h, cls, 256) && wcscmp(cls, L"ApplicationFrameWindow") == 0) {
                DWORD pid = 0;
                GetWindowThreadProcessId(h, &pid);
                if (DWORD hosted = hostedProcess(h, pid)) p.appId = procOf(hosted).appId;
            }
            if (!p.appId.isEmpty()) img = fromAppId(reinterpret_cast<const wchar_t *>(p.appId.utf16()), px);
            if (img.isNull()) {
                QImage own = windowIcon(h, px);
                if (own.width() == px) img = own;
                else if (!own.isNull()) {
                    const QImage file = fromFile(p.path, own.width());
                    if (file.isNull() || !samePicture(own, file)) img = own;
                }
            }
            if (img.isNull()) img = fromFile(p.path, px);
        }
    }
    img = fit(img, px);
    if (size) *size = img.size();
    return img;
}
