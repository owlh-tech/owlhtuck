#include "Pocket.h"

#include "core/Actions.h"
#include "core/Calc.h"
#include "core/Currency.h"
#include "core/Emoji.h"
#include "core/Favicons.h"
#include "core/FilePeek.h"
#include "core/History.h"
#include "core/Matcher.h"
#include "core/Hotkey.h"
#include "core/Paths.h"
#include "core/PageTitles.h"
#include "core/Pins.h"
#include "core/Ranker.h"
#include "core/RatesFeed.h"
#include "core/Settings.h"
#include "core/Units.h"
#include "core/Url.h"
#include "ui/EmojiImages.h"
#include "ui/ItemModel.h"
#include "win/AppIcons.h"
#include "win/Apps.h"
#include "win/ClipboardHistory.h"
#include "win/Desktop.h"
#include "win/DrawMode.h"
#include "win/DwmThumb.h"
#include "win/HotkeyWin.h"
#include "win/Instance.h"
#include "win/Launcher.h"
#include "win/Power.h"
#include "win/PreviewHost.h"
#include "win/RecentFiles.h"
#include "win/SettingsPages.h"
#include "win/Surface.h"
#include "win/SystemInfo.h"
#include "win/Thumbs.h"
#include "win/Windows.h"

#include <QAbstractNativeEventFilter>
#include <QCursor>
#include <QDir>
#include <QGuiApplication>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QLocale>
#include <QQmlComponent>
#include <QRegularExpression>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QSet>
#include <QUrl>
#include <QtConcurrent/QtConcurrentRun>
#include <QtQml/qqmlextensionplugin.h>

Q_IMPORT_QML_PLUGIN(PocketPlugin)

namespace {

// Windows says "ImmersiveColorSet" in a WM_SETTINGCHANGE to every top-level
// window when the mode, the accent or transparency effects change. Pocket's
// window is one, even while hidden.
class ThemeWatch : public QAbstractNativeEventFilter
{
public:
    explicit ThemeWatch(std::function<void()> changed) : m_changed(std::move(changed)) {}
    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *) override
    {
        if (type != "windows_generic_MSG") return false;
        auto *m = static_cast<MSG *>(message);
        if (m->message == WM_SETTINGCHANGE && m->lParam
            && lstrcmpiW(reinterpret_cast<LPCWSTR>(m->lParam), L"ImmersiveColorSet") == 0)
            m_changed();
        return false;
    }

private:
    std::function<void()> m_changed;
};

QString home()
{
    return QDir::toNativeSeparators(QDir::homePath());
}

HWND hwndOf(const Item &item)
{
    return HWND(quintptr(item.target.toULongLong(nullptr, 16)));
}

QString bytesText(quint64 b)
{
    return QLocale(QLocale::English).formattedDataSize(qint64(b), 1, QLocale::DataSizeTraditionalFormat);
}

QString uptimeText(qint64 ms)
{
    qint64 m = ms / 60000;
    qint64 d = m / (60 * 24), h = (m / 60) % 24;
    m %= 60;
    if (d > 0) return QStringLiteral("%1 d %2 h").arg(d).arg(h);
    if (h > 0) return QStringLiteral("%1 h %2 min").arg(h).arg(m);
    return QStringLiteral("%1 min").arg(m);
}

// A Markdown preview shows text only: an image there could be fetched from
// anywhere the file says.
QString withoutImages(QString md)
{
    static const QRegularExpression image(QStringLiteral(R"(!\[[^\]]*\]\([^)]*\))"));
    static const QRegularExpression html(QStringLiteral(R"(<img\b[^>]*>)"), QRegularExpression::CaseInsensitiveOption);
    return md.remove(image).remove(html);
}

QString initials(const QString &name)
{
    QString out;
    for (const QString &w : name.split(u' ', Qt::SkipEmptyParts)) {
        out += w[0].toUpper();
        if (out.size() == 2) break;
    }
    return out.isEmpty() ? QStringLiteral("?") : out;
}

} // namespace

QString Pocket::settingsDir()
{
    return QDir::fromNativeSeparators(qEnvironmentVariable("APPDATA")) + QStringLiteral("/pocket");
}

QString Pocket::stateDir()
{
    return QDir::fromNativeSeparators(qEnvironmentVariable("LOCALAPPDATA")) + QStringLiteral("/pocket");
}

