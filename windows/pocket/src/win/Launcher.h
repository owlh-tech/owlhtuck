#pragma once

#include <QString>

// Opening things. Every launch lets the launched program take the
// foreground (Pocket holds the user's input when it launches), and runs on a
// short-lived worker thread so the UI thread never waits on the shell: a
// call waits a moment for the worker's answer and returns it, so an ordinary
// failure (no such app, no such file, no handler) comes back as false. A
// launch still busy after that moment, such as a UAC prompt or the Open with
// dialog waiting on the user, counts as started and returns true; if it then
// fails, the failure is only logged.
namespace Launcher {

// shell:AppsFolder\<id>, which launches classic and packaged apps alike.
// admin: the "runas" verb. Packaged apps mostly can't be elevated; for those
// (and any classic app whose Apps folder item refuses "runas") it runs the
// shortcut's target elevated where there is one, else opens the app normally.
bool openApp(const QString &parsingName, bool admin = false);
bool openPath(const QString &path);                  // the default verb
bool openWith(const QString &path);                  // the Open with dialog
bool showInFolder(const QString &path);              // Explorer with the item selected
// A classic app: its Start menu shortcut, selected in Explorer (as Start's
// own "Open file location" does), else its program file. A packaged app has
// no location the user can open (WindowsApps is locked away), so it returns
// false and does nothing; a caller should not offer it for one.
bool openAppLocation(const QString &parsingName);
bool openUri(const QString &uri);                    // ms-settings:, https:, mailto: ...
bool openInTerminal(const QString &folder);          // Windows Terminal (wt -d), else cmd
bool openInVSCode(const QString &folder);            // false if VS Code isn't installed
void copyText(const QString &text);
bool setDesktopWallpaper(const QString &path);       // every monitor, keeping the fit setting
bool setLockScreen(const QString &path);             // the lock screen's picture

// What openInTerminal and openInVSCode run, worked out without running
// anything; for tests and for deciding whether to offer the action.
struct Command
{
    QString program;      // empty: nothing to run
    QString arguments;    // one command line, quoted as the program expects
    QString directory;    // the working directory
};
Command terminalCommand(const QString &folder);
Command vsCodeCommand(const QString &folder);
QString vsCodePath();     // Code.exe (or code.cmd), empty if not installed
QString terminalPath();   // wt.exe, empty if Windows Terminal isn't installed

// The .lnk in a Start menu Programs folder that a classic app's Apps folder
// item comes from: by name first, then by target. Empty for packaged apps and
// when there is none. Blocking (reads shortcuts); not for the UI thread.
QString shortcutFor(const QString &parsingName);

} // namespace Launcher
