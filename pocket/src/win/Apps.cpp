#include "Apps.h"
#include "AppIcons.h"

#include <QDir>
#include <QDirIterator>
#include <QElapsedTimer>
#include <QFileSystemWatcher>
#include <QHash>
#include <QThread>
#include <QTimer>
#include <windows.h>
#include <knownfolders.h>
#include <propsys.h>
#include <shlobj.h>
#include <shobjidl.h>

namespace {

// Spelled out (as in propkey.h) so no GUID library is needed.
const PROPERTYKEY kTargetPath = { { 0xB9B4B3FC, 0x2B51, 0x4A42, { 0xB5, 0xD8, 0x32, 0x41, 0x46, 0xAF, 0xCF, 0x25 } }, 2 };
const PROPERTYKEY kFileDescription = { { 0x0CEF7D53, 0xFA64, 0x11D1, { 0xA2, 0x03, 0x00, 0x00, 0xF8, 0x1F, 0xED, 0xEE } }, 3 };
const PROPERTYKEY kComment = { { 0xF29F85E0, 0x4FF9, 0x1068, { 0xAB, 0x91, 0x08, 0x00, 0x2B, 0x27, 0xB3, 0xD9 } }, 6 };
const PROPERTYKEY kLinkDescription = { { 0x5CBF2787, 0x48CF, 0x4208, { 0xB9, 0x0E, 0xEE, 0x5E, 0x5D, 0x42, 0x02, 0x94 } }, 21 };

// System.AppUserModel.PackageFamilyName isn't in the SDK's propkey.h, so
// it's looked up by its canonical name. Only packaged apps have one, which
// makes it the reliable test: a classic AppUserModelID can be any string,
// and "!" in the id is only a convention of packaged ones.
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

struct ComScope
{
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    ~ComScope() { if (SUCCEEDED(hr)) CoUninitialize(); }
};

QString takeString(LPWSTR s)
{
    QString out;
    if (s) { out = QString::fromWCharArray(s); CoTaskMemFree(s); }
    return out;
}

QString displayName(IShellItem *item, SIGDN form)
{
    LPWSTR s = nullptr;
    return SUCCEEDED(item->GetDisplayName(form, &s)) ? takeString(s) : QString();
}

QString readString(IShellItem2 *item, const PROPERTYKEY &key)
{
    LPWSTR s = nullptr;
    return SUCCEEDED(item->GetString(key, &s)) ? takeString(s).trimmed() : QString();
}

QString knownFolder(REFKNOWNFOLDERID id)
{
    PWSTR p = nullptr;
    QString out;
    if (SUCCEEDED(SHGetKnownFolderPath(id, KF_FLAG_DEFAULT, nullptr, &p))) out = QString::fromWCharArray(p);
    CoTaskMemFree(p);
    return out;
}

// What a list of items says, for telling whether a fresh enumeration changed
// anything worth a changed() signal.
QString fingerprint(const QList<Item> &items)
{
    QString s;
    for (const Item &i : items) s += i.key + u'\x1f' + i.title + u'\x1f' + i.keywords.join(u' ') + u'\x1e';
    return s;
}

QSet<QString> entries(const QString &dir)
{
    const QStringList names = QDir(dir).entryList(QDir::Dirs | QDir::NoDotAndDotDot);
    return QSet<QString>(names.begin(), names.end());
}

} // namespace

bool Apps::isClutter(const QString &title, const QString &target)
{
    if (title.contains(QStringLiteral("uninstall"), Qt::CaseInsensitive)) return true;
    if (target.startsWith(QStringLiteral("http:"), Qt::CaseInsensitive)
        || target.startsWith(QStringLiteral("https:"), Qt::CaseInsensitive))
        return true;
    const QString file = target.section(u'\\', -1).toLower();
    // unins000.exe (Inno Setup), "uninstall X.exe", and msiexec, which a Start
    // menu shortcut only ever runs to remove or repair a product.
    if (file.startsWith(QStringLiteral("unins")) || file == QStringLiteral("msiexec.exe")) return true;
    static const QStringList docs = { QStringLiteral(".chm"), QStringLiteral(".htm"), QStringLiteral(".html"),
                                      QStringLiteral(".pdf"), QStringLiteral(".txt"), QStringLiteral(".rtf"),
                                      QStringLiteral(".md"), QStringLiteral(".xps"), QStringLiteral(".url") };
    for (const QString &ext : docs)
        if (file.endsWith(ext)) return true;
    return false;
}