Pocket::Pocket(QQmlEngine *engine, PocketHost *host)
    : m_engine(engine)
    , m_host(host)
    , m_settings(new Settings(settingsDir() + QStringLiteral("/settings.json"), this))
    , m_hotkey(new HotkeyWin(this))
    , m_history(new History(stateDir() + QStringLiteral("/history.json"), this))
    , m_seedPins(!QFile::exists(stateDir() + QStringLiteral("/pins.json")))
    , m_pinStore(new Pins(stateDir() + QStringLiteral("/pins.json"), this))
    , m_appIndex(new Apps(this))
    , m_recentFiles(new RecentFiles(this))
    , m_rates(new RatesFeed(stateDir() + QStringLiteral("/rates.json"), this))
    , m_favicons(new Favicons(stateDir() + QStringLiteral("/favicons"), this))
    , m_titles(new PageTitles(this))
    , m_clips(new ClipboardHistory(stateDir() + QStringLiteral("/clips"), this))
    , m_results(new ItemModel(this))
    , m_pins(new ItemModel(this))
    , m_recent(new ItemModel(this))
    , m_apps(new ItemModel(this))
{
    QQmlEngine::setObjectOwnership(this, QQmlEngine::CppOwnership);
    QDir().mkpath(stateDir());
    place();
    connect(m_hotkey, &HotkeyWin::pressed, this, &Pocket::toggle);
    connect(m_settings, &Settings::changed, this, &Pocket::applyHotkey);
    applyHotkey();

    pocket::AppIcons::install(engine);
    engine->addImageProvider(QStringLiteral("pocket-thumb"), new Thumbs);
    engine->addImageProvider(QStringLiteral("pocket-windowicon"), new WindowIcons);
    engine->addImageProvider(QStringLiteral("pocket-emoji"), new EmojiImages);

    m_settingsPages = settingsPages();
    m_systemCommands = systemCommands();
    // The lists fill in from their workers; a search typed before then
    // runs again when they arrive.
    auto refreshAll = [this] {
        rebuildStart();
        if (!m_query.isEmpty()) search(m_query, true);
    };
    connect(m_appIndex, &Apps::changed, this, [this] { seedPins(); });
    connect(m_appIndex, &Apps::changed, this, refreshAll);
    connect(m_recentFiles, &RecentFiles::changed, this, refreshAll);
    connect(m_pinStore, &Pins::changed, this, refreshAll);
    connect(m_history, &History::changed, this, [this] { rebuildStart(); });
    connect(m_rates, &RatesFeed::changed, this, [this] { if (!m_query.isEmpty()) search(m_query, true); });
    connect(m_favicons, &Favicons::ready, this, refreshAll);
    connect(m_clips, &ClipboardHistory::changed, this, [this] { if (m_mode == u"clip") search(m_query, true); });
    connect(m_clips, &ClipboardHistory::activated, this, [](bool ok) {
        if (!ok) qWarning() << "pocket: the clipboard entry could not be made current";
    });
    // A pinned site's page title names its tile; one that could not be
    // reached is asked again at the next start.
    connect(m_titles, &PageTitles::done, this, [this](const QString &url, const QString &title, bool answered) {
        if (answered) m_pinStore->setPageTitle(QStringLiteral("url:") + url, title);
    });
    // Pinned sites from before their icon was fetched, or their title looked up.
    for (const Item &it : m_pinStore->items())
        if (it.kind == ItemKind::Url) fetchSite(it);
    m_recentFiles->refresh();      // Apps starts itself
    m_rates->refreshIfStale();
    // The first of each is the slow one (tables, caches): pay for it now
    // rather than on the first open or the first keystroke.
    (void)QtConcurrent::run([] { foldForMatch(QString()); });
    (void)QtConcurrent::run([] { emojiList(); });   // the picker's data, read before "e " is typed
    refreshWindows();
    refreshProfile();
    (void)QtConcurrent::run([] { readStats(); });

    m_statsTimer.setInterval(3000);
    connect(&m_statsTimer, &QTimer::timeout, this, &Pocket::refreshStats);
    // Live changes of the mode, the accent or transparency repaint an open
    // Pocket in place; a closed one reads them again at its next open anyway.
    m_themeDelay.setSingleShot(true);
    m_themeDelay.setInterval(100);
    connect(&m_themeDelay, &QTimer::timeout, this, &Pocket::themeChanged);
    m_themeWatch = new ThemeWatch([this] { m_themeDelay.start(); });
    qApp->installNativeEventFilter(m_themeWatch);
    m_handlerDelay.setSingleShot(true);
    m_handlerDelay.setInterval(250);
    connect(&m_handlerDelay, &QTimer::timeout, this, [this] {
        if (m_handler && !m_handlerPath.isEmpty()) m_handler->show(m_handlerPath, m_previewRect);
    });

    QQmlComponent c(engine, QStringLiteral("Pocket"), QStringLiteral("PocketWindow"));
    QObject *o = c.createWithInitialProperties({ { QStringLiteral("pocket"), QVariant::fromValue(this) } });
    m_window = qobject_cast<QQuickWindow *>(o);
    if (!m_window) {
        qCritical() << "pocket: the window did not load:" << c.errorString();
        delete o;
        return;
    }
    new pocket::Surface(m_window);
    m_window->installEventFilter(this);
    m_thumb = new DwmThumb(m_window, this);
    m_handler = new PreviewHost(m_window, this);
    connect(m_handler, &PreviewHost::failed, this, [this] {
        m_preview.insert(QStringLiteral("handler"), false);
        emit previewChanged();
    });
    // Hosted: a later pocket.exe finds this one and hands it its command
    // rather than starting a second Pocket.
    if (m_host) {
        m_commands = new Instance::CommandWindow(Instance::kHostedClass, this);
        connect(m_commands, &Instance::CommandWindow::received, this, &Pocket::command);
    }
    rebuildStart();
}

Pocket::~Pocket()
{
    // Closed first, so the window losing the focus as it goes asks nothing
    // of a Pocket that is half gone.
    m_open = false;
    setPointerAwake(true);           // a host that drops Pocket keeps its pointer
    if (m_window) m_window->disconnect(this);
    delete m_window;
    qApp->removeNativeEventFilter(m_themeWatch);
    delete m_themeWatch;
}

QObject *Pocket::results() const { return m_results; }
QObject *Pocket::pins() const { return m_pins; }
QObject *Pocket::recent() const { return m_recent; }
QObject *Pocket::apps() const { return m_apps; }

