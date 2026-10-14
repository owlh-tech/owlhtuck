#include "RecentFiles.h"

#include "core/Paths.h"

#include <QDir>
#include <QFileInfo>
#include <QHash>
#include <QSet>
#include <algorithm>
#include <memory>

#include <objbase.h>
#include <shlobj.h>
#include <shobjidl.h>

namespace {

constexpr int kMax = 200;

QString recentFolder()
{
    PWSTR p = nullptr;
    QString out;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Recent, KF_FLAG_DEFAULT, nullptr, &p)))
        out = QDir::toNativeSeparators(QString::fromWCharArray(p));
    CoTaskMemFree(p);
    if (out.isEmpty())
        out = QDir::toNativeSeparators(qEnvironmentVariable("APPDATA") + QStringLiteral("/Microsoft/Windows/Recent"));
    return out;
}

const wchar_t *wstr(const QString &s) { return reinterpret_cast<const wchar_t *>(s.utf16()); }

// Network locations are never touched: an offline server or a disconnected
// mapped drive can take many seconds to answer. Drive types are looked up
// once per letter.
bool isNetwork(const QString &path, QHash<QChar, bool> &drives)
{
    if (path.startsWith(QStringLiteral("\\\\"))) return true;
    if (path.size() < 2 || path[1] != QLatin1Char(':')) return true;   // nothing we can check safely
    const QChar letter = path[0].toUpper();
    auto it = drives.find(letter);
    if (it == drives.end()) {
        const QString root = QString(letter) + QStringLiteral(":\\");
        it = drives.insert(letter, GetDriveTypeW(wstr(root)) == DRIVE_REMOTE);
    }
    return *it;
}

struct Link
{
    QString path;
    QDateTime when;
};

// The .lnk files themselves, newest first by their own time: Windows rewrites
// a target's .lnk each time it is opened. Not QDir: Qt treats a .lnk as a
// symlink, so it reports the target's time, files a shortcut to a folder
// under directories and hides one whose target is gone.
QList<Link> shortcuts(const QString &folder)
{
    QList<Link> out;
    WIN32_FIND_DATAW fd{};
    HANDLE h = FindFirstFileExW(wstr(folder + QStringLiteral("\\*.lnk")), FindExInfoBasic, &fd,
                                FindExSearchNameMatch, nullptr, FIND_FIRST_EX_LARGE_FETCH);
    if (h == INVALID_HANDLE_VALUE) return out;
    do {
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) continue;
        const qint64 ticks = (qint64(fd.ftLastWriteTime.dwHighDateTime) << 32) | fd.ftLastWriteTime.dwLowDateTime;
        const qint64 ms = (ticks - 116444736000000000LL) / 10000;   // FILETIME counts 100 ns from 1601
        out.append({ folder + QLatin1Char('\\') + QString::fromWCharArray(fd.cFileName),
                     QDateTime::fromMSecsSinceEpoch(ms) });
    } while (FindNextFileW(h, &fd));
    FindClose(h);
    std::stable_sort(out.begin(), out.end(), [](const Link &a, const Link &b) { return a.when > b.when; });
    return out;
}

