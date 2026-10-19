#include "Launcher.h"

#include <QClipboard>
#include <QDir>
#include <QDirIterator>
#include <QFileInfo>
#include <QGuiApplication>
#include <QStandardPaths>
#include <QUrl>
#include <chrono>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <windows.h>
#include <knownfolders.h>
#include <propsys.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.h>
#include <winrt/Windows.System.UserProfile.h>

namespace Launcher {

namespace {

const PROPERTYKEY kTargetPath = { { 0xB9B4B3FC, 0x2B51, 0x4A42, { 0xB5, 0xD8, 0x32, 0x41, 0x46, 0xAF, 0xCF, 0x25 } }, 2 };
const PROPERTYKEY kArguments = { { 0x436F2667, 0x14E2, 0x4FEB, { 0xB3, 0x0A, 0x14, 0x6C, 0x53, 0xB5, 0xB6, 0x74 } }, 100 };

const PROPERTYKEY &packageFamilyKey()
{
    static const PROPERTYKEY key = [] {
        PROPERTYKEY k{};
        if (FAILED(PSGetPropertyKeyFromName(L"System.AppUserModel.PackageFamilyName", &k)))
            k = { { 0x9F4C2855, 0x9F79, 0x4B39, { 0xA8, 0xD0, 0xE1, 0xD4, 0x2D, 0xE1, 0xD5, 0xF3 } }, 17 };
        return k;
    }();
    return key;
}

const wchar_t *w(const QString &s) { return reinterpret_cast<const wchar_t *>(s.utf16()); }

struct ComScope
{
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    ~ComScope() { if (SUCCEEDED(hr)) CoUninitialize(); }
};

QString knownFolder(REFKNOWNFOLDERID id)
{
    PWSTR p = nullptr;
    QString out;
    if (SUCCEEDED(SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, nullptr, &p))) out = QString::fromWCharArray(p);
    CoTaskMemFree(p);
    return out;
}

QString itemString(IShellItem *item, const PROPERTYKEY &key)
{
    QString s;
    IShellItem2 *i2 = nullptr;
    if (SUCCEEDED(item->QueryInterface(IID_PPV_ARGS(&i2)))) {
        LPWSTR v = nullptr;
        if (SUCCEEDED(i2->GetString(key, &v)) && v) { s = QString::fromWCharArray(v).trimmed(); CoTaskMemFree(v); }
        i2->Release();
    }
    return s;
}

QString itemName(IShellItem *item)
{
    LPWSTR v = nullptr;
    QString s;
    if (SUCCEEDED(item->GetDisplayName(SIGDN_NORMALDISPLAY, &v)) && v) { s = QString::fromWCharArray(v); CoTaskMemFree(v); }
    return s;
}

// What the Apps folder knows of an app, read on a worker.
struct AppInfo
{
    bool exists = false;
    bool packaged = false;
    QString title, target, arguments;
};

AppInfo appInfo(const QString &id)
{
    AppInfo a;
    IShellItem *item = nullptr;
    if (id.isEmpty() || FAILED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, w(id), IID_PPV_ARGS(&item)))) return a;
    a.exists = true;
    a.title = itemName(item);
    a.packaged = !itemString(item, packageFamilyKey()).isEmpty();
    if (!a.packaged) {
        a.target = itemString(item, kTargetPath);
        if (a.target.startsWith(QStringLiteral("::"))) a.target.clear();
        a.arguments = itemString(item, kArguments);
    }
    item->Release();
    return a;
}

// Runs work on a thread of its own with COM, and waits a moment for its
// answer: long enough for an ordinary launch to succeed or fail, short
// enough that the UI never notices. Still running after that (a UAC prompt,
// a dialog), it counts as started.
bool dispatch(const char *what, std::function<bool()> work)
{
    // We hold the user's input, so we may hand the foreground on; the
    // program we start then comes up in front instead of flashing on the
    // taskbar.
    AllowSetForegroundWindow(ASFW_ANY);
    struct State { std::mutex m; std::condition_variable cv; bool done = false, ok = false; };
    auto st = std::make_shared<State>();
    std::thread([st, what, work = std::move(work)] {
        bool ok = false;
        {
            ComScope com;
            ok = work();
        }
        if (!ok) qWarning("launcher: %s failed", what);
        std::lock_guard l(st->m);
        st->done = true;
        st->ok = ok;
        st->cv.notify_all();
    }).detach();
    std::unique_lock l(st->m);
    if (st->cv.wait_for(l, std::chrono::milliseconds(400), [&] { return st->done; })) return st->ok;
    return true;
}