void Pocket::applyHotkey()
{
    QString spec = m_hotkeyOverride.isEmpty() ? m_settings->hotkey() : m_hotkeyOverride;
    auto h = parseHotkey(spec);
    QString text;
    if (!h) {
        qWarning() << "pocket: not a hotkey:" << spec;
        m_hotkey->clear();
    } else if (!m_hotkey->set(*h)) {
        qWarning() << "pocket: the hotkey" << spec << "is taken by another app";
    } else {
        text = ::hotkeyText(*h);
        qInfo() << "pocket: hotkey" << spec;
    }
    if (text != m_hotkeyText) {
        m_hotkeyText = text;
        emit hotkeyChanged();
    }
}

void Pocket::setHotkey(const QString &spec)
{
    m_hotkeyOverride = spec.trimmed();
    applyHotkey();
}

void Pocket::setMotion(bool on)
{
    m_hostMotion = on;
    emit placed();
}

void Pocket::forceLight(std::optional<bool> light)
{
    m_forcedLight = light;
    themeChanged();
}

// Read at every open: the monitor, its scale, the mode, the accent and the
// transparency switch can all have changed while Pocket was closed. The
// monitor is the one it opened on last (Desktop falls back to the primary).
void Pocket::place()
{
    m_area = Desktop::workArea(m_monitor);
    m_scale = Desktop::scale(m_monitor);
    m_light = m_forcedLight.value_or(Desktop::lightOn());
    DrawMode::setLight(m_light);
    m_accent = Desktop::accentColor(m_light);
    m_transparency = Desktop::transparencyOn();
    m_motion = Desktop::animationsOn();
    m_results->setAccent(m_accent);
    emit placed();
}

// Windows changed its mode, accent or transparency: everything Pocket draws
// follows now, open or not.
void Pocket::themeChanged()
{
    place();
    pocket::Surface::refreshAll();
    // Matches in the results are drawn in the accent.
    if (m_open && !m_query.isEmpty()) search(m_query, true);
}

// The pointer hides while Pocket is driven by keys. Only the pointer's own
// moves wake it: Qt also sends a hover when the window appears under a
// resting pointer, and that one has not moved.
bool Pocket::eventFilter(QObject *watched, QEvent *event)
{
    if (watched == m_window && !m_pointerAwake) {
        switch (event->type()) {
        case QEvent::MouseButtonPress:
        case QEvent::Wheel:
            setPointerAwake(true);
            break;
        case QEvent::MouseMove:
        case QEvent::HoverMove:
            if ((QCursor::pos() - m_pointerAt).manhattanLength() > 2) setPointerAwake(true);
            break;
        default:
            break;
        }
    }
    return QObject::eventFilter(watched, event);
}

void Pocket::setPointerAwake(bool awake)
{
    if (awake == m_pointerAwake) return;
    m_pointerAwake = awake;
    // An override cursor shows over this app's windows only, so the pointer
    // is hidden over Pocket and nowhere else.
    if (awake) QGuiApplication::restoreOverrideCursor();
    else QGuiApplication::setOverrideCursor(Qt::BlankCursor);
    emit pointerAwakeChanged();
}

void Pocket::toggle()
{
    toggleOn(nullptr);
}

void Pocket::toggleOn(HMONITOR monitor)
{
    if (m_open) hide();
    else showOn(monitor);
}

void Pocket::show()
{
    showOn(nullptr);
}

// Already open, it stays where it is: only a closed Pocket picks its monitor.
void Pocket::showOn(HMONITOR monitor)
{
    if (!m_window) return;
    if (m_open) {
        if (!m_passive) Desktop::takeFocus(HWND(m_window->winId()));
        return;
    }
    m_monitor = m_host ? m_host->monitorFor(monitor) : monitor;
    place();
    pocket::Surface::refreshAll();
    refreshWindows();
    m_recentFiles->refresh();
    m_rates->refreshIfStale();
    refreshProfile();
    refreshStats();
    m_statsTimer.start();
    rebuildStart();
    // The text from last time comes back selected; its results are made
    // again, so a window closed meanwhile isn't the top hit.
    if (!m_query.isEmpty()) search(m_query);
    m_pointerAt = QCursor::pos();
    setPointerAwake(false);
    m_open = true;
    emit openChanged();          // the QML shows the window and starts its motion
    if (!m_passive) Desktop::takeFocus(HWND(m_window->winId()));
}

void Pocket::command(const QString &line)
{
    QString c = line.trimmed().section(u' ', 0, 0).toLower();
    if (c == u"search") showQuery(line.trimmed().section(u' ', 1));
    else if (c == u"toggle") toggle();
    else if (c == u"show") show();
    else if (c == u"hide") hide();
    else qWarning() << "pocket: unknown command" << line;
}

void Pocket::showQuery(const QString &query)
{
    show();
    emit queryRequested(query);
}

void Pocket::hide()
{
    if (!m_open) return;
    m_open = false;
    setPointerAwake(true);
    m_statsTimer.stop();
    hideNativePreviews();
    cancelConfirm();
    emit openChanged();          // the QML runs its motion, then hides the window
}

// Open windows match by their app's name too ("teams" finds a Teams window
// whatever its title says).
void Pocket::refreshWindows()
{
    m_windows = openWindows();
    for (Item &it : m_windows) {
        QString app = it.data.value(QStringLiteral("app")).toString();
        if (!app.isEmpty()) it.keywords.append(app);
    }
}

