// preview-spike: a manual check of Pocket's preview pane natives.
//
// A window set up like Pocket's (physical pixels, the software renderer, a
// transparent frameless layered window), never activated, with:
//   - left: a DwmThumb as Pocket uses it, registered straight into the
//     layered Qt window (the experiment that tells whether DWM draws onto
//     such a window at all)
//   - right top: a DwmThumb in overlay mode (an owned overlay window)
//   - right bottom: a PreviewHost for a file
// Each area has its own tinted backdrop, so what covers it is easy to tell.
//
//   preview-spike [--file <path>] [--window <title part>] [--seconds <n>]
//                 [--capture <png>] [--fade]
//
// --window picks the thumbnail's source by title; without it the largest
// ordinary window on screen is used. --capture saves the composed screen
// (DXGI desktop duplication, which includes whatever DWM draws; a GDI
// screen copy may not) shortly before the spike closes itself after
// --seconds (default 8). --fade sets the window's opacity to 0.5 just
// before the capture, as in the middle of Pocket's open and close motion.

#include "win/DwmThumb.h"
#include "win/PreviewHost.h"

#include <QCommandLineParser>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QImage>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QTimer>
#include <cstdio>
#include <d3d11.h>
#include <dxgi1_2.h>

namespace {

void say(const QString &s)
{
    std::fprintf(stdout, "%s\n", qPrintable(s));
    std::fflush(stdout);
}

const char *kQml = R"qml(
import QtQuick
import QtQuick.Window
Window {
    id: w
    property real s: 1
    property rect direct
    property rect thumb
    property rect handler
    flags: Qt.Tool | Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    color: "transparent"
    visible: false
    Rectangle { anchors.fill: parent; radius: 8 * w.s; color: "#202020"; border.color: "#50ffffff" }
    Text {
        x: 16 * w.s; y: 18 * w.s
        text: "preview-spike: layered, software renderer, physical px. Closes by itself."
        color: "white"; font.pixelSize: 14 * w.s
    }
    component Area: Rectangle {
        property string label
        color: "#30" + tint
        property string tint
        Text {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 6 * w.s }
            text: parent.label; color: "#c0ffffff"; font.pixelSize: 11 * w.s; wrapMode: Text.Wrap
        }
    }
    Area { x: w.direct.x; y: w.direct.y; width: w.direct.width; height: w.direct.height; tint: "ff4040"
           label: "DwmThumb, direct: registered into the layered Qt window" }
    Area { x: w.thumb.x; y: w.thumb.y; width: w.thumb.width; height: w.thumb.height; tint: "40ff40"
           label: "DwmThumb, overlay mode (owned overlay)" }
    Area { x: w.handler.x; y: w.handler.y; width: w.handler.width; height: w.handler.height; tint: "4080ff"
           label: "PreviewHost (unowned overlay, handler thread)" }
}
)qml";

bool cloaked(HWND h)
{
    DWORD c = 0;
    return SUCCEEDED(DwmGetWindowAttribute(h, DWMWA_CLOAKED, &c, sizeof(c))) && c;
}

QString titleOf(HWND h)
{
    wchar_t buf[256];
    int n = GetWindowTextW(h, buf, 256);
    return QString::fromWCharArray(buf, n);
}