// ShellExecuteEx, synchronous on its worker (SEE_MASK_NOASYNC: the thread
// ends right after, so the shell must be done with it), without the shell's
// own error boxes. The error, if any, goes to *error.
bool execute(const QString &file, const wchar_t *verb, const QString &params = {}, const QString &dir = {},
             int show = SW_SHOWNORMAL, DWORD *error = nullptr, PIDLIST_ABSOLUTE pidl = nullptr)
{
    SHELLEXECUTEINFOW sei{ sizeof(sei) };
    sei.fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI | (pidl ? SEE_MASK_INVOKEIDLIST : 0);
    sei.lpVerb = verb;
    sei.lpFile = file.isEmpty() ? nullptr : w(file);
    sei.lpParameters = params.isEmpty() ? nullptr : w(params);
    sei.lpDirectory = dir.isEmpty() ? nullptr : w(dir);
    sei.lpIDList = pidl;
    sei.nShow = show;
    const bool ok = ShellExecuteExW(&sei);
    if (error) *error = ok ? 0 : GetLastError();
    return ok;
}

bool openWithDialog(const QString &path)
{
    OPENASINFO info{};
    info.pcszFile = w(path);
    info.oaifInFlags = OAIF_ALLOW_REGISTRATION | OAIF_REGISTER_EXT | OAIF_EXEC;
    return SUCCEEDED(SHOpenWithDialog(nullptr, &info));
}

bool selectInExplorer(const QString &path)
{
    PIDLIST_ABSOLUTE pidl = nullptr;
    if (FAILED(SHParseDisplayName(w(QDir::toNativeSeparators(path)), nullptr, &pidl, 0, nullptr))) return false;
    const bool ok = SUCCEEDED(SHOpenFolderAndSelectItems(pidl, 0, nullptr, 0));
    CoTaskMemFree(pidl);
    return ok;
}

// A folder as one quoted argument for programs that split their command
// line the C runtime's way (wt, Code): a trailing backslash would escape the
// closing quote, so a root such as C:\ goes as C:\. instead.
QString quotedDir(QString dir)
{
    dir = QDir::toNativeSeparators(dir);
    if (dir.endsWith(u'\\')) dir += u'.';
    return u'"' + dir + u'"';
}

bool runCommand(const Command &c)
{
    if (c.program.isEmpty()) return false;
    // A .cmd (code.cmd) would flash a console window; it only starts the
    // real program, so its console stays hidden.
    const bool script = c.program.endsWith(QStringLiteral(".cmd"), Qt::CaseInsensitive)
                        || c.program.endsWith(QStringLiteral(".bat"), Qt::CaseInsensitive);
    return execute(c.program, L"open", c.arguments, c.directory, script ? SW_HIDE : SW_SHOWNORMAL);
}

bool sameFile(const QString &a, const QString &b)
{
    return QDir::cleanPath(QDir::fromNativeSeparators(a)).compare(QDir::cleanPath(QDir::fromNativeSeparators(b)), Qt::CaseInsensitive) == 0;
}

QString regDefault(HKEY root, const wchar_t *subkey)
{
    wchar_t buf[MAX_PATH * 2];
    DWORD size = sizeof(buf);
    if (RegGetValueW(root, subkey, nullptr, RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, nullptr, buf, &size) != ERROR_SUCCESS) return {};
    return QString::fromWCharArray(buf).remove(u'"').trimmed();
}

} // namespace

bool openApp(const QString &parsingName, bool admin)
{
    if (parsingName.isEmpty()) return false;
    return dispatch(admin ? "open app as administrator" : "open app", [parsingName, admin] {
        // Through the Apps folder item itself rather than a
        // "shell:AppsFolder\..." string: the same launch, without the shell
        // parsing an id that may hold a path.
        IShellItem *item = nullptr;
        if (FAILED(SHCreateItemInKnownFolder(FOLDERID_AppsFolder, 0, w(parsingName), IID_PPV_ARGS(&item)))) return false;
        PIDLIST_ABSOLUTE pidl = nullptr;
        const HRESULT hr = SHGetIDListFromObject(item, &pidl);
        item->Release();
        if (FAILED(hr)) return false;
        DWORD error = 0;
        bool ok = execute({}, admin ? L"runas" : nullptr, {}, {}, SW_SHOWNORMAL, &error, pidl);
        CoTaskMemFree(pidl);
        if (ok || !admin || error == ERROR_CANCELLED) return ok;
        // The item has no "runas" (packaged apps, some shortcuts): the
        // shortcut's program, elevated, else the app as it is.
        const AppInfo a = appInfo(parsingName);
        if (!a.target.isEmpty() && QFileInfo::exists(a.target)) {
            ok = execute(a.target, L"runas", a.arguments, QFileInfo(a.target).absolutePath(), SW_SHOWNORMAL, &error);
            if (ok || error == ERROR_CANCELLED) return ok;
        }
        return execute(QStringLiteral("shell:AppsFolder\\") + parsingName, nullptr);
    });
}