// Off the UI thread: the display name can take seconds on a domain account
// away from its domain. The card shows the last answer meanwhile.
void Pocket::refreshProfile()
{
    auto *w = new QFutureWatcher<Profile>(this);
    connect(w, &QFutureWatcher<Profile>::finished, this, [this, w] {
        w->deleteLater();
        Profile p = w->result();
        QString name = p.displayName.isEmpty() ? p.userName : p.displayName;
        m_profile = {
            { QStringLiteral("name"), name },
            { QStringLiteral("initials"), initials(name) },
            { QStringLiteral("machine"), p.machine },
            { QStringLiteral("edition"), QStringLiteral("%1 %2").arg(p.edition, p.version).trimmed() },
            { QStringLiteral("picture"), p.picturePath.isEmpty() ? QString() : QUrl::fromLocalFile(p.picturePath).toString() },
        };
        emit profileChanged();
    });
    w->setFuture(QtConcurrent::run(readProfile));
}

void Pocket::refreshStats()
{
    Stats s = readStats();
    m_stats = {
        { QStringLiteral("uptime"), uptimeText(s.uptimeMs) },
        { QStringLiteral("network"), s.network },
        { QStringLiteral("memory"), QStringLiteral("%1 of %2").arg(bytesText(s.memUsed), bytesText(s.memTotal)) },
        { QStringLiteral("memoryShare"), s.memTotal ? double(s.memUsed) / double(s.memTotal) : 0.0 },
        { QStringLiteral("disk"), QStringLiteral("%1 free of %2").arg(bytesText(s.diskFree), bytesText(s.diskTotal)) },
        { QStringLiteral("diskShare"), s.diskTotal ? 1.0 - double(s.diskFree) / double(s.diskTotal) : 0.0 },
        { QStringLiteral("battery"), s.battery },
        { QStringLiteral("charging"), s.charging },
    };
    emit statsChanged();
}

// ── Lists ────────────────────────────────────────────────────────────

void Pocket::rebuildStart()
{
    QList<Item> pins = m_pinStore->items();
    for (Item &it : pins) it = m_pinStore->shown(withFavicon(it));
    m_pins->setItems(pins);

    // Recent: Windows' list and Pocket's own history, one row per file,
    // at the later of the two times.
    QHash<QString, ItemModel::Row> byKey;
    auto add = [&byKey](const Item &it, const QDateTime &when) {
        auto f = byKey.find(it.key);
        if (f == byKey.end()) byKey.insert(it.key, ItemModel::Row{ it, false, false, {}, when });
        else if (when > f->when) f->when = when;
    };
    const auto mine = m_history->recent(50, [](const Item &it) {
        return it.kind == ItemKind::File || it.kind == ItemKind::Folder;
    });
    for (const auto &[it, when] : mine) add(it, when);
    for (const Item &it : m_recentFiles->items()) add(it, it.data.value(QStringLiteral("when")).toDateTime());
    QList<ItemModel::Row> rows = byKey.values();
    std::sort(rows.begin(), rows.end(), [](const ItemModel::Row &a, const ItemModel::Row &b) { return a.when > b.when; });
    m_recent->setRows(rows.mid(0, m_settings->recentCount()));

    QList<Item> apps = m_appIndex->items();
    std::sort(apps.begin(), apps.end(), [](const Item &a, const Item &b) {
        return QString::localeAwareCompare(a.title, b.title) < 0;
    });
    m_apps->setItems(apps);
}

// The first start: a few apps nearly everyone has, so the start page is a
// menu from the first open rather than an empty grid. Once only; after that
// the pins are the user's.
void Pocket::seedPins()
{
    if (!m_seedPins || m_appIndex->items().isEmpty()) return;
    m_seedPins = false;
    static const char *const wanted[] = {
        "Microsoft.Windows.Explorer", "windows.immersivecontrolpanel", "Microsoft.WindowsTerminal",
        "MSEdge", "Microsoft.WindowsNotepad", "Microsoft.WindowsCalculator", "Microsoft.Paint",
        "Microsoft.ScreenSketch",
    };
    const QList<Item> apps = m_appIndex->items();
    for (const char *w : wanted) {
        const QString id = QString::fromLatin1(w);
        for (const Item &it : apps)
            if (it.target.startsWith(id, Qt::CaseInsensitive)) {
                m_pinStore->pin(it);
                break;
            }
    }
}

// Everything that is matched by name. One entry per key: a pinned app is
// still the app.
QList<Item> Pocket::candidates() const
{
    QList<Item> out;
    QSet<QString> seen;
    // A pinned item shows under the user's name for it wherever it comes from.
    auto take = [&](const Item &it) {
        if (seen.contains(it.key)) return;
        seen.insert(it.key);
        out.append(m_pinStore->shown(it));
    };
    for (const Item &it : m_appIndex->items()) take(it);
    for (const Item &it : m_windows) take(it);
    for (Item it : m_pinStore->items()) {
        if (it.kind == ItemKind::Folder) it.keywords.append(it.target);
        take(withFavicon(it));
    }
    for (const Item &it : m_recentFiles->items()) take(it);
    // Files, folders and sites opened from Pocket before ("git" finds github.com).
    const auto mine = m_history->recent(200, [](const Item &it) {
        return it.kind == ItemKind::File || it.kind == ItemKind::Folder || it.kind == ItemKind::Url;
    });
    for (const auto &pair : mine) take(withFavicon(pair.first));
    for (const Item &it : m_settingsPages) take(it);
    for (const Item &it : m_systemCommands) take(it);
    return out;
}

