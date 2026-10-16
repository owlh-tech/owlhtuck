#include "win/DwmThumb.h"
#include "win/PreviewHost.h"
#include "win/Thumbs.h"

#include <QFile>
#include <QImage>
#include <QPainter>
#include <QTemporaryDir>
#include <QUrl>
#include <QWindow>
#include <QtTest>
#include <objbase.h>

namespace {

// A plain visible top-level window far off screen: a thumbnail source that
// nobody sees and that never takes the focus.
HWND makeSource()
{
    return CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, L"STATIC", L"pocket test source", WS_POPUP | WS_VISIBLE,
                           -4000, -4000, 320, 160, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
}

} // namespace

class TestPreview : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;

    QString writeText(const QString &name, const QByteArray &text)
    {
        const QString path = QDir::toNativeSeparators(m_dir.filePath(name));
        QFile f(path);
        if (!f.open(QIODevice::WriteOnly)) return {};
        f.write(text);
        return path;
    }

private slots:
    void initTestCase()
    {
        // Thumbs::load runs here directly as well as on the provider's pool.
        CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
        QVERIFY(m_dir.isValid());
    }

    // Thumbs

    void pathOfDecodes()
    {
        QCOMPARE(Thumbs::pathOf(QStringLiteral("C%3A%5CUsers%5Ca%20b%25.txt")), QStringLiteral("C:\\Users\\a b%.txt"));
        QCOMPARE(Thumbs::pathOf(QStringLiteral("C:/Windows/explorer.exe")), QStringLiteral("C:\\Windows\\explorer.exe"));
    }

    void thumbOfExplorer()
    {
        QImage img = Thumbs::load(QStringLiteral("C:\\Windows\\explorer.exe"), QSize(64, 64));
        QVERIFY(!img.isNull());
        QVERIFY(img.width() <= 64 && img.height() <= 64);
        QCOMPARE(img.format(), QImage::Format_ARGB32_Premultiplied);
    }

    void thumbOfPng()
    {
        // Opaque red in the top left quarter, the rest transparent: the
        // thumbnail keeps its shape (2:1) and its orientation, and the red
        // stays red and opaque.
        QImage src(400, 200, QImage::Format_ARGB32);
        src.fill(Qt::transparent);
        QPainter(&src).fillRect(0, 0, 200, 100, QColor(220, 30, 30));
        const QString path = QDir::toNativeSeparators(m_dir.filePath(QStringLiteral("red.png")));
        QVERIFY(src.save(path));

        QImage img = Thumbs::load(path, QSize(128, 128));
        QVERIFY(!img.isNull());
        QVERIFY(img.width() <= 128 && img.height() <= 128);
        qInfo() << "png thumbnail" << img.size() << img.format();
        if (img.width() == 2 * img.height() || qAbs(img.width() - 2 * img.height()) <= 2) {
            const QRgb p = img.pixel(img.width() / 4, img.height() / 4);
            QCOMPARE(qAlpha(p), 255);
            QVERIFY2(qRed(p) > 180 && qGreen(p) < 80 && qBlue(p) < 80, qPrintable(QString::number(p, 16)));
            QVERIFY(qAlpha(img.pixel(img.width() / 4, img.height() * 3 / 4)) < 64);
            QVERIFY(qAlpha(img.pixel(img.width() * 3 / 4, img.height() / 4)) < 64);
        } else {
            // The shell gave its icon instead of a thumbnail (thumbnails off).
            qWarning() << "no real thumbnail for the png; got" << img.size();
        }
    }

    void thumbOfMissingFileIsNull()
    {
        QVERIFY(Thumbs::load(m_dir.filePath(QStringLiteral("nope.zzzq")), QSize(64, 64)).isNull());
    }

    void thumbProviderIsAsync()
    {
        Thumbs provider;
        const QString id = QString::fromUtf8(QUrl::toPercentEncoding(QStringLiteral("C:\\Windows\\explorer.exe")));
        QQuickImageResponse *r = provider.requestImageResponse(id, QSize(48, 48));
        QSignalSpy spy(r, &QQuickImageResponse::finished);
        QTRY_VERIFY_WITH_TIMEOUT(spy.count() == 1, 10000);
        QQuickTextureFactory *f = r->textureFactory();
        QVERIFY(f);
        QVERIFY(!f->image().isNull());
        QVERIFY(r->errorString().isEmpty());
        delete f;
        delete r;
    }

    void bitmapWithoutAlphaIsOpaque()
    {
        BITMAPINFO bi{};
        bi.bmiHeader = { sizeof(BITMAPINFOHEADER), 2, -2, 1, 32, BI_RGB };
        void *bits = nullptr;
        HBITMAP bmp = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
        QVERIFY(bmp);
        auto *px = static_cast<quint32 *>(bits);
        px[0] = 0x00ff0000;   // red, alpha byte unused
        px[1] = px[2] = px[3] = 0x000000ff;
        QImage img = Thumbs::fromBitmap(bmp);
        DeleteObject(bmp);
        QCOMPARE(img.size(), QSize(2, 2));
        QCOMPARE(img.pixel(0, 0), qRgba(255, 0, 0, 255));
        QCOMPARE(img.pixel(1, 1), qRgba(0, 0, 255, 255));
    }

    void bitmapStraightAlphaIsPremultiplied()
    {
        BITMAPINFO bi{};
        bi.bmiHeader = { sizeof(BITMAPINFOHEADER), 2, 1, 1, 32, BI_RGB };   // bottom-up
        void *bits = nullptr;
        HBITMAP bmp = CreateDIBSection(nullptr, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
        QVERIFY(bmp);
        auto *px = static_cast<quint32 *>(bits);
        px[0] = 0x80ffffff;   // white at half alpha: straight data
        px[1] = 0xff00ff00;
        QImage img = Thumbs::fromBitmap(bmp);
        DeleteObject(bmp);
        QCOMPARE(img.format(), QImage::Format_ARGB32_Premultiplied);
        const QRgb p = reinterpret_cast<const QRgb *>(img.constScanLine(0))[0];
        QCOMPARE(qAlpha(p), 0x80);
        QVERIFY(qAbs(qRed(p) - 0x80) <= 1);
        QCOMPARE(img.pixel(1, 0), qRgba(0, 255, 0, 255));
    }

    // DwmThumb

    void fitKeepsAspectAndNeverEnlarges()
    {
        QCOMPARE(DwmThumb::fit(QSize(1000, 500), QRect(10, 10, 400, 400)), QRect(10, 110, 400, 200));
        QCOMPARE(DwmThumb::fit(QSize(500, 1000), QRect(0, 0, 400, 400)), QRect(100, 0, 200, 400));
        QCOMPARE(DwmThumb::fit(QSize(100, 50), QRect(0, 0, 400, 400)), QRect(150, 175, 100, 50));
        QCOMPARE(DwmThumb::fit(QSize(), QRect(0, 0, 40, 40)), QRect(0, 0, 40, 40));
    }

    void dwmThumbRegistersAndCleansUp()
    {
        HWND src = makeSource();
        QVERIFY(src);
        QWindow dest;
        dest.winId();
        {
            DwmThumb t(&dest);
            t.show(src, QRect(0, 0, 160, 160));
            QVERIFY(t.isShown());
            QVERIFY(t.thumbnail());
            QVERIFY(t.isDirect());
            QVERIFY(!t.overlay());   // not needed when the window takes it
            QCOMPARE(t.fittedRect(), QRect(0, 40, 160, 80));
            // Shown again for another rect: the same registration, refitted.
            HTHUMBNAIL first = t.thumbnail();
            t.show(src, QRect(0, 0, 640, 640));
            QCOMPARE(t.thumbnail(), first);
            QCOMPARE(t.fittedRect(), QRect(160, 240, 320, 160));
            t.hide();
            QVERIFY(!t.isShown());
            t.hide();
            QVERIFY(!t.isShown());
            t.show(src, QRect(0, 0, 160, 160));
            QVERIFY(t.isShown());
        }   // destroyed while shown
        DestroyWindow(src);
    }

    void dwmThumbOverlayMode()
    {
        HWND src = makeSource();
        QWindow dest;
        dest.winId();
        DwmThumb t(&dest);
        t.setOverlayMode(true);
        t.show(src, QRect(0, 0, 160, 160));
        QVERIFY(t.isShown());
        QVERIFY(!t.isDirect());
        QVERIFY(t.overlay());
        // Owned by the destination, so it stays above it; hidden while the
        // destination is.
        QCOMPARE(GetWindow(t.overlay(), GW_OWNER), HWND(dest.winId()));
        QVERIFY(!IsWindowVisible(t.overlay()));
        t.hide();
        t.hide();
        DestroyWindow(src);
    }

    void dwmThumbNoticesSourceClosing()
    {
        HWND src = makeSource();
        QWindow dest;
        dest.winId();
        DwmThumb t(&dest);
        QSignalSpy closed(&t, &DwmThumb::sourceClosed);
        t.show(src, QRect(0, 0, 200, 200));
        QVERIFY(t.isShown());
        DestroyWindow(src);
        QTRY_COMPARE_WITH_TIMEOUT(closed.count(), 1, 3000);
        QVERIFY(!t.isShown());
        t.hide();
    }

    void dwmThumbRefusesNoWindow()
    {
        QWindow dest;
        dest.winId();
        DwmThumb t(&dest);
        t.show(nullptr, QRect(0, 0, 100, 100));
        QVERIFY(!t.isShown());
        t.show(HWND(quintptr(0xdead0)), QRect(0, 0, 100, 100));
        QVERIFY(!t.isShown());
    }

    // PreviewHost

    void hasHandlerByType()
    {
        QVERIFY(!PreviewHost::hasHandler(QStringLiteral("C:\\x\\file.zzzq")));
        QVERIFY(!PreviewHost::hasHandler(QStringLiteral("C:\\x\\noextension")));
        int found = 0;
        for (const char *ext : { "txt", "pdf", "docx" }) {
            const QString path = QStringLiteral("C:\\x\\file.") + QLatin1String(ext);
            const bool has = PreviewHost::hasHandler(path);
            qInfo() << ext << (has ? PreviewHost::handlerClsid(path) : QStringLiteral("no handler"));
            found += has;
        }
        if (!found) QSKIP("no preview handler for .txt, .pdf or .docx on this machine");
    }

    void previewHostLoadsAText()
    {
        const QString path = writeText(QStringLiteral("hello.txt"), "Hello from Pocket's preview test.\r\nSecond line.\r\n");
        if (!PreviewHost::hasHandler(path)) QSKIP("no preview handler for .txt on this machine");
        QWindow owner;
        owner.winId();
        PreviewHost h(&owner);
        QVERIFY(h.hostWindow());
        QCOMPARE(GetWindow(h.hostWindow(), GW_OWNER), HWND(nullptr));
        QSignalSpy ready(&h, &PreviewHost::ready), failed(&h, &PreviewHost::failed);
        h.setTimeout(5000);   // the first out-of-process start can be slow
        h.show(path, QRect(0, 0, 400, 300));
        QCOMPARE(h.path(), path);
        QTRY_VERIFY_WITH_TIMEOUT(ready.count() + failed.count() == 1, 8000);
        qInfo() << "txt handler:" << (ready.count() ? "ready" : "failed");
        QCOMPARE(ready.count(), 1);
        QVERIFY(h.isReady());
        // Shown again over another rect: no reload.
        h.show(path, QRect(10, 10, 300, 200));
        QTest::qWait(100);
        QCOMPARE(ready.count(), 1);
        h.hide();
        h.hide();
        QVERIFY(h.path().isEmpty());
    }

    void previewHostFailsWithoutAHandler()
    {
        const QString path = writeText(QStringLiteral("odd.zzzq"), "x");
        QWindow owner;
        owner.winId();
        PreviewHost h(&owner);
        QSignalSpy ready(&h, &PreviewHost::ready), failed(&h, &PreviewHost::failed);
        h.show(path, QRect(0, 0, 200, 200));
        QCOMPARE(failed.count(), 0);   // never synchronously
        QTRY_COMPARE_WITH_TIMEOUT(failed.count(), 1, 2000);
        QCOMPARE(ready.count(), 0);
        h.hide();
    }

    void previewHostTimesOut()
    {
        const QString path = writeText(QStringLiteral("slow.txt"), "Pretend this one is slow.\r\n");
        if (!PreviewHost::hasHandler(path)) QSKIP("no preview handler for .txt on this machine");
        QWindow owner;
        owner.winId();
        PreviewHost h(&owner);
        QSignalSpy ready(&h, &PreviewHost::ready), failed(&h, &PreviewHost::failed);
        h.setTimeout(1);
        h.show(path, QRect(0, 0, 200, 200));
        QTRY_COMPARE_WITH_TIMEOUT(failed.count(), 1, 2000);
        // The late answer of the timed-out load is ignored.
        QTest::qWait(1500);
        QCOMPARE(ready.count(), 0);
        QCOMPARE(failed.count(), 1);
        // And the host still works afterwards.
        h.setTimeout(5000);
        h.show(path, QRect(0, 0, 200, 200));
        QTRY_VERIFY_WITH_TIMEOUT(ready.count() + failed.count() == 2, 8000);
        QCOMPARE(ready.count(), 1);
    }
};

QTEST_MAIN(TestPreview)
#include "tst_preview.moc"
