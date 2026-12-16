#include "core/Settings.h"
#include "ui/Pocket.h"
#include "win/Autostart.h"
#include "win/Instance.h"

#include <QApplication>
#include <QDateTime>
#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QMenu>
#include <QPainter>
#include <QPainterPath>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QSystemTrayIcon>
#include <QUrl>
#include <cwchar>
#include <mutex>
#include <stdlib.h>
#include <string>
#include <vector>
#include <windows.h>

// pocket.exe: Pocket on its own, with a tray icon.
//
//   pocket.exe              start (one instance per session); if one is
//                           already running, it opens
//   pocket.exe <command>    send a command to the running instance:
//                           toggle | show | hide | quit | search <text>
//                           (with none running, Pocket starts and runs it)

namespace {


QFile *s_log = nullptr;
std::mutex s_logMx;

void logHandler(QtMsgType type, const QMessageLogContext &, const QString &msg)
{
    static const char *const kinds[] = { "debug", "warn", "crit", "fatal", "info" };
    QString line = QStringLiteral("%1 %2 %3\n")
                       .arg(QDateTime::currentDateTime().toString(QStringLiteral("HH:mm:ss.zzz")),
                            QString::fromLatin1(kinds[type]), msg);
    {
        std::lock_guard<std::mutex> g(s_logMx);
        if (s_log) { s_log->write(line.toUtf8()); s_log->flush(); }
    }
    OutputDebugStringW(reinterpret_cast<LPCWSTR>(line.utf16()));
}

// The command and its argument, as one string: "search 5 km in mi".
QString commandOf(int argc, char **argv)
{
    QStringList parts;
    for (int i = 1; i < argc; ++i) parts << QString::fromLocal8Bit(argv[i]);
    return parts.join(u' ').trimmed();
}

// A second start hands its command to whichever Pocket runs (this app's,
// or one inside wintuck) and exits.
bool forward(const QString &command)
{
    QString c = command.isEmpty() ? QStringLiteral("show") : command;
    return Instance::send(c, Instance::kAppClass) || Instance::send(c, Instance::kHostedClass);
}

// A small rounded pocket, drawn rather than shipped: white on a dark
// taskbar, black on a light one (Windows mode).
QIcon trayIcon(bool light)
{
    QPixmap pm(32, 32);
    pm.fill(Qt::transparent);
    QPainter p(&pm);
    p.setRenderHint(QPainter::Antialiasing);
    p.setPen(QPen(light ? Qt::black : Qt::white, 2.4));
    p.setBrush(Qt::NoBrush);
    QPainterPath path;
    path.moveTo(5, 7);
    path.lineTo(27, 7);
    path.lineTo(27, 17);
    path.cubicTo(27, 24, 22, 27, 16, 27);
    path.cubicTo(10, 27, 5, 24, 5, 17);
    path.closeSubpath();
    p.drawPath(path);
    p.drawLine(QPointF(11, 13), QPointF(21, 13));
    return QIcon(pm);
}

// Started from a herdr pane (a dev build run from a terminal), this process
// carries herdr's HERDR_* variables, and so would every terminal it opens:
// herdr started in one of those takes itself for nested and refuses to run.
void dropHerdrEnv()
{
    std::vector<std::wstring> names;
    if (wchar_t *block = GetEnvironmentStringsW()) {
        for (const wchar_t *p = block; *p; p += wcslen(p) + 1) {
            if (_wcsnicmp(p, L"HERDR_", 6) != 0) continue;
            if (const wchar_t *eq = wcschr(p, L'=')) names.emplace_back(p, eq);
        }
        FreeEnvironmentStringsW(block);
    }
    for (const std::wstring &n : names) {
        _wputenv_s(n.c_str(), L"");
        SetEnvironmentVariableW(n.c_str(), nullptr);
    }
}

} // namespace