QList<Item> Apps::enumerate()
{
    QElapsedTimer timer;
    timer.start();
    ComScope com;
    QList<Item> out;

    IShellItem *folder = nullptr;
    if (FAILED(SHGetKnownFolderItem(FOLDERID_AppsFolder, KF_FLAG_DEFAULT, nullptr, IID_PPV_ARGS(&folder)))) {
        qWarning("apps: no Apps folder");
        return out;
    }
    IEnumShellItems *it = nullptr;
    const HRESULT hr = folder->BindToHandler(nullptr, BHID_EnumItems, IID_PPV_ARGS(&it));
    folder->Release();
    if (FAILED(hr)) {
        qWarning("apps: can't enumerate the Apps folder (0x%08lx)", hr);
        return out;
    }

    QSet<QString> seen, keys;
    int skipped = 0;
    IShellItem *child = nullptr;
    while (it->Next(1, &child, nullptr) == S_OK) {
        Item item;
        item.kind = ItemKind::App;
        item.title = displayName(child, SIGDN_NORMALDISPLAY).trimmed();
        // An Apps folder item's parsing name relative to the folder is its id
        // (the AppUserModelID, or a path under a known-folder GUID), which is
        // what shell:AppsFolder\<id> takes back.
        const QString id = displayName(child, SIGDN_PARENTRELATIVEPARSING);
        IShellItem2 *i2 = nullptr;
        bool packaged = false;
        QString path;
        if (SUCCEEDED(child->QueryInterface(IID_PPV_ARGS(&i2)))) {
            packaged = !readString(i2, packageFamilyKey()).isEmpty();
            if (!packaged) {
                path = readString(i2, kTargetPath);
                // Shell folders (File Explorer, Control Panel, Run) target a
                // "::{CLSID}", which isn't a path anything else can use.
                if (path.startsWith(QStringLiteral("::"))) path.clear();
            }
            for (const PROPERTYKEY *k : { &kFileDescription, &kComment, &kLinkDescription }) {
                const QString d = readString(i2, *k);
                if (!d.isEmpty() && d.compare(item.title, Qt::CaseInsensitive) != 0 && !item.keywords.contains(d))
                    item.keywords.append(d);
            }
            i2->Release();
        }
        child->Release();
        child = nullptr;

        if (item.title.isEmpty() || id.isEmpty()) continue;
        if (isClutter(item.title, path) || isClutter(item.title, id)) { ++skipped; continue; }
        const QString same = item.title.toLower() + u'|' + (path.isEmpty() ? id : path).toLower();
        if (seen.contains(same) || keys.contains(id)) { ++skipped; continue; }
        seen.insert(same);
        keys.insert(id);

        // The program's own name finds it in any display language: "taskmgr",
        // "regedit", "cmd".
        const QString file = path.section(u'\\', -1);
        const int dot = file.lastIndexOf(u'.');
        if (dot > 0) {
            const QString ext = file.mid(dot + 1).toLower();
            const QString base = file.left(dot);
            if ((ext == QStringLiteral("exe") || ext == QStringLiteral("msc") || ext == QStringLiteral("cpl"))
                && base.compare(item.title, Qt::CaseInsensitive) != 0 && !item.keywords.contains(base, Qt::CaseInsensitive))
                item.keywords.append(base);
        }

        item.key = QStringLiteral("app:") + id;
        item.target = id;
        item.icon = pocket::AppIcons::appSource(id);
        item.data.insert(QStringLiteral("packaged"), packaged);
        if (!path.isEmpty()) item.data.insert(QStringLiteral("path"), QDir::toNativeSeparators(path));
        out.append(item);
    }
    it->Release();

    std::sort(out.begin(), out.end(), [](const Item &a, const Item &b) {
        return QString::localeAwareCompare(a.title, b.title) < 0;
    });
    qInfo("apps: %lld apps (%d left out) in %lld ms", qint64(out.size()), skipped, timer.elapsed());
    return out;
}