namespace {

// Whether a query could be a path, by its shape alone: deciding for sure
// touches the disk (an offline drive or server can take seconds), so that
// part runs on a worker.
bool mightBePath(const QString &query)
{
    QString q = query.trimmed();
    if (q.startsWith(u'"')) q = q.mid(1);
    if (q.startsWith(u'~')) return true;
    if (q.startsWith(QStringLiteral("\\\\")) || q.startsWith(QStringLiteral("//"))) return true;
    return q.size() >= 2 && q[0].isLetter() && q[1] == u':';
}

struct PathAnswer
{
    bool isPath = false;
    QStringList crumbs;
    QList<ItemModel::Row> rows;
};

PathAnswer browse(const QString &query, const QString &home)
{
    PathAnswer a;
    auto pq = parsePathQuery(query, home);
    if (!pq) return a;
    a.isPath = true;
    a.crumbs = breadcrumb(pq->folder, home);
    for (const Item &it : listFolder(*pq, home)) {
        ItemModel::Row r{ it };
        if (!pq->filter.isEmpty() && it.title.startsWith(pq->filter, Qt::CaseInsensitive))
            r.spans = { { 0, int(pq->filter.size()) } };
        a.rows.append(r);
    }
    return a;
}

} // namespace

QList<ItemModel::Row> Pocket::rankRows(const QString &query) const
{
    QList<ItemModel::Row> rows;
    QList<Item> parsed;
    if (auto c = calcItem(query)) parsed.append(*c);
    else if (auto c = conversionItem(query, m_rates->rates(), m_settings->homeCurrency())) parsed.append(*c);
    if (auto u = urlItem(query)) parsed.append(m_pinStore->shown(withFavicon(*u)));
    Item web;
    web.kind = ItemKind::Web;
    web.key = QStringLiteral("web:");
    web.title = QStringLiteral("Search the web for \"%1\"").arg(query.trimmed());
    web.icon = QStringLiteral("glyph:E774");
    web.target = QString(m_settings->webSearch())
                     .replace(QStringLiteral("%s"), QString::fromLatin1(QUrl::toPercentEncoding(query.trimmed())));
    web.subtitle = QUrl(web.target).host();
    parsed.append(web);

    Results r = rank(query, candidates(), parsed, *m_history, *m_pinStore);
    if (r.top) rows.append(ItemModel::Row{ r.top->item, false, true, r.top->match.spans });
    for (const auto &[name, list] : r.sections) {
        Item h;
        h.title = name;
        rows.append(ItemModel::Row{ h, true });
        for (const Ranked &x : list) rows.append(ItemModel::Row{ x.item, false, false, x.match.spans });
    }
    return rows;
}

// A pinned site's icon and, once, its page title.
void Pocket::fetchSite(const Item &item)
{
    m_favicons->fetch(item.data.value(QStringLiteral("host")).toString());
    const auto pins = m_pinStore->items();
    for (const Item &p : pins)
        if (p.key == item.key && !p.data.value(QStringLiteral("titled")).toBool()) m_titles->fetch(p.target);
}

void Pocket::renamePin(int index, const QString &name)
{
    if (const Item *it = itemAt(QStringLiteral("pins"), index)) m_pinStore->rename(it->key, name);
}

QString Pocket::pinOwnTitle(int index) const
{
    const Item *it = itemAt(QStringLiteral("pins"), index);
    if (!it) return {};
    for (const Item &p : m_pinStore->items())
        if (p.key == it->key) return p.title;
    return {};
}

Item Pocket::withFavicon(Item item) const
{
    if (item.kind == ItemKind::Url) item.icon = m_favicons->iconFor(item.data.value(QStringLiteral("host")).toString());
    return item;
}

// "e " and a name: the emoji, best first. With no name yet, the ones used
// most from Pocket come first, then all of them in Unicode's order.
QList<ItemModel::Row> Pocket::emojiRows(const QString &filter) const
{
    QList<ItemModel::Row> rows;
    const QList<Emoji> &all = emojiList();
    QSet<QString> shown;
    if (filter.isEmpty()) {
        const QDateTime now = QDateTime::currentDateTime();
        auto used = m_history->recent(40, [](const Item &it) { return it.kind == ItemKind::Emoji; });
        std::stable_sort(used.begin(), used.end(), [&](const auto &a, const auto &b) {
            return m_history->frecency(a.first.key, now) > m_history->frecency(b.first.key, now);
        });
        for (const auto &pair : used) {
            rows.append(ItemModel::Row{ pair.first });
            shown.insert(pair.first.key);
        }
    }
    // Country flags are two regional indicator letters, which Segoe UI Emoji
    // has no pictures for: Windows shows them as "SE", "BA". Left out.
    auto isCountryFlag = [](const QString &e) {
        return e.size() >= 2 && e[0].unicode() == 0xD83C && e[1].unicode() >= 0xDDE6 && e[1].unicode() <= 0xDDFF;
    };
    for (int i : searchEmoji(filter)) {
        if (isCountryFlag(all[i].text)) continue;
        Item it = emojiItem(all[i]);
        if (!shown.contains(it.key)) rows.append(ItemModel::Row{ it });
    }
    // With a name, the ones copied before come first among the matches,
    // most used first: "heart" has two dozen hearts, and the one picked
    // last time is the one wanted.
    if (!filter.isEmpty()) {
        const QDateTime now = QDateTime::currentDateTime();
        QHash<QString, double> used;
        for (const ItemModel::Row &r : std::as_const(rows))
            if (double f = m_history->frecency(r.item.key, now); f > 0) used.insert(r.item.key, f);
        if (!used.isEmpty())
            std::stable_sort(rows.begin(), rows.end(), [&](const ItemModel::Row &a, const ItemModel::Row &b) {
                return used.value(a.item.key) > used.value(b.item.key);
            });
    }
    return rows;
}