int main(int argc, char **argv)
{
    QString command = commandOf(argc, argv);
    HANDLE single = CreateMutexW(nullptr, TRUE, L"Local\\pocket-single-instance");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return forward(command) ? 0 : 1;
    // A Pocket inside wintuck already runs: that one answers.
    if (Instance::hostedRunning()) {
        CloseHandle(single);
        return forward(command) ? 0 : 1;
    }
    if (command == u"quit") return 0;
    dropHerdrEnv();

    // wintuck's two process-wide choices, which Pocket must also live under
    // when hosted: physical pixels (sizes go through px()), and the software
    // renderer for transparent layered windows.
    qputenv("QT_ENABLE_HIGHDPI_SCALING", "0");
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    app.setApplicationName(QStringLiteral("pocket"));

    QDir().mkpath(Pocket::stateDir());
    QFile log(Pocket::stateDir() + QStringLiteral("/pocket.log"));
    if (log.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text)) s_log = &log;
    qInstallMessageHandler(logHandler);
    qInfo() << "pocket: started";

    QQmlEngine engine;
    Pocket pocket(&engine);

    Instance::CommandWindow commands(Instance::kAppClass);
    QObject::connect(&commands, &Instance::CommandWindow::received, &pocket, [&pocket](const QString &c) {
        if (c.trimmed().toLower() == u"quit") QCoreApplication::quit();
        else pocket.command(c);
    });
    QObject::connect(&engine, &QQmlEngine::quit, &app, &QCoreApplication::quit);

    // Start with Windows follows the setting; the tray's switch writes it.
    Settings *settings = pocket.settings();
    auto syncAutostart = [settings] {
        bool on = settings->autostart();
        if (Autostart::isOn() != on) Autostart::set(on, QCoreApplication::applicationFilePath());
    };
    syncAutostart();
    QObject::connect(settings, &Settings::changed, &app, syncAutostart);

    QSystemTrayIcon tray(trayIcon(pocket.light()));
    // Pocket reads the mode at every open and whenever Windows changes it.
    QObject::connect(&pocket, &Pocket::placed, &tray, [&tray, &pocket, light = pocket.light()]() mutable {
        if (pocket.light() == light) return;
        light = pocket.light();
        tray.setIcon(trayIcon(light));
    });
    QMenu menu;
    QObject::connect(menu.addAction(QCoreApplication::translate("Pocket", "Open Pocket")), &QAction::triggered, &pocket, &Pocket::show);
    QObject::connect(menu.addAction(QCoreApplication::translate("Pocket", "Settings file")), &QAction::triggered, &app, [settings] {
        if (!QFile::exists(settings->path())) settings->setValue(QStringLiteral("hotkey"), settings->hotkey());
        QDesktopServices::openUrl(QUrl::fromLocalFile(settings->path()));
    });
    QAction *autostart = menu.addAction(QCoreApplication::translate("Pocket", "Start with Windows"));
    autostart->setCheckable(true);
    autostart->setChecked(settings->autostart());
    QObject::connect(autostart, &QAction::triggered, &app,
                     [settings](bool on) { settings->setValue(QStringLiteral("autostart"), on); });
    QObject::connect(settings, &Settings::changed, autostart, [autostart, settings] { autostart->setChecked(settings->autostart()); });
    menu.addSeparator();
    QObject::connect(menu.addAction(QCoreApplication::translate("Pocket", "Quit")), &QAction::triggered, &app, &QCoreApplication::quit);
    tray.setContextMenu(&menu);
    tray.setToolTip(QStringLiteral("Pocket"));
    QObject::connect(&tray, &QSystemTrayIcon::activated, &pocket, [&pocket](QSystemTrayIcon::ActivationReason r) {
        if (r == QSystemTrayIcon::Trigger) pocket.toggle();
    });
    tray.show();

    if (!command.isEmpty()) QMetaObject::invokeMethod(&pocket, [&pocket, command] { pocket.command(command); }, Qt::QueuedConnection);

    int rc = app.exec();
    qInstallMessageHandler(nullptr);
    {
        std::lock_guard<std::mutex> g(s_logMx);
        s_log = nullptr;
    }
    CloseHandle(single);
    return rc;
}