Apps::Apps(QObject *parent) : QObject(parent)
{
    m_watcher = new QFileSystemWatcher(this);
    m_debounce = new QTimer(this);
    m_debounce->setSingleShot(true);
    // Installers write a Start menu folder a file at a time; one refresh
    // after they settle.
    m_debounce->setInterval(1500);
    connect(m_debounce, &QTimer::timeout, this, [this] { watch(); refresh(); });
    m_packagesDebounce = new QTimer(this);
    m_packagesDebounce->setSingleShot(true);
    m_packagesDebounce->setInterval(3000);
    connect(m_packagesDebounce, &QTimer::timeout, this, &Apps::packagesMaybeChanged);
    connect(m_watcher, &QFileSystemWatcher::directoryChanged, this, [this](const QString &dir) {
        if (dir == m_packagesDir) m_packagesDebounce->start();
        else m_debounce->start();
    });
    // A package installed or removed for this user adds or removes its
    // folder under %LOCALAPPDATA%\Packages. Watching that one folder is far
    // cheaper than the package catalog's WinRT events, and its entries are
    // compared before anything is enumerated, since apps write inside their
    // own folders all the time.
    m_packagesDir = QDir::toNativeSeparators(knownFolder(FOLDERID_LocalAppData) + QStringLiteral("\\Packages"));
    m_packages = entries(m_packagesDir);
    watch();
    refresh();
}

Apps::~Apps()
{
    if (m_worker) {
        m_worker->disconnect(this);
        m_worker->wait();
        delete m_worker;
    }
}

void Apps::watch()
{
    QStringList dirs;
    for (const QString &root : { knownFolder(FOLDERID_Programs), knownFolder(FOLDERID_CommonPrograms) }) {
        if (root.isEmpty()) continue;
        dirs.append(QDir::toNativeSeparators(root));
        QDirIterator it(root, QDir::Dirs | QDir::NoDotAndDotDot, QDirIterator::Subdirectories);
        while (it.hasNext()) dirs.append(QDir::toNativeSeparators(it.next()));
    }
    if (QDir(m_packagesDir).exists()) dirs.append(m_packagesDir);
    QStringList fresh;
    const QStringList now = m_watcher->directories();
    for (const QString &d : std::as_const(dirs))
        if (!now.contains(d)) fresh.append(d);
    if (!fresh.isEmpty()) m_watcher->addPaths(fresh);
}

void Apps::packagesMaybeChanged()
{
    const QSet<QString> now = entries(m_packagesDir);
    if (now == m_packages) return;
    m_packages = now;
    refresh();
}

void Apps::refresh()
{
    if (m_worker) { m_again = true; return; }
    start();
}

void Apps::start()
{
    m_again = false;
    m_worker = QThread::create([this] { m_result = enumerate(); });
    m_worker->setObjectName(QStringLiteral("pocket apps"));
    connect(m_worker, &QThread::finished, this, &Apps::finished, Qt::QueuedConnection);
    m_worker->start(QThread::LowPriority);
}

void Apps::finished()
{
    m_worker->wait();
    delete m_worker;
    m_worker = nullptr;
    QList<Item> fresh = std::move(m_result);
    m_result.clear();
    const bool first = !m_loaded;
    m_loaded = true;
    if (first || fingerprint(fresh) != fingerprint(m_items)) {
        m_items = std::move(fresh);
        emit changed();
    }
    if (m_again) start();
}