// ":" and a filter: the clipboard history, newest first, narrowed to the
// entries whose title matches or whose text contains the filter.
QList<ItemModel::Row> Pocket::clipRows(const QString &filter)
{
    QList<ItemModel::Row> rows;
    for (const Item &it : m_clips->items()) {
        if (filter.isEmpty()) {
            rows.append(ItemModel::Row{ it });
            continue;
        }
        Match m = matchItem(filter, it);
        if (m.tier > 0 || it.data.value(QStringLiteral("text")).toString().contains(filter, Qt::CaseInsensitive))
            rows.append(ItemModel::Row{ it, false, false, m.spans });
    }
    return rows;
}

void Pocket::search(const QString &query, bool keep)
{
    m_query = query;
    const quint64 generation = ++m_generation;
    if (!keep) hideNativePreviews();
    if (query.trimmed().isEmpty()) {
        applyResults({}, false, {}, keep);
        return;
    }
    // The two explicit commands. Both go by the very first characters, so a
    // name that merely contains them never switches.
    if (query.startsWith(QStringLiteral("e "))) {
        const QList<ItemModel::Row> rows = emojiRows(query.mid(2).trimmed());
        applyResults(rows, false, {}, keep, QStringLiteral("emoji"),
                     rows.isEmpty() ? QStringLiteral("No emoji by that name") : QString());
        return;
    }
    if (query.startsWith(u':')) {
        // Read again on the way in; the rows on show stay until it answers.
        if (m_mode != u"clip") m_clips->refresh();
        const QString filter = query.mid(1).trimmed();
        QString note;
        QList<ItemModel::Row> rows;
        switch (m_clips->status()) {
        case ClipboardHistory::Status::Disabled: {
            Item it;
            it.kind = ItemKind::Setting;
            it.key = QStringLiteral("setting:ms-settings:clipboard");
            it.title = QStringLiteral("Clipboard history is off");
            it.subtitle = QStringLiteral("Enter opens Settings, where it can be turned on");
            it.icon = QStringLiteral("glyph:E77F");
            it.target = QStringLiteral("ms-settings:clipboard");
            rows.append(ItemModel::Row{ it });
            break;
        }
        case ClipboardHistory::Status::Denied:
        case ClipboardHistory::Status::Unavailable:
            note = QStringLiteral("Windows did not hand over the clipboard history");
            break;
        case ClipboardHistory::Status::Unknown:
            note = QStringLiteral("Reading the clipboard history...");
            break;
        case ClipboardHistory::Status::Ok:
            rows = clipRows(filter);
            if (rows.isEmpty()) note = filter.isEmpty() ? QStringLiteral("Nothing copied yet") : QStringLiteral("Nothing copied matches");
            break;
        }
        applyResults(rows, false, {}, keep, QStringLiteral("clip"), note);
        return;
    }
    if (!mightBePath(query)) {
        applyResults(rankRows(query), false, {}, keep);
        return;
    }
    // A path: listed on a worker. The rows on show stay until the answer
    // comes; a newer keystroke makes this one moot.
    auto *w = new QFutureWatcher<PathAnswer>(this);
    connect(w, &QFutureWatcher<PathAnswer>::finished, this, [this, w, generation, query, keep] {
        w->deleteLater();
        if (generation != m_generation) return;
        PathAnswer a = w->result();
        if (a.isPath) applyResults(a.rows, true, a.crumbs, keep);
        else applyResults(rankRows(query), false, {}, keep);
    });
    w->setFuture(QtConcurrent::run(browse, query, home()));
}

void Pocket::applyResults(const QList<ItemModel::Row> &rows, bool browsing, const QStringList &crumbs, bool keep,
                          const QString &mode, const QString &note)
{
    const QString keepKey = keep ? m_previewKey : QString();
    m_results->setRows(rows);
    m_browsing = browsing;
    m_breadcrumb = crumbs;
    m_mode = mode;
    m_note = note;
    m_selectIndex = m_results->first();
    if (!keepKey.isEmpty())
        for (int i = 0; i < rows.size(); ++i)
            if (!rows[i].header && rows[i].item.key == keepKey) {
                m_selectIndex = i;
                break;
            }
    emit resultsChanged();
}

ItemModel *Pocket::model(const QString &list) const
{
    if (list == u"results") return m_results;
    if (list == u"pins") return m_pins;
    if (list == u"recent") return m_recent;
    if (list == u"apps") return m_apps;
    return nullptr;
}

const Item *Pocket::itemAt(const QString &list, int index) const
{
    ItemModel *m = model(list);
    const ItemModel::Row *r = m ? m->row(index) : nullptr;
    return r && !r->header ? &r->item : nullptr;
}

QVariantList Pocket::actions(const QString &list, int index) const
{
    QVariantList out;
    const Item *it = itemAt(list, index);
    if (!it) return out;
    ActionContext ctx{ m_pinStore->contains(it->key), m_host && m_host->canStash(), list == u"pins",
                       !m_pinStore->name(it->key).isEmpty() };
    for (const Action &a : actionsFor(*it, ctx))
        out.append(QVariantMap{ { QStringLiteral("id"), a.id }, { QStringLiteral("label"), a.label },
                                { QStringLiteral("glyph"), a.glyph } });
    return out;
}

QVariantList Pocket::beginActions(const QString &list, int index)
{
    const Item *it = itemAt(list, index);
    m_actionItem = it ? *it : Item();
    return actions(list, index);
}

void Pocket::runAction(const QString &actionId)
{
    if (m_actionItem.key.isEmpty()) return;
    Item item = m_actionItem;
    if (runItem(item, actionId)) hide();
}

