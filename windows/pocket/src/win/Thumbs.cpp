#include "Thumbs.h"

#include <QDir>
#include <QRunnable>
#include <QThread>
#include <QUrl>
#include <atomic>
#include <shlobj.h>
#include <shobjidl.h>

namespace {

constexpr int kDefaultPx = 256;

// Pool threads are kept and reused: COM is set up once per thread, in the
// apartment the shell's thumbnail providers expect, and torn down when the
// pool lets the thread go.
struct ComThread
{
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    ~ComThread()
    {
        if (SUCCEEDED(hr)) CoUninitialize();
    }
};

void ensureCom()
{
    thread_local ComThread com;
    Q_UNUSED(com);
}

class ThumbResponse : public QQuickImageResponse, public QRunnable
{
public:
    ThumbResponse(const QString &path, const QSize &size) : m_path(path), m_size(size) { setAutoDelete(false); }

    void run() override
    {
        // The engine waits for finished() even after cancel(), and deletes
        // the response only then, so this object outlives the work.
        if (!m_cancelled) {
            ensureCom();
            m_image = Thumbs::load(m_path, m_size);
        }
        emit finished();
    }

    QQuickTextureFactory *textureFactory() const override
    {
        return QQuickTextureFactory::textureFactoryForImage(m_image);
    }

    QString errorString() const override
    {
        return m_image.isNull() && !m_cancelled ? QStringLiteral("no thumbnail for %1").arg(m_path) : QString();
    }

    void cancel() override { m_cancelled = true; }

private:
    QString m_path;
    QSize m_size;
    QImage m_image;
    std::atomic_bool m_cancelled = false;
};

QImage shellImage(IShellItemImageFactory *f, int px, SIIGBF flags)
{
    HBITMAP bmp = nullptr;
    if (FAILED(f->GetImage({ px, px }, flags, &bmp)) || !bmp) return {};
    QImage img = Thumbs::fromBitmap(bmp);
    DeleteObject(bmp);
    return img;
}

} // namespace

Thumbs::Thumbs()
{
    // A few at once: thumbnail providers read whole files (a photo, a PDF's
    // first page) and more threads only fight over the disk.
    m_pool.setMaxThreadCount(qBound(2, QThread::idealThreadCount() / 2, 4));
}

Thumbs::~Thumbs()
{
    m_pool.waitForDone();
}

QString Thumbs::pathOf(const QString &id)
{
    return QDir::toNativeSeparators(QUrl::fromPercentEncoding(id.toUtf8()));
}

QQuickImageResponse *Thumbs::requestImageResponse(const QString &id, const QSize &requestedSize)
{
    auto *r = new ThumbResponse(pathOf(id), requestedSize);
    m_pool.start(r);
    return r;
}

QImage Thumbs::fromBitmap(HBITMAP bmp)
{
    // GetDIBits into explicitly top-down 32-bit rows, rather than reading a
    // DIB section's bits: GetObject reports a top-down section's height as
    // positive, so its own orientation cannot be told from it, while GDI
    // converts either kind correctly. A 32-bit source keeps its alpha byte.
    BITMAP bm{};
    if (!bmp || !GetObjectW(bmp, sizeof(bm), &bm) || bm.bmWidth <= 0 || bm.bmHeight <= 0) return {};
    BITMAPINFO bi{};
    bi.bmiHeader = { sizeof(BITMAPINFOHEADER), bm.bmWidth, -bm.bmHeight, 1, 32, BI_RGB };
    QImage img(bm.bmWidth, bm.bmHeight, QImage::Format_ARGB32);
    HDC dc = GetDC(nullptr);
    const int rows = GetDIBits(dc, bmp, 0, UINT(bm.bmHeight), img.bits(), &bi, DIB_RGB_COLORS);
    ReleaseDC(nullptr, dc);
    if (rows != bm.bmHeight) return {};

    // Photos and most document thumbnails come as 32-bit bitmaps whose alpha
    // byte is simply unused (zero): read as alpha they would be invisible.
    // When there is alpha, any colour above its alpha proves straight
    // (unpremultiplied) data, which is what the shell's icons are; without
    // such a pixel the data is already premultiplied.
    auto any = [&img](auto test) {
        for (int y = 0; y < img.height(); ++y) {
            const auto *row = reinterpret_cast<const QRgb *>(img.constScanLine(y));
            for (int x = 0; x < img.width(); ++x)
                if (test(row[x])) return true;
        }
        return false;
    };
    const bool anyAlpha = any([](QRgb p) { return qAlpha(p) != 0; });
    const bool straight = anyAlpha && any([](QRgb p) {
        const int a = qAlpha(p);
        return qRed(p) > a || qGreen(p) > a || qBlue(p) > a;
    });
    if (!anyAlpha) {
        img.reinterpretAsFormat(QImage::Format_RGB32);
        return img.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    }
    if (straight) return img.convertToFormat(QImage::Format_ARGB32_Premultiplied);
    img.reinterpretAsFormat(QImage::Format_ARGB32_Premultiplied);
    return img;
}

QImage Thumbs::load(const QString &path, const QSize &size)
{
    if (path.isEmpty()) return {};
    // The box the picture must fit. One side given: a square of it.
    int w = size.width(), h = size.height();
    if (w <= 0 && h <= 0) w = h = kDefaultPx;
    else if (w <= 0) w = h;
    else if (h <= 0) h = w;
    const int px = qMax(w, h);

    IShellItem *item = nullptr;
    const QString native = QDir::toNativeSeparators(path);
    if (FAILED(SHCreateItemFromParsingName(reinterpret_cast<LPCWSTR>(native.utf16()), nullptr, IID_PPV_ARGS(&item))))
        return {};
    QImage img;
    IShellItemImageFactory *f = nullptr;
    if (SUCCEEDED(item->QueryInterface(IID_PPV_ARGS(&f)))) {
        // A real thumbnail first; failing that, whatever the shell has at
        // this size or bigger (it may still be a thumbnail from the cache, or
        // the icon); and the plain icon last.
        img = shellImage(f, px, SIIGBF_THUMBNAILONLY);
        if (img.isNull()) img = shellImage(f, px, SIIGBF_BIGGERSIZEOK);
        if (img.isNull()) img = shellImage(f, px, SIIGBF_ICONONLY);
        f->Release();
    }
    item->Release();
    if (!img.isNull() && (img.width() > w || img.height() > h))
        img = img.scaled(w, h, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    return img;
}