// Runs on the worker thread.
QList<Item> scan(const QString &folder, const QString &home, const QThread *self)
{
    QList<Item> out;
    const QList<Link> links = shortcuts(folder);
    if (links.isEmpty()) return out;

    const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    IShellLinkW *link = nullptr;
    IPersistFile *file = nullptr;
    if (SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link))))
        link->QueryInterface(IID_PPV_ARGS(&file));

    if (file) {
        QSet<QString> seen;
        QHash<QChar, bool> drives;
        std::unique_ptr<wchar_t[]> buf(new wchar_t[32768]);
        std::unique_ptr<wchar_t[]> expanded(new wchar_t[32768]);
        for (const Link &lnk : links) {
            if (out.size() >= kMax || self->isInterruptionRequested()) break;
            if (FAILED(file->Load(wstr(lnk.path), STGM_READ))) continue;
            // GetPath only reads what the shortcut stores; Resolve() would go
            // looking for a moved target, possibly on the network, possibly with UI.
            WIN32_FIND_DATAW fd{};
            buf[0] = 0;
            if (link->GetPath(buf.get(), 32768, &fd, SLGP_RAWPATH) != S_OK || !buf[0]) continue;   // not a file system item
            QString path = QString::fromWCharArray(buf.get());
            if (path.contains(QLatin1Char('%'))) {   // the raw form keeps %USERPROFILE% and the like
                const DWORD n = ExpandEnvironmentStringsW(buf.get(), expanded.get(), 32768);
                if (n > 0 && n <= 32768) path = QString::fromWCharArray(expanded.get());
            }
            path = QDir::toNativeSeparators(path);
            if (path.size() < 3) continue;

            const QString id = path.toLower();
            if (seen.contains(id)) continue;
            seen.insert(id);

            bool folder = fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY;
            if (!isNetwork(path, drives)) {
                const DWORD attr = GetFileAttributesW(wstr(path));
                if (attr == INVALID_FILE_ATTRIBUTES) continue;   // gone
                folder = attr & FILE_ATTRIBUTE_DIRECTORY;
            }
            Item it = pathItem(path, folder, home);
            it.data.insert(QStringLiteral("when"), lnk.when);
            out.append(it);
        }
    }

    if (file) file->Release();
    if (link) link->Release();
    if (SUCCEEDED(init)) CoUninitialize();
    return out;
}

bool sameItems(const QList<Item> &a, const QList<Item> &b)
{
    if (a.size() != b.size()) return false;
    for (qsizetype i = 0; i < a.size(); ++i)
        if (a[i].key != b[i].key || a[i].data != b[i].data || a[i].kind != b[i].kind) return false;
    return true;
}

} // namespace

RecentFiles::RecentFiles(QObject *parent) : RecentFiles(recentFolder(), parent) {}

RecentFiles::RecentFiles(const QString &folder, QObject *parent)
    : QObject(parent), m_folder(QDir::toNativeSeparators(folder))
{
    // Opening one file rewrites its .lnk and the jump list files next to it,
    // in a burst; one scan after the burst is enough.
    m_settle.setSingleShot(true);
    m_settle.setInterval(1000);
    connect(&m_settle, &QTimer::timeout, this, &RecentFiles::refresh);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, [this] {
        if (m_loaded) m_settle.start();
    });
    if (QFileInfo(m_folder).isDir()) m_watcher.addPath(m_folder);
}

RecentFiles::~RecentFiles()
{
    // The worker stops between shortcuts. If it is stuck in one anyway it is
    // left to finish on its own (it deletes itself), rather than holding up quit.
    if (m_worker) {
        m_worker->requestInterruption();
        m_worker->wait(1000);
    }
}

void RecentFiles::refresh()
{
    if (m_worker) {
        m_again = true;
        return;
    }
    auto result = std::make_shared<QList<Item>>();
    const QString folder = m_folder;
    const QString home = QDir::homePath();
    QThread *t = QThread::create([result, folder, home] { *result = scan(folder, home, QThread::currentThread()); });
    m_worker = t;
    connect(t, &QThread::finished, t, &QObject::deleteLater);
    // Queued back to this object's thread; dropped if this object is gone.
    connect(t, &QThread::finished, this, [this, result] { finished(*result); });
    t->start(QThread::LowPriority);
}

QList<Item> RecentFiles::items() const
{
    return m_items;
}

void RecentFiles::finished(const QList<Item> &items)
{
    m_worker = nullptr;
    const bool first = !m_loaded;
    m_loaded = true;
    if (first || !sameItems(items, m_items)) {
        m_items = items;
        emit changed();
    }
    if (m_again) {
        m_again = false;
        refresh();
    }
}