bool openPath(const QString &path)
{
    if (path.isEmpty()) return false;
    return dispatch("open path", [path] {
        DWORD error = 0;
        if (execute(QDir::toNativeSeparators(path), nullptr, {}, {}, SW_SHOWNORMAL, &error)) return true;
        // Nothing opens this kind of file yet: ask, as Explorer would.
        if (error == ERROR_NO_ASSOCIATION) return openWithDialog(QDir::toNativeSeparators(path));
        return false;
    });
}

bool openWith(const QString &path)
{
    if (path.isEmpty()) return false;
    return dispatch("open with", [path] { return openWithDialog(QDir::toNativeSeparators(path)); });
}

bool showInFolder(const QString &path)
{
    if (path.isEmpty()) return false;
    return dispatch("show in folder", [path] { return selectInExplorer(path); });
}

bool openAppLocation(const QString &parsingName)
{
    if (parsingName.isEmpty()) return false;
    return dispatch("open app location", [parsingName] {
        const QString lnk = shortcutFor(parsingName);
        if (!lnk.isEmpty()) return selectInExplorer(lnk);
        const AppInfo a = appInfo(parsingName);
        if (a.packaged || a.target.isEmpty() || !QFileInfo::exists(a.target)) return false;
        return selectInExplorer(a.target);
    });
}

bool openUri(const QString &uri)
{
    // At least two letters of scheme: "C:" is a drive, not a URI.
    const int colon = uri.indexOf(u':');
    if (colon < 2) return false;
    return dispatch("open uri", [uri] { return execute(uri, nullptr); });
}

bool openInTerminal(const QString &folder)
{
    if (folder.isEmpty()) return false;
    const Command c = terminalCommand(folder);
    return dispatch("open in terminal", [c] { return QFileInfo(c.directory).isDir() && runCommand(c); });
}

bool openInVSCode(const QString &folder)
{
    if (folder.isEmpty()) return false;
    const Command c = vsCodeCommand(folder);
    if (c.program.isEmpty()) return false;
    return dispatch("open in VS Code", [c] { return runCommand(c); });
}

void copyText(const QString &text)
{
    QGuiApplication::clipboard()->setText(text);
}

bool setDesktopWallpaper(const QString &path)
{
    if (path.isEmpty()) return false;
    const QString p = QDir::toNativeSeparators(path);
    return dispatch("set desktop wallpaper", [p] {
        if (!QFileInfo::exists(p)) return false;
        // The shell's own interface: one call covers every monitor, and the
        // fit (fill, fit, span ...) stays as the user chose it.
        IDesktopWallpaper *dw = nullptr;
        if (FAILED(CoCreateInstance(CLSID_DesktopWallpaper, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&dw)))) return false;
        const bool ok = SUCCEEDED(dw->SetWallpaper(nullptr, w(p)));
        dw->Release();
        return ok;
    });
}

bool setLockScreen(const QString &path)
{
    if (path.isEmpty()) return false;
    const QString p = QDir::toNativeSeparators(path);
    return dispatch("set lock screen", [p] {
        if (!QFileInfo::exists(p)) return false;
        // WinRT's LockScreen. Its async calls may not be waited on in the
        // worker's single-threaded apartment, so they run on a thread of
        // their own in the multithreaded one.
        bool ok = false;
        std::thread([&] {
            winrt::init_apartment(winrt::apartment_type::multi_threaded);
            try {
                const auto file = winrt::Windows::Storage::StorageFile::GetFileFromPathAsync(
                    winrt::hstring(reinterpret_cast<const wchar_t *>(p.utf16()))).get();
                winrt::Windows::System::UserProfile::LockScreen::SetImageFileAsync(file).get();
                ok = true;
            } catch (const winrt::hresult_error &e) {
                qWarning("launcher: lock screen: 0x%08x", static_cast<unsigned>(e.code().value));
            }
            winrt::uninit_apartment();
        }).join();
        return ok;
    });
}