HWND pickSource(const QString &part)
{
    struct Ctx { QString part; HWND best = nullptr; qint64 area = 0; DWORD pid; } ctx{ part, nullptr, 0, GetCurrentProcessId() };
    EnumWindows([](HWND h, LPARAM lp) -> BOOL {
        auto *c = reinterpret_cast<Ctx *>(lp);
        DWORD pid = 0;
        GetWindowThreadProcessId(h, &pid);
        if (pid == c->pid || !IsWindowVisible(h) || IsIconic(h) || cloaked(h)) return TRUE;
        if (GetWindowLongPtrW(h, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) return TRUE;
        const QString t = titleOf(h);
        if (t.isEmpty()) return TRUE;
        if (!c->part.isEmpty() && !t.contains(c->part, Qt::CaseInsensitive)) return TRUE;
        RECT r{};
        GetWindowRect(h, &r);
        const qint64 a = qint64(r.right - r.left) * (r.bottom - r.top);
        if (a > c->area) { c->area = a; c->best = h; }
        return TRUE;
    }, LPARAM(&ctx));
    return ctx.best;
}

QRect onScreen(HWND h, const QRect &r)
{
    POINT p{ r.x(), r.y() };
    ClientToScreen(h, &p);
    return QRect(p.x, p.y, r.width(), r.height());
}

// The composed desktop of the monitor at point, through DXGI desktop
// duplication: what is actually on the glass, DWM thumbnails included.
QImage captureComposed(const QPoint &point, QRect *monitor)
{
    IDXGIFactory1 *factory = nullptr;
    if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return {};
    QImage out;
    IDXGIAdapter1 *adapter = nullptr;
    for (UINT a = 0; out.isNull() && factory->EnumAdapters1(a, &adapter) != DXGI_ERROR_NOT_FOUND; ++a) {
        IDXGIOutput *output = nullptr;
        for (UINT o = 0; out.isNull() && adapter->EnumOutputs(o, &output) != DXGI_ERROR_NOT_FOUND; ++o) {
            DXGI_OUTPUT_DESC od{};
            output->GetDesc(&od);
            const RECT &dc = od.DesktopCoordinates;
            if (point.x() >= dc.left && point.x() < dc.right && point.y() >= dc.top && point.y() < dc.bottom) {
                ID3D11Device *dev = nullptr;
                ID3D11DeviceContext *ctx = nullptr;
                IDXGIOutput1 *o1 = nullptr;
                IDXGIOutputDuplication *dup = nullptr;
                if (SUCCEEDED(D3D11CreateDevice(adapter, D3D_DRIVER_TYPE_UNKNOWN, nullptr, 0, nullptr, 0, D3D11_SDK_VERSION, &dev, nullptr, &ctx))
                    && SUCCEEDED(output->QueryInterface(IID_PPV_ARGS(&o1))) && SUCCEEDED(o1->DuplicateOutput(dev, &dup))) {
                    for (int tries = 0; tries < 10 && out.isNull(); ++tries) {
                        DXGI_OUTDUPL_FRAME_INFO fi{};
                        IDXGIResource *res = nullptr;
                        if (FAILED(dup->AcquireNextFrame(500, &fi, &res))) continue;
                        ID3D11Texture2D *tex = nullptr;
                        // The first frames can be empty (no desktop image yet).
                        if (fi.LastPresentTime.QuadPart && SUCCEEDED(res->QueryInterface(IID_PPV_ARGS(&tex)))) {
                            D3D11_TEXTURE2D_DESC d{};
                            tex->GetDesc(&d);
                            d.Usage = D3D11_USAGE_STAGING;
                            d.BindFlags = 0;
                            d.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
                            d.MiscFlags = 0;
                            ID3D11Texture2D *staging = nullptr;
                            if (SUCCEEDED(dev->CreateTexture2D(&d, nullptr, &staging))) {
                                ctx->CopyResource(staging, tex);
                                D3D11_MAPPED_SUBRESOURCE m{};
                                if (SUCCEEDED(ctx->Map(staging, 0, D3D11_MAP_READ, 0, &m))) {
                                    out = QImage(static_cast<const uchar *>(m.pData), int(d.Width), int(d.Height), int(m.RowPitch),
                                                 QImage::Format_RGB32).copy();
                                    ctx->Unmap(staging, 0);
                                }
                                staging->Release();
                            }
                            tex->Release();
                        }
                        res->Release();
                        dup->ReleaseFrame();
                    }
                    if (monitor) *monitor = QRect(dc.left, dc.top, dc.right - dc.left, dc.bottom - dc.top);
                }
                if (dup) dup->Release();
                if (o1) o1->Release();
                if (ctx) ctx->Release();
                if (dev) dev->Release();
            }
            output->Release();
        }
        adapter->Release();
    }
    factory->Release();
    return out;
}

} // namespace

