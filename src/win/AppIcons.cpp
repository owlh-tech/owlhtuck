#include "AppIcons.h"

#include <QCache>
#include <QHash>
#include <QMutex>
#include <QQmlEngine>
#include <QRunnable>
#include <QThreadPool>
#include <QUrl>
#include <atomic>
#include <memory>
#include <windows.h>
#include <knownfolders.h>
#include <shlobj.h>
#include <shobjidl.h>

namespace pocket {

namespace {

// Bitmaps are read here rather than by QImage::fromHBITMAP: in wintuck that
// turned some icons upside down and dropped the alpha of a shell bitmap. Here
// a row's place is taken from the bitmap itself, and the alpha is kept.

// Straight (not premultiplied) ARGB rows into a premultiplied image, which is
// what Qt scales and draws without fringes.
QImage premultiplied(const QImage &straight)
{
    return straight.convertToFormat(QImage::Format_ARGB32_Premultiplied);
}

// A 32-bit DIB section as the shell hands it out: bottom-up unless its height
// says otherwise, and with straight alpha. Measured in wintuck on every app
// icon at hand, the image factory's icons have colour above alpha at their
// edges, which premultiplied data can't; read as premultiplied they got light
// fringes.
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

// The shell's icon of an item, drawn by the shell for px: for a classic app
// or a file, the icon resource's own image of that size where it has one.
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
// "targetsize-N_altform-unplated" form (no tile plate and no padding around
// it; Pocket is dark, so not the lightunplated one), drawn by the app for N
// px. The shell's own image of the app is a rescale of some other size, often
// on its coloured plate, and comes out soft.
QImage fromPackage(IShellItem *item, int px)
{
    // System.AppUserModel.PackageInstallPath and System.Tile.SmallLogoPath.
    static const PROPERTYKEY kInstallPath = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 15 };
    static const PROPERTYKEY kSmallLogo = { { 0x86D40B4D, 0x9069, 0x443C, { 0x81, 0x9A, 0x2A, 0x54, 0x09, 0x0D, 0xCC, 0xEC } }, 2 };
    const QString root = itemString(item, kInstallPath), logo = itemString(item, kSmallLogo);
    if (root.isEmpty() || logo.isEmpty()) return {};
    const QString path = root + u'\\' + logo;
    const int slash = path.lastIndexOf(u'\\'), dot = path.lastIndexOf(u'.');
    if (dot < slash) return {};
    const QString dir = path.left(slash + 1), base = path.mid(slash + 1, dot - slash - 1), ext = path.mid(dot);
    // "<base>.targetsize-N[_altform-unplated]<ext>"; plated ones only if the
    // app has no unplated set. Anything with other qualifiers (contrast,
    // light) isn't for a dark surface.
    QHash<int, QString> unplated, plated;
    WIN32_FIND_DATAW fd;
    const QString pattern = dir + base + QStringLiteral(".targetsize-*") + ext;
    HANDLE fh = FindFirstFileW(reinterpret_cast<const wchar_t *>(pattern.utf16()), &fd);
    if (fh == INVALID_HANDLE_VALUE) return {};
    do {
        const QString name = QString::fromWCharArray(fd.cFileName);
        const QStringList q = name.mid(base.size() + 1, name.size() - base.size() - 1 - ext.size()).split(u'_');
        bool ok = false;
        const int n = q.value(0).mid(11).toInt(&ok);   // after "targetsize-"
        if (!ok || n <= 0) continue;
        if (q.size() == 1) plated.insert(n, name);
        else if (q.size() == 2 && q[1].compare(QStringLiteral("altform-unplated"), Qt::CaseInsensitive) == 0) unplated.insert(n, name);
    } while (FindNextFileW(fh, &fd));
    FindClose(fh);
    const QHash<int, QString> &set = unplated.isEmpty() ? plated : unplated;
    const int n = pickSize(set.keys(), px);
    if (n < 0) return {};
    QImage img(dir + set.value(n));
    return img.isNull() ? img : premultiplied(img);
}

// COM once per thread for the thread's lifetime, released when the thread
// ends (the pool lets idle threads go).
struct ComThread
{
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    ~ComThread() { if (SUCCEEDED(hr)) CoUninitialize(); }
};

void ensureCom()
{
    thread_local ComThread com;
    Q_UNUSED(com);
}

// Decoded icons, shared by both providers. Small icons are a few KB, so
// this holds every app at a couple of sizes with room to spare.
struct Cache
{
    QMutex lock;
    QCache<QString, QImage> images{ 48 * 1024 * 1024 };
};

Cache &cache()
{
    static Cache c;
    return c;
}

QThreadPool &pool()
{
    // Shell icon extraction mostly waits on the disk; a few at a time keeps
    // a page of rows quick without crowding the machine.
    static QThreadPool *p = [] {
        auto *tp = new QThreadPool;
        tp->setMaxThreadCount(4);
        tp->setObjectName(QStringLiteral("pocket icons"));
        return tp;
    }();
    return *p;
}

class Response : public QQuickImageResponse
{
public:
    QQuickTextureFactory *textureFactory() const override
    {
        return m_image.isNull() ? nullptr : QQuickTextureFactory::textureFactoryForImage(m_image);
    }
    QString errorString() const override { return m_image.isNull() ? QStringLiteral("no icon") : QString(); }
    void cancel() override { m_canceled->store(true); }