QString Pocket::browseQuery(const QString &list, int index) const
{
    const Item *it = itemAt(list, index);
    if (!it || it->kind != ItemKind::Folder) return {};
    QString p = displayPath(it->target, home());
    return p.endsWith(u'\\') ? p : p + u'\\';
}

QString Pocket::parentQuery(const QString &query) const
{
    return ::parentQuery(query);
}

bool Pocket::copyTopHit()
{
    const Item *it = itemAt(QStringLiteral("results"), m_results->first());
    if (!it) return false;
    if (it->kind == ItemKind::Calculation || it->kind == ItemKind::Conversion)
        Launcher::copyText(it->data.value(QStringLiteral("text")).toString());
    else if (it->kind == ItemKind::File || it->kind == ItemKind::Folder || it->kind == ItemKind::Url)
        Launcher::copyText(it->target);
    else
        return false;
    return true;
}

// ── Running things ───────────────────────────────────────────────────

void Pocket::run(const QString &list, int index, const QString &actionId)
{
    const Item *found = itemAt(list, index);
    if (!found) return;
    Item item = *found;          // the lists can change under what runs
    QString id = actionId;
    if (id.isEmpty()) {
        const QVariantList all = actions(list, index);
        if (all.isEmpty()) return;
        id = all.first().toMap().value(QStringLiteral("id")).toString();
    }
    if (runItem(item, id)) hide();
}

void Pocket::record(const Item &item)
{
    m_history->record(m_pinStore->plain(item), m_query.trimmed());
}

// True when Pocket should close: something was opened or copied.
bool Pocket::runItem(const Item &item, const QString &id)
{
    const QString &t = item.target;
    bool opened = false;
    if (id == u"open") {
        if (item.kind == ItemKind::App) opened = Launcher::openApp(t);
        else if (item.kind == ItemKind::Setting) opened = Launcher::openUri(t);
        else if (item.kind == ItemKind::Url) opened = Launcher::openUri(t);
        else opened = Launcher::openPath(t);
        if (opened && item.kind == ItemKind::Url) m_favicons->fetch(item.data.value(QStringLiteral("host")).toString());
    } else if (id == u"admin") {
        opened = Launcher::openApp(t, true);
    } else if (id == u"location") {
        opened = Launcher::openAppLocation(t);
    } else if (id == u"uninstall") {
        return Launcher::openUri(QStringLiteral("ms-settings:appsfeatures"));
    } else if (id == u"switch") {
        if (!IsWindow(hwndOf(item))) opened = false;
        else if (m_host) { m_host->showWindow(hwndOf(item)); opened = true; }
        else opened = switchToWindow(hwndOf(item));
    } else if (id == u"close") {
        closeWindow(hwndOf(item));
        // Pocket stays: the window leaves the list once it has gone.
        QTimer::singleShot(300, this, [this] {
            refreshWindows();
            search(m_query, true);
        });
        return false;
    } else if (id == u"stashLeft" || id == u"stashRight") {
        if (m_host) m_host->stashWindow(hwndOf(item), id == u"stashLeft");
        return true;
    } else if (id == u"explorer") {
        opened = Launcher::openPath(t);
    } else if (id == u"terminal") {
        opened = Launcher::openInTerminal(t);
    } else if (id == u"vscode") {
        opened = Launcher::openInVSCode(t);
    } else if (id == u"openWith") {
        opened = Launcher::openWith(t);
    } else if (id == u"showInFolder") {
        opened = Launcher::showInFolder(t);
    } else if (id == u"copyPath") {
        Launcher::copyText(t);
        return true;
    } else if (id == u"wallpaper") {
        return Launcher::setDesktopWallpaper(t);
    } else if (id == u"lockScreen") {
        return Launcher::setLockScreen(t);
    } else if (id == u"run") {
        if (item.data.value(QStringLiteral("confirm")).toBool()) {
            m_confirmItem = item;
            m_confirming = { { QStringLiteral("title"), item.title }, { QStringLiteral("icon"), item.icon } };
            emit confirmingChanged();
            return false;
        }
        record(item);
        // After Pocket has gone: Sleep returns only after waking, and the
        // lock screen shouldn't come back to an open Pocket.
        QTimer::singleShot(200, this, [t] { runSystemCommand(t); });
        return true;
    } else if (id == u"copyResult") {
        Launcher::copyText(item.data.value(QStringLiteral("text")).toString());
        return true;
    } else if (id == u"copyExpression") {
        Launcher::copyText(item.data.value(QStringLiteral("expression")).toString());
        return true;
    } else if (id == u"search") {
        return Launcher::openUri(t);
    } else if (id == u"copyLink") {
        Launcher::copyText(t);
        return true;
    } else if (id == u"copyEmoji") {
        Launcher::copyText(t);
        record(item);            // the picker puts the ones used most first
        return true;
    } else if (id == u"copyClip") {
        m_clips->activate(t);
        return true;
    } else if (id == u"removeClip") {
        m_clips->remove(t);      // the list follows once it has gone
        return false;
    } else if (id == u"pin") {
        m_pinStore->pin(m_pinStore->plain(item));
        if (item.kind == ItemKind::Url) fetchSite(item);
        return false;
    } else if (id == u"unpin") {
        m_pinStore->unpin(item.key);
        return false;
    } else if (id == u"resetName") {
        m_pinStore->rename(item.key, QString());
        return false;
    } else if (id == u"rename") {
        return false;            // the start page edits the tile's name (renamePin)
    } else if (id == u"moveLeft" || id == u"moveRight") {
        const QList<Item> pins = m_pinStore->items();
        int at = 0;
        while (at < pins.size() && pins[at].key != item.key) ++at;
        int to = id == u"moveLeft" ? at - 1 : at + 1;
        if (at < pins.size() && to >= 0 && to < pins.size()) m_pinStore->move(item.key, to);
        return false;
    }
    if (opened) record(item);
    else qWarning() << "pocket: could not" << id << item.key;
    return opened;
}