int main(int argc, char **argv)
{
    // Pocket's (and wintuck's) process-wide choices.
    qputenv("QT_ENABLE_HIGHDPI_SCALING", "0");
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QGuiApplication app(argc, argv);

    QCommandLineParser args;
    args.addHelpOption();
    args.addOption({ QStringLiteral("file"), QStringLiteral("File for the preview handler."), QStringLiteral("path") });
    args.addOption({ QStringLiteral("window"), QStringLiteral("Thumbnail source: part of its title."), QStringLiteral("title") });
    args.addOption({ QStringLiteral("seconds"), QStringLiteral("Close after this long."), QStringLiteral("n"), QStringLiteral("8") });
    args.addOption({ QStringLiteral("capture"), QStringLiteral("Save the composed screen here."), QStringLiteral("png") });
    args.addOption({ QStringLiteral("fade"), QStringLiteral("Half the window's opacity before the capture.") });
    args.process(app);
    // The handlers' own log lines (which way each one loaded) go with ours.
    qInstallMessageHandler([](QtMsgType, const QMessageLogContext &, const QString &msg) { say(msg); });

    const double s = GetDpiForSystem() / 96.0;
    auto px = [s](double v) { return int(v * s + 0.5); };

    QQmlApplicationEngine engine;
    engine.loadData(kQml);
    auto *win = engine.rootObjects().isEmpty() ? nullptr : qobject_cast<QQuickWindow *>(engine.rootObjects().first());
    if (!win) {
        say(QStringLiteral("the QML window did not load"));
        return 1;
    }

    // Pocket's geometry: 880 x 560, a 56 px header, a 34 px footer, the pane
    // the right 42% of the body.
    const int W = px(880), H = px(560), top = px(56), bottom = H - px(34);
    const int paneW = int(W * 0.42 + 0.5), paneX = W - paneW;
    const QRect direct(px(16), top + px(16), paneX - px(32), bottom - top - px(32));
    const QRect thumbBox(paneX + px(8), top + px(8), paneW - px(16), (bottom - top) / 2 - px(12));
    const QRect handlerBox(paneX + px(8), top + (bottom - top) / 2 + px(4), paneW - px(16), (bottom - top) / 2 - px(12));
    win->setProperty("s", s);
    win->setProperty("direct", direct);
    win->setProperty("thumb", thumbBox);
    win->setProperty("handler", handlerBox);
    const QRect work = QGuiApplication::primaryScreen()->availableGeometry();
    win->setGeometry(work.x() + (work.width() - W) / 2, work.y() + int(work.height() * 0.18), W, H);
    win->setProperty("_q_showWithoutActivating", true);
    win->show();

    HWND qt = HWND(win->winId());
    const LONG_PTR ex = GetWindowLongPtrW(qt, GWL_EXSTYLE);
    say(QStringLiteral("Qt window %1: WS_EX_LAYERED %2, WS_EX_NOACTIVATE %3, DPI scale %4")
            .arg(quintptr(qt), 0, 16)
            .arg(ex & WS_EX_LAYERED ? QStringLiteral("yes") : QStringLiteral("no"))
            .arg(ex & WS_EX_NOACTIVATE ? QStringLiteral("yes") : QStringLiteral("no"))
            .arg(s));
    say(QStringLiteral("window on screen: %1,%2 %3x%4").arg(win->x()).arg(win->y()).arg(W).arg(H));

    // (a) the thumbnail, both ways: straight into the layered window (what
    // DwmThumb does by default) and into an owned overlay (its fallback).
    HWND src = pickSource(args.value(QStringLiteral("window")));
    DwmThumb directThumb(win), overlayThumb(win);
    overlayThumb.setOverlayMode(true);
    for (DwmThumb *t : { &directThumb, &overlayThumb })
        QObject::connect(t, &DwmThumb::sourceClosed, [] { say(QStringLiteral("thumbnail source closed")); });
    if (!src) {
        say(QStringLiteral("no thumbnail source window found"));
    } else {
        say(QStringLiteral("thumbnail source %1 \"%2\"").arg(quintptr(src), 0, 16).arg(titleOf(src)));
        directThumb.show(src, direct);
        overlayThumb.show(src, thumbBox);
        for (DwmThumb *t : { &directThumb, &overlayThumb }) {
            const QRect r = onScreen(qt, t->fittedRect());
            say(QStringLiteral("DwmThumb: shown %1, %2 (overlay %3), at %4,%5 %6x%7 on screen")
                    .arg(t->isShown() ? QStringLiteral("yes") : QStringLiteral("no"))
                    .arg(t->isDirect() ? QStringLiteral("direct into the layered window") : QStringLiteral("in an overlay"))
                    .arg(quintptr(t->overlay()), 0, 16)
                    .arg(r.x()).arg(r.y()).arg(r.width()).arg(r.height()));
        }
    }

    // (b) the preview handler.
    PreviewHost host(win);
    QElapsedTimer t;
    QObject::connect(&host, &PreviewHost::ready, [&] {
        const QRect r = onScreen(qt, handlerBox);
        say(QStringLiteral("PreviewHost ready after %1 ms; host %2 at %3,%4 %5x%6 on screen")
                .arg(t.elapsed()).arg(quintptr(host.hostWindow()), 0, 16)
                .arg(r.x()).arg(r.y()).arg(r.width()).arg(r.height()));
    });
    QObject::connect(&host, &PreviewHost::failed, [&] { say(QStringLiteral("PreviewHost failed after %1 ms").arg(t.elapsed())); });
    const QString file = args.value(QStringLiteral("file"));
    if (!file.isEmpty()) {
        say(QStringLiteral("preview handler for %1: %2").arg(file, PreviewHost::handlerClsid(file)));
        t.start();
        host.show(file, handlerBox);
    }

    const int seconds = qBound(1, args.value(QStringLiteral("seconds")).toInt(), 30);
    const QString capture = args.value(QStringLiteral("capture"));
    if (args.isSet(QStringLiteral("fade"))) {
        QTimer::singleShot(qMax(200, seconds * 1000 - 2000), &app, [&] {
            say(QStringLiteral("window opacity 0.5"));
            win->setOpacity(0.5);
        });
    }
    if (!capture.isEmpty()) {
        QTimer::singleShot(qMax(500, seconds * 1000 - 1500), &app, [&] {
            QRect monitor;
            QImage img = captureComposed(win->geometry().center(), &monitor);
            if (img.isNull()) {
                say(QStringLiteral("capture: desktop duplication gave nothing"));
                return;
            }
            const QImage crop = img.copy(win->geometry().translated(-monitor.topLeft()));
            say(QStringLiteral("capture: %1 (%2)").arg(capture, crop.save(capture) ? QStringLiteral("saved") : QStringLiteral("not saved")));
        });
    }
    QTimer::singleShot(seconds * 1000, &app, [&] {
        host.hide();
        directThumb.hide();
        overlayThumb.hide();
        app.quit();
    });
    return app.exec();
}