    void done(const QImage &img)
    {
        m_image = img;
        emit finished();
    }

    std::shared_ptr<std::atomic<bool>> m_canceled = std::make_shared<std::atomic<bool>>(false);

private:
    QImage m_image;
};

class Job : public QObject, public QRunnable
{
    Q_OBJECT

public:
    Job(AppIcons::Kind kind, const QString &name, int px, const QString &key, std::shared_ptr<std::atomic<bool>> canceled)
        : m_kind(kind), m_name(name), m_px(px), m_key(key), m_canceled(std::move(canceled)) {}

    void run() override
    {
        QImage img;
        if (!m_canceled->load()) {
            img = m_kind == AppIcons::App ? AppIcons::appIcon(m_name, m_px) : AppIcons::fileIcon(m_name, m_px);
            if (!img.isNull()) {
                QMutexLocker l(&cache().lock);
                cache().images.insert(m_key, new QImage(img), int(qMin<qsizetype>(img.sizeInBytes(), 1 << 30)));
            }
        }
        emit ready(img);
    }

signals:
    void ready(const QImage &img);

private:
    AppIcons::Kind m_kind;
    QString m_name;
    int m_px;
    QString m_key;
    std::shared_ptr<std::atomic<bool>> m_canceled;
};

} // namespace

int AppIcons::snap(int px)
{
    static const int sizes[] = { 16, 20, 24, 32, 48, 64, 96, 256 };
    if (px <= 0) return 32;
    int best = sizes[0];
    for (int s : sizes)
        if (qAbs(s - px) <= qAbs(best - px)) best = s;
    return best;
}

QString AppIcons::appSource(const QString &parsingName)
{
    return QStringLiteral("image://pocket-appicon/") + QString::fromLatin1(QUrl::toPercentEncoding(parsingName));
}

QString AppIcons::fileSource(const QString &path)
{
    return QStringLiteral("image://pocket-fileicon/") + QString::fromLatin1(QUrl::toPercentEncoding(path));
}

void AppIcons::install(QQmlEngine *engine)
{
    engine->addImageProvider(QStringLiteral("pocket-appicon"), new AppIcons(App));
    engine->addImageProvider(QStringLiteral("pocket-fileicon"), new AppIcons(File));
}

QImage AppIcons::appIcon(const QString &parsingName, int px)
{
    ensureCom();
    QImage img;
    IShellItem *item = nullptr;
    if (!parsingName.isEmpty()
        && SUCCEEDED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, reinterpret_cast<const wchar_t *>(parsingName.utf16()),
                                               IID_PPV_ARGS(&item)))) {
        img = fromPackage(item, px);
        if (img.isNull()) img = fromItem(item, px);
        item->Release();
    }
    return fit(img, px);
}

QImage AppIcons::fileIcon(const QString &path, int px)
{
    ensureCom();
    QImage img;
    IShellItem *item = nullptr;
    if (!path.isEmpty()
        && SUCCEEDED(SHCreateItemFromParsingName(reinterpret_cast<const wchar_t *>(path.utf16()), nullptr, IID_PPV_ARGS(&item)))) {
        img = fromItem(item, px);
        item->Release();
    }
    return fit(img, px);
}

QQuickImageResponse *AppIcons::requestImageResponse(const QString &id, const QSize &requestedSize)
{
    auto *response = new Response;
    // The id arrives as QML wrote it, percent-encoded (Qt's own URL handling
    // leaves "%25" encoded, so one decode here is exact).
    const QString name = QUrl::fromPercentEncoding(id.toUtf8());
    const int px = snap(qMax(requestedSize.width(), requestedSize.height()));
    const Kind kind = m_kind;
    const QString key = QString::number(int(kind)) + u'|' + QString::number(px) + u'|' + name;
    {
        QMutexLocker l(&cache().lock);
        if (const QImage *hit = cache().images.object(key)) {
            const QImage img = *hit;
            // finished() must come after the engine has connected to it.
            QMetaObject::invokeMethod(response, [response, img] { response->done(img); }, Qt::QueuedConnection);
            return response;
        }
    }
    // The response lives on the engine's loader thread; the work runs on the
    // pool and hands its image back there through the job's queued signal. A
    // response the engine has dropped meanwhile takes the connection with it.
    auto *job = new Job(kind, name, px, key, response->m_canceled);
    QObject::connect(job, &Job::ready, response, &Response::done);
    pool().start(job);
    return response;
}

} // namespace pocket

#include "AppIcons.moc"