void Pocket::runSystem(const QString &name)
{
    for (const Item &it : std::as_const(m_systemCommands))
        if (it.target == name) {
            if (runItem(it, QStringLiteral("run"))) hide();
            return;
        }
}

void Pocket::confirm()
{
    if (m_confirming.isEmpty()) return;
    Item item = m_confirmItem;
    cancelConfirm();
    record(item);
    hide();
    // After Pocket has gone: a restart or a sign out takes the session with it.
    QTimer::singleShot(200, this, [item] { runSystemCommand(item.target); });
}

void Pocket::cancelConfirm()
{
    if (m_confirming.isEmpty()) return;
    m_confirming.clear();
    m_confirmItem = {};
    emit confirmingChanged();
}

// ── Preview ──────────────────────────────────────────────────────────

void Pocket::setPreviewRect(int x, int y, int w, int h)
{
    m_previewRect = QRect(x, y, w, h);
}

void Pocket::hideNativePreviews()
{
    m_previewKey.clear();
    m_handlerDelay.stop();
    m_handlerPath.clear();
    if (m_thumb) m_thumb->hide();
    if (m_handler) m_handler->hide();
}

void Pocket::select(const QString &list, int index)
{
    hideNativePreviews();
    const Item *it = itemAt(list, index);
    if (!it) {
        m_previewKey.clear();
        m_preview.clear();
        emit previewChanged();
        return;
    }
    showPreviewFor(*it);
}

void Pocket::showPreviewFor(const Item &item)
{
    m_previewKey = item.key;
    m_preview = {
        { QStringLiteral("kind"), ItemModel::kindName(item.kind) },
        { QStringLiteral("key"), item.key },
        { QStringLiteral("title"), item.title },
        { QStringLiteral("subtitle"), item.subtitle },
        { QStringLiteral("icon"), item.icon },
        { QStringLiteral("target"), item.target },
        { QStringLiteral("data"), item.data },
    };
    switch (item.kind) {
    case ItemKind::App: {
        int n = m_history->count(item.key);
        m_preview.insert(QStringLiteral("usage"),
                         n == 0 ? QStringLiteral("Not opened from Pocket yet")
                                : QStringLiteral("Opened %1 %2, last %3")
                                      .arg(n)
                                      .arg(n == 1 ? QStringLiteral("time") : QStringLiteral("times"),
                                           ItemModel::whenText(m_history->last(item.key))));
        break;
    }
    case ItemKind::Window:
        if (m_thumb) m_thumb->show(hwndOf(item), m_previewRect);
        break;
    case ItemKind::Clip: {
        const QString image = item.data.value(QStringLiteral("image")).toString();
        if (!image.isEmpty()) m_preview.insert(QStringLiteral("url"), QUrl::fromLocalFile(image).toString());
        m_preview.insert(QStringLiteral("when"), QStringLiteral("Copied %1").arg(
                             ItemModel::whenText(item.data.value(QStringLiteral("when")).toDateTime())));
        break;
    }
    case ItemKind::File:
    case ItemKind::Folder: {
        m_preview.insert(QStringLiteral("folder"), displayPath(QFileInfo(item.target).absolutePath(), home()));
        m_preview.insert(QStringLiteral("loading"), true);
        const QString path = item.target, key = item.key;
        auto *w = new QFutureWatcher<Peek>(this);
        connect(w, &QFutureWatcher<Peek>::finished, this, [this, w, path, key] {
            w->deleteLater();
            if (key != m_previewKey || !m_open) return;
            Peek p = w->result();
            static const char *const types[] = { "none", "image", "text", "markdown", "folder", "other" };
            m_preview.insert(QStringLiteral("loading"), false);
            m_preview.insert(QStringLiteral("type"), QString::fromLatin1(types[p.type]));
            m_preview.insert(QStringLiteral("text"), p.type == Peek::Markdown ? withoutImages(p.text) : p.text);
            m_preview.insert(QStringLiteral("url"), QUrl::fromLocalFile(path).toString());
            m_preview.insert(QStringLiteral("imageWidth"), p.imageSize.width());
            m_preview.insert(QStringLiteral("imageHeight"), p.imageSize.height());
            m_preview.insert(QStringLiteral("size"), p.type == Peek::Folder ? QString() : bytesText(quint64(qMax<qint64>(0, p.size))));
            m_preview.insert(QStringLiteral("modified"), p.modified.isValid()
                             ? QLocale(QLocale::English).toString(p.modified, QStringLiteral("d MMM yyyy, HH:mm")) : QString());
            m_preview.insert(QStringLiteral("children"), p.children);
            m_preview.insert(QStringLiteral("childCount"), p.childCount);
            // Office documents, PDFs and the like: the file's own preview
            // handler, once the selection rests on it.
            if (p.type == Peek::Other && PreviewHost::hasHandler(path)) {
                m_preview.insert(QStringLiteral("handler"), true);
                m_handlerPath = path;
                m_handlerDelay.start();
            }
            emit previewChanged();
        });
        w->setFuture(QtConcurrent::run([path] { return peekFile(path); }));
        break;
    }
    default:
        break;
    }
    emit previewChanged();
}
