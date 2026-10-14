#include "core/Settings.h"
#include "ui/Pocket.h"
#include "win/Autostart.h"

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
#include <mutex>
#include <windows.h>

// pocket.exe: Pocket on its own, with a tray icon.
//
//   pocket.exe              start (one instance per session); if one is
//                           already running, it opens
//   pocket.exe <command>    send a command to the running instance:
//                           toggle | show | hide | quit | search <text>
//                           (with none running, Pocket starts and runs it)

namespace {

constexpr const wchar_t *kAppClass = L"PocketApp";
constexpr ULONG_PTR kCommandData = 0x706f636b;   // "pock"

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

// A second start hands its command to the first and exits. It holds the
// user's input (they just started it), so it passes on the right to take
// the focus.
bool forward(const QString &command)
{
    HWND app = FindWindowW(kAppClass, nullptr);
    if (!app) return false;
    DWORD pid = 0;
    GetWindowThreadProcessId(app, &pid);
    AllowSetForegroundWindow(pid);
    std::wstring s = (command.isEmpty() ? QStringLiteral("show") : command).toStdWString();
    COPYDATASTRUCT cd{ kCommandData, DWORD(s.size() * sizeof(wchar_t)), s.data() };
    DWORD_PTR r = 0;
    SendMessageTimeoutW(app, WM_COPYDATA, 0, LPARAM(&cd), SMTO_ABORTIFHUNG, 2000, &r);
    return true;
}

Pocket *s_pocket = nullptr;

void run(const QString &line)
{
    QString command = line.section(u' ', 0, 0).toLower();
    if (command == u"search") s_pocket->showQuery(line.section(u' ', 1));
    else if (command == u"toggle") s_pocket->toggle();
    else if (command == u"show") s_pocket->show();
    else if (command == u"hide") s_pocket->hide();
    else if (command == u"quit") QCoreApplication::quit();
    else qWarning() << "pocket: unknown command" << command;
}

LRESULT CALLBACK appProc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_COPYDATA) {
        auto *cd = reinterpret_cast<const COPYDATASTRUCT *>(lp);
        if (cd->dwData != kCommandData || !s_pocket) return FALSE;
        QString command = QString::fromWCharArray(static_cast<const wchar_t *>(cd->lpData), int(cd->cbData / sizeof(wchar_t)));
        // Run after the sender is answered: it waits on this message.
        QMetaObject::invokeMethod(s_pocket, [command] { run(command); }, Qt::QueuedConnection);
        return TRUE;
    }
    return DefWindowProcW(h, msg, wp, lp);
}

// The window a second start finds. Not message-only: FindWindow skips those.
HWND createAppWindow()
{
    HINSTANCE inst = GetModuleHandleW(nullptr);
    WNDCLASSW c{};
    c.lpfnWndProc = appProc;
    c.hInstance = inst;
    c.lpszClassName = kAppClass;
    RegisterClassW(&c);
    return CreateWindowExW(WS_EX_TOOLWINDOW, kAppClass, L"Pocket", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
}

// A small rounded pocket, drawn rather than shipped.
QIcon trayIcon()
{
    QPixmap pm(32, 32);
    pm.fill(Qt::transparent);
    QPainter p(&pm);
    p.setRenderHint(QPainter::Antialiasing);
    p.setPen(QPen(Qt::white, 2.4));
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

} // namespace

int main(int argc, char **argv)
{
    QString command = commandOf(argc, argv);
    HANDLE single = CreateMutexW(nullptr, TRUE, L"Local\\pocket-single-instance");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return forward(command) ? 0 : 1;
    if (command == u"quit") return 0;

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
    s_pocket = &pocket;

    HWND appWindow = createAppWindow();
    QObject::connect(&engine, &QQmlEngine::quit, &app, &QCoreApplication::quit);

    // Start with Windows follows the setting; the tray's switch writes it.
    Settings *settings = pocket.settings();
    auto syncAutostart = [settings] {
        bool on = settings->autostart();
        if (Autostart::isOn() != on) Autostart::set(on, QCoreApplication::applicationFilePath());
    };
    syncAutostart();
    QObject::connect(settings, &Settings::changed, &app, syncAutostart);

    QSystemTrayIcon tray(trayIcon());
    QMenu menu;
    QObject::connect(menu.addAction(QStringLiteral("Open Pocket")), &QAction::triggered, &pocket, &Pocket::show);
    QObject::connect(menu.addAction(QStringLiteral("Settings file")), &QAction::triggered, &app, [settings] {
        if (!QFile::exists(settings->path())) settings->setValue(QStringLiteral("hotkey"), settings->hotkey());
        QDesktopServices::openUrl(QUrl::fromLocalFile(settings->path()));
    });
    QAction *autostart = menu.addAction(QStringLiteral("Start with Windows"));
    autostart->setCheckable(true);
    autostart->setChecked(settings->autostart());
    QObject::connect(autostart, &QAction::triggered, &app,
                     [settings](bool on) { settings->setValue(QStringLiteral("autostart"), on); });
    QObject::connect(settings, &Settings::changed, autostart, [autostart, settings] { autostart->setChecked(settings->autostart()); });
    menu.addSeparator();
    QObject::connect(menu.addAction(QStringLiteral("Quit")), &QAction::triggered, &app, &QCoreApplication::quit);
    tray.setContextMenu(&menu);
    tray.setToolTip(QStringLiteral("Pocket"));
    QObject::connect(&tray, &QSystemTrayIcon::activated, &pocket, [&pocket](QSystemTrayIcon::ActivationReason r) {
        if (r == QSystemTrayIcon::Trigger) pocket.toggle();
    });
    tray.show();

    if (!command.isEmpty()) QMetaObject::invokeMethod(&pocket, [command] { run(command); }, Qt::QueuedConnection);

    int rc = app.exec();
    DestroyWindow(appWindow);
    s_pocket = nullptr;
    qInstallMessageHandler(nullptr);
    {
        std::lock_guard<std::mutex> g(s_logMx);
        s_log = nullptr;
    }
    CloseHandle(single);
    return rc;
}
