#include "AppBar.h"
#include "AppIcons.h"
#include "Backend.h"
#include "Tray.h"

#include <QApplication>
#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickWindow>
#include <cwchar>
#include <mutex>
#include <stdlib.h>
#include <string>
#include <vector>
#include <windows.h>

// tuck-win: Stash Mode from tuck, on Windows 11.
//
//   tuck-win.exe              start (one instance per session)
//   tuck-win.exe <command>    send a command to the running instance:
//                             left | right | unstash | others | restoreAll |
//                             swap | toggle | enable 0|1 | rescue | status |
//                             set <key> <value> | forgetSizes | settings |
//                             quit

namespace {

QFile *s_log = nullptr;
std::mutex s_logMx;

// Qt calls this from whichever thread logs (the radios and the brightness
// have threads of their own), so writes to the file take turns.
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

// A second start with arguments hands them to the first and exits.
int forward(int argc, char **argv)
{
    HWND host = FindWindowW(AppBars::kHostClass, nullptr);
    if (!host) return 1;
    if (argc < 2) return 0;
    QStringList parts;
    for (int i = 1; i < argc; ++i) parts << QString::fromLocal8Bit(argv[i]);
    std::wstring s = parts.join(' ').toStdWString();
    // Started from the foreground (a terminal, a shortcut), this process may
    // take focus; the running one may not, unless it is passed on. The
    // settings window needs it to come to the front.
    DWORD pid = 0;
    GetWindowThreadProcessId(host, &pid);
    if (pid) AllowSetForegroundWindow(pid);
    COPYDATASTRUCT cd{ 0x7475636b, DWORD(s.size() * sizeof(wchar_t)), s.data() };
    DWORD_PTR r = 0;
    SendMessageTimeoutW(host, WM_COPYDATA, 0, LPARAM(&cd), SMTO_ABORTIFHUNG, 2000, &r);
    return 0;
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
    HANDLE single = CreateMutexW(nullptr, TRUE, L"Local\\tuck-win-single-instance");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return forward(argc, argv);
    if (argc > 1) return 1;   // a command, but nothing is running to take it
    dropHerdrEnv();

    // Physical pixels everywhere: the geometry, the hooks and the overlays
    // all speak the same coordinates as Win32. DPI is handled by hand
    // (StashService scales its pixel constants by monitor DPI / 96).
    qputenv("QT_ENABLE_HIGHDPI_SCALING", "0");
    // The overlays are transparent, click-through layered windows; the
    // software renderer draws those through UpdateLayeredWindow reliably.
    QQuickWindow::setGraphicsApi(QSGRendererInterface::Software);
    QApplication app(argc, argv);
    app.setQuitOnLastWindowClosed(false);
    app.setApplicationName(QStringLiteral("tuck-win"));

    Backend backend;
    QFile log(backend.stateDir() + "/tuck-win.log");
    if (log.open(QIODevice::WriteOnly | QIODevice::Truncate | QIODevice::Text)) s_log = &log;
    qInstallMessageHandler(logHandler);

    // The system's language until the settings are read (StashService hands
    // `language` to Backend.setLanguage).
    backend.translations()->use(QStringLiteral("system"));

    QQmlApplicationEngine engine;
    // The QML's texts are redone when the language changes: the engine does
    // not do that by itself when a translator is swapped.
    backend.translations()->follow(&engine);
    engine.rootContext()->setContextProperty(QStringLiteral("Backend"), &backend);
    engine.rootContext()->setContextProperty(QStringLiteral("Sys"), backend.status());
    engine.rootContext()->setContextProperty(QStringLiteral("Tray"), backend.tray());
    engine.addImageProvider(QStringLiteral("appicon"), new AppIcons);
    engine.addImageProvider(QStringLiteral("trayicon"), new TrayIcons(backend.tray()));
    QObject::connect(&engine, &QQmlApplicationEngine::objectCreationFailed, &app,
                     [] { QCoreApplication::exit(2); }, Qt::QueuedConnection);
    engine.loadFromModule("TuckWin", "Main");

    int rc = app.exec();
    qInstallMessageHandler(nullptr);
    {
        std::lock_guard<std::mutex> g(s_logMx);
        s_log = nullptr;
    }
    CloseHandle(single);
    return rc;
}