QString terminalPath()
{
    // wt.exe is an app execution alias in %LOCALAPPDATA%\Microsoft\WindowsApps,
    // which is on PATH unless someone took it off.
    QString wt = QStandardPaths::findExecutable(QStringLiteral("wt"));
    if (wt.isEmpty()) {
        const QString alias = knownFolder(FOLDERID_LocalAppData) + QStringLiteral("\\Microsoft\\WindowsApps\\wt.exe");
        if (QFileInfo::exists(alias)) wt = alias;
    }
    return QDir::toNativeSeparators(wt);
}

Command terminalCommand(const QString &folder)
{
    Command c;
    c.directory = QDir::toNativeSeparators(folder);
    const QString wt = terminalPath();
    if (!wt.isEmpty()) {
        c.program = wt;
        // wt splits its command line into commands at ";", even inside quotes.
        QString dir = quotedDir(folder);
        dir.replace(u';', QStringLiteral("\\;"));
        c.arguments = QStringLiteral("-d ") + dir;
        return c;
    }
    const QString comspec = qEnvironmentVariable("ComSpec");
    c.program = comspec.isEmpty() ? QStringLiteral("cmd.exe") : comspec;
    // cmd reads its command line as it is, so the plain quoted folder works
    // here; the working directory alone would do too, but not across drives
    // for an old cmd that was started elsewhere.
    c.arguments = QStringLiteral("/K cd /d \"") + c.directory + u'"';
    return c;
}

QString vsCodePath()
{
    // The installers' own places first (user, then machine), then App Paths,
    // then whatever "code" PATH has: that is bin\code.cmd, next to which (one
    // level up) Code.exe sits.
    const QStringList guesses = {
        knownFolder(FOLDERID_UserProgramFiles) + QStringLiteral("\\Microsoft VS Code\\Code.exe"),
        knownFolder(FOLDERID_ProgramFiles) + QStringLiteral("\\Microsoft VS Code\\Code.exe"),
        regDefault(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\code.exe"),
        regDefault(HKEY_LOCAL_MACHINE, L"Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\code.exe"),
    };
    for (const QString &g : guesses)
        if (!g.isEmpty() && QFileInfo(g).isFile()) return QDir::toNativeSeparators(g);
    const QString cmd = QStandardPaths::findExecutable(QStringLiteral("code"));
    if (cmd.isEmpty()) return {};
    const QFileInfo exe(QFileInfo(cmd).absolutePath() + QStringLiteral("/../Code.exe"));
    return QDir::toNativeSeparators(exe.isFile() ? exe.canonicalFilePath() : cmd);
}

Command vsCodeCommand(const QString &folder)
{
    Command c;
    c.program = vsCodePath();
    if (c.program.isEmpty()) return c;
    c.arguments = quotedDir(folder);
    c.directory = QDir::toNativeSeparators(folder);
    return c;
}

QString shortcutFor(const QString &parsingName)
{
    ComScope com;
    const AppInfo a = appInfo(parsingName);
    if (!a.exists || a.packaged) return {};
    QStringList links;
    for (const QString &root : { knownFolder(FOLDERID_Programs), knownFolder(FOLDERID_CommonPrograms) }) {
        if (root.isEmpty()) continue;
        QDirIterator it(root, { QStringLiteral("*.lnk") }, QDir::Files, QDirIterator::Subdirectories);
        while (it.hasNext()) links.append(QDir::toNativeSeparators(it.next()));
    }
    auto targetOf = [](const QString &lnk, QString *name) {
        QString t;
        IShellItem *item = nullptr;
        if (SUCCEEDED(SHCreateItemFromParsingName(w(lnk), nullptr, IID_PPV_ARGS(&item)))) {
            t = itemString(item, kTargetPath);
            if (name) *name = itemName(item);
            item->Release();
        }
        return t;
    };
    // By file name, which is the title for most shortcuts and costs nothing.
    for (const QString &l : std::as_const(links)) {
        if (QFileInfo(l).completeBaseName().compare(a.title, Qt::CaseInsensitive) != 0) continue;
        if (a.target.isEmpty() || sameFile(targetOf(l, nullptr), a.target)) return l;
    }
    if (a.target.isEmpty()) return {};
    // By target; a shortcut whose shown (perhaps translated) name is the
    // title wins among several to one program (the Visual Studio prompts all
    // run cmd.exe).
    QString first;
    for (const QString &l : std::as_const(links)) {
        QString name;
        if (!sameFile(targetOf(l, &name), a.target)) continue;
        if (name.compare(a.title, Qt::CaseInsensitive) == 0) return l;
        if (first.isEmpty()) first = l;
    }
    return first;
}

} // namespace Launcher
