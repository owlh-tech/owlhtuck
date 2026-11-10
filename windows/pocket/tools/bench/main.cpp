#include "ui/Pocket.h"

#include <QApplication>
#include <QElapsedTimer>
#include <QEventLoop>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QTimer>
#include <cstdio>

// Times Pocket::search per keystroke and the frame after it, on a passive
// (never focused) Pocket window. POCKET_BENCH_LIGHT=1 (or 0) draws it in
// light (or dark) mode whatever Windows is set to.
int main(int argc, char **argv)
{
    qputenv("QT_ENABLE_HIGHDPI_SCALING", "0");
    qputenv("POCKET_PASSIVE", "1");
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QApplication app(argc, argv);
    QQmlEngine engine;
    Pocket pocket(&engine);
    if (qEnvironmentVariableIsSet("POCKET_BENCH_LIGHT"))
        pocket.forceLight(qEnvironmentVariableIntValue("POCKET_BENCH_LIGHT") != 0);
    QTimer::singleShot(4000, &app, [&] {
        pocket.show();
        QQuickWindow *win = nullptr;
        for (QWindow *w : QGuiApplication::topLevelWindows())
            if (auto q = qobject_cast<QQuickWindow *>(w)) win = q;
        auto frame = [&] {
            QEventLoop loop;
            QObject::connect(win, &QQuickWindow::frameSwapped, &loop, &QEventLoop::quit);
            QTimer::singleShot(5000, &loop, &QEventLoop::quit);
            win->update();
            loop.exec();
        };
        frame();
        const char *const queries[] = { "g", "gi", "git", "gith", "github", "github.com", "", "n", "no", "not",
                                        "e ", "e h", "e he", "", "e ", "", "t", "e ", ":", "", "te" };
        for (const char *q : queries) {
            QElapsedTimer t;
            t.start();
            QMetaObject::invokeMethod(&pocket, "queryRequested", Q_ARG(QString, QString::fromLatin1(q)));
            const qint64 a = t.nsecsElapsed();
            frame();
            std::printf("%-12s search %8.2f ms   +frame %8.2f ms\n", q, a / 1e6, (t.nsecsElapsed() - a) / 1e6);
            // POCKET_BENCH_SHOTS=<folder>: what each query looked like, from the window itself.
            const QString shots = qEnvironmentVariable("POCKET_BENCH_SHOTS");
            if (!shots.isEmpty()) {
                QTimer::singleShot(300, [] {});
                QEventLoop wait;
                QTimer::singleShot(300, &wait, &QEventLoop::quit);   // async icons land
                wait.exec();
                win->grabWindow().save(shots + u'/' + QString::fromLatin1(q).replace(u' ', u'_').replace(u':', u'c') + u"_.png");
            }
        }
        // With shots: the first pinned tile with its name field open.
        const QString shots = qEnvironmentVariable("POCKET_BENCH_SHOTS");
        if (!shots.isEmpty()) {
            QMetaObject::invokeMethod(&pocket, "queryRequested", Q_ARG(QString, QString()));
            frame();
            for (QObject *o : win->findChildren<QObject *>())
                if (o->property("renaming").isValid() && o->metaObject()->indexOfMethod("beginRename(QVariant)") >= 0) {
                    QMetaObject::invokeMethod(o, "beginRename", Q_ARG(QVariant, 0));
                    break;
                }
            frame();
            win->grabWindow().save(shots + u"/rename_.png");
        }
        std::fflush(stdout);
        pocket.hide();
        QTimer::singleShot(300, &app, &QApplication::quit);
    });
    return app.exec();
}
