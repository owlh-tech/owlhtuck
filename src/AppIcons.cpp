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

QImage fromItem(IShellItem *item, int px)
{
    QImage img;
    IShellItemImageFactory *f = nullptr;
    if (SUCCEEDED(item->QueryInterface(IID_PPV_ARGS(&f)))) {
        HBITMAP bmp = nullptr;
        if (SUCCEEDED(f->GetImage({ px, px }, SIIGBF_ICONONLY, &bmp)) && bmp) {
            img = QImage::fromHBITMAP(bmp);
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

QImage fromWindow(HWND h)
{
    DWORD_PTR r = 0;
    HICON icon = nullptr;
    if (SendMessageTimeoutW(h, WM_GETICON, ICON_BIG, 0, SMTO_ABORTIFHUNG, 100, &r) && r) icon = HICON(r);
    if (!icon) icon = HICON(GetClassLongPtrW(h, GCLP_HICON));
    // Borrowed from the window: not ours to destroy.
    return icon ? QImage::fromHICON(icon) : QImage();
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
        if (img.isNull()) img = fromWindow(h);
        if (img.isNull()) img = fromExe(h, px);
        if (SUCCEEDED(co)) CoUninitialize();
    }
    if (!img.isNull() && img.width() != px)
        img = img.scaled(px, px, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    if (size) *size = img.size();
    return img;
}
