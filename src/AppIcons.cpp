#include "AppIcons.h"
#include "Windows.h"

#include <QImage>
#include <knownfolders.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>

namespace {

// PKEY_AppUserModel_ID, spelled out so no GUID library is needed.
const PROPERTYKEY kAumid = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 5 };

// Bitmaps and icons are read here rather than by QImage::fromHBITMAP and
// fromHICON: those turned some icons (Revit's, an Explorer window's) upside
// down, and drop the alpha of a shell bitmap. Here a row's place is taken
// from the bitmap itself, and the alpha is kept.

// A 32-bit DIB section as the shell hands it out: premultiplied, bottom-up
// unless its height says otherwise.
QImage fromDib(HBITMAP bmp)
{
    DIBSECTION ds{};
    if (GetObjectW(bmp, sizeof(ds), &ds) != sizeof(ds) || !ds.dsBm.bmBits || ds.dsBm.bmBitsPixel != 32) return {};
    const int w = ds.dsBm.bmWidth, h = ds.dsBm.bmHeight, stride = ds.dsBm.bmWidthBytes;
    const bool bottomUp = ds.dsBmih.biHeight > 0;
    QImage img(w, h, QImage::Format_ARGB32_Premultiplied);
    const auto *bits = static_cast<const uchar *>(ds.dsBm.bmBits);
    for (int y = 0; y < h; ++y)
        memcpy(img.scanLine(y), bits + size_t(bottomUp ? h - 1 - y : y) * stride, size_t(w) * 4);
    return img;
}

// An icon drawn at px into a top-down DIB, so its first row is its top.
QImage fromIcon(HICON icon, int px)
{
    BITMAPINFO bi{};
    bi.bmiHeader = { sizeof(BITMAPINFOHEADER), px, -px, 1, 32, BI_RGB };
    void *bits = nullptr;
    HDC dc = CreateCompatibleDC(nullptr);
    HBITMAP bmp = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bmp) { DeleteDC(dc); return {}; }
    HGDIOBJ old = SelectObject(dc, bmp);
    DrawIconEx(dc, 0, 0, icon, px, px, 0, nullptr, DI_NORMAL);
    GdiFlush();
    QImage img = QImage(static_cast<const uchar *>(bits), px, px, px * 4, QImage::Format_ARGB32_Premultiplied).copy();
    // An icon without an alpha channel draws alpha 0 everywhere: its mask
    // (black where the icon is) decides instead.
    bool alpha = false;
    for (int y = 0; y < px && !alpha; ++y) {
        const auto *row = reinterpret_cast<const QRgb *>(img.constScanLine(y));
        for (int x = 0; x < px && !alpha; ++x) alpha = qAlpha(row[x]) != 0;
    }
    if (!alpha) {
        memset(bits, 0, size_t(px) * px * 4);
        DrawIconEx(dc, 0, 0, icon, px, px, 0, nullptr, DI_MASK);
        GdiFlush();
        const auto *mask = static_cast<const QRgb *>(bits);
        for (int y = 0; y < px; ++y) {
            auto *row = reinterpret_cast<QRgb *>(img.scanLine(y));
            for (int x = 0; x < px; ++x)
                row[x] = (mask[y * px + x] & 0xFFFFFF) ? 0 : (row[x] | 0xFF000000);
        }
    }
    SelectObject(dc, old);
    DeleteObject(bmp);
    DeleteDC(dc);
    return img;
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

// Packaged apps (their frame window has no icon of its own) and installed web
// apps carry an AppUserModelID; the Apps folder has the icon for it.
QImage fromAumid(HWND h, int px)
{
    QImage img;
    IPropertyStore *ps = nullptr;
    if (FAILED(SHGetPropertyStoreForWindow(h, IID_PPV_ARGS(&ps)))) return img;
    PROPVARIANT v;
    PropVariantInit(&v);
    if (SUCCEEDED(ps->GetValue(kAumid, &v)) && v.vt == VT_LPWSTR && v.pwszVal && *v.pwszVal) {
        IShellItem *item = nullptr;
        if (SUCCEEDED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, v.pwszVal, IID_PPV_ARGS(&item)))) {
            img = fromItem(item, px);
            item->Release();
        }
    }
    PropVariantClear(&v);
    ps->Release();
    return img;
}

QImage fromWindow(HWND h, int px)
{
    DWORD_PTR r = 0;
    HICON icon = nullptr;
    if (SendMessageTimeoutW(h, WM_GETICON, ICON_BIG, 0, SMTO_ABORTIFHUNG, 100, &r) && r) icon = HICON(r);
    if (!icon) icon = HICON(GetClassLongPtrW(h, GCLP_HICON));
    // Borrowed from the window: not ours to destroy.
    return icon ? fromIcon(icon, px) : QImage();
}

QImage fromExe(HWND h, int px)
{
    DWORD pid = 0;
    GetWindowThreadProcessId(h, &pid);
    HANDLE ph = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!ph) return {};
    wchar_t path[MAX_PATH * 2];
    DWORD n = DWORD(std::size(path));
    bool ok = QueryFullProcessImageNameW(ph, 0, path, &n);
    CloseHandle(ph);
    if (!ok) return {};
    QImage img;
    IShellItem *item = nullptr;
    if (SUCCEEDED(SHCreateItemFromParsingName(path, nullptr, IID_PPV_ARGS(&item)))) {
        img = fromItem(item, px);
        item->Release();
    }
    return img;
}

} // namespace

QImage AppIcons::requestImage(const QString &id, QSize *size, const QSize &requested)
{
    HWND h = Windows::fromHex(id.section('/', 0, 0));
    int px = requested.width() > 0 ? requested.width() : 32;
    QImage img;
    if (h && IsWindow(h)) {
        HRESULT co = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        img = fromAumid(h, px);
        if (img.isNull()) img = fromWindow(h, px);
        if (img.isNull()) img = fromExe(h, px);
        if (SUCCEEDED(co)) CoUninitialize();
    }
    if (!img.isNull() && img.width() != px)
        img = img.scaled(px, px, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (size) *size = img.size();
    return img;
}
