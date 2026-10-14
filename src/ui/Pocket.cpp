#include "Pocket.h"

#include "core/Actions.h"
#include "core/Calc.h"
#include "core/Currency.h"
#include "core/FilePeek.h"
#include "core/History.h"
#include "core/Matcher.h"
#include "core/Hotkey.h"
#include "core/Paths.h"
#include "core/Pins.h"
#include "core/Ranker.h"
#include "core/RatesFeed.h"
#include "core/Settings.h"
#include "core/Units.h"
#include "ui/ItemModel.h"
#include "win/AppIcons.h"
#include "win/Apps.h"
#include "win/Desktop.h"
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

#include <QDir>
#include <QFileInfo>
#include <QFutureWatcher>
#include <QLocale>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QQuickWindow>
#include <QSet>
#include <QUrl>
#include <QtConcurrent/QtConcurrentRun>
#include <QtQml/qqmlextensionplugin.h>

Q_IMPORT_QML_PLUGIN(PocketPlugin)

namespace {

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
    engine->addImageProvider(QStringLiteral("thumb"), new Thumbs);
    engine->addImageProvider(QStringLiteral("windowicon"), new WindowIcons);

    m_settingsPages = settingsPages();
    m_systemCommands = systemCommands();
    // The lists fill in from their workers; a search typed before then
    // runs again when they arrive.
    auto refreshAll = [this] {
        rebuildStart();
        if (!m_query.isEmpty()) search(m_query);
    };
    connect(m_appIndex, &Apps::changed, this, [this] { seedPins(); });
    connect(m_appIndex, &Apps::changed, this, refreshAll);
    connect(m_recentFiles, &RecentFiles::changed, this, refreshAll);
    connect(m_pinStore, &Pins::changed, this, refreshAll);
    connect(m_history, &History::changed, this, [this] { rebuildStart(); });
    connect(m_rates, &RatesFeed::changed, this, [this] { if (!m_query.isEmpty()) search(m_query); });
    m_recentFiles->refresh();      // Apps starts itself
    m_rates->refreshIfStale();
    // The first of each is the slow one (tables, caches): pay for it now
    // rather than on the first open or the first keystroke.
    (void)QtConcurrent::run([] { foldForMatch(QString()); });
    refreshWindows();
    refreshProfile();

    m_statsTimer.setInterval(3000);
    connect(&m_statsTimer, &QTimer::timeout, this, &Pocket::refreshStats);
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
    delete m_window;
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

// Read at every open: the monitor, its scale, the accent and the
// transparency switch can all have changed while Pocket was closed.
void Pocket::place()
{
    m_area = Desktop::primaryWorkArea();
    m_scale = Desktop::primaryScale();
    m_accent = Desktop::accentColor();
    m_transparency = Desktop::transparencyOn();
    m_motion = Desktop::animationsOn();
    m_results->setAccent(m_accent);
    emit placed();
}

void Pocket::toggle()
{
    if (m_open) hide();
    else show();
}

void Pocket::show()
{
    if (!m_window) return;
    if (m_open) {
        if (!m_passive) Desktop::takeFocus(HWND(m_window->winId()));
        return;
    }
    place();
    pocket::Surface::refreshAll();
    refreshWindows();
    m_recentFiles->refresh();
    m_rates->refreshIfStale();
    refreshProfile();
    refreshStats();
    m_statsTimer.start();
    rebuildStart();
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
    m_pins->setItems(m_pinStore->items());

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
    auto take = [&](const Item &it) {
        if (seen.contains(it.key)) return;
        seen.insert(it.key);
        out.append(it);
    };
    for (const Item &it : m_appIndex->items()) take(it);
    for (const Item &it : m_windows) take(it);
    for (const Item &it : m_pinStore->items()) take(it);
    for (const Item &it : m_recentFiles->items()) take(it);
    const auto mine = m_history->recent(200, [](const Item &it) {
        return it.kind == ItemKind::File || it.kind == ItemKind::Folder;
    });
    for (const auto &pair : mine) take(pair.first);
    for (const Item &it : m_settingsPages) take(it);
    for (const Item &it : m_systemCommands) take(it);
    return out;
}

void Pocket::search(const QString &query)
{
    m_query = query;
    hideNativePreviews();
    QList<ItemModel::Row> rows;
    bool browsing = false;
    QStringList crumbs;
    if (!query.trimmed().isEmpty()) {
        if (auto pq = parsePathQuery(query, home())) {
            browsing = true;
            crumbs = ::breadcrumb(pq->folder, home());
            const QList<Item> items = listFolder(*pq, home());
            for (const Item &it : items) {
                ItemModel::Row r{ it };
                if (!pq->filter.isEmpty() && it.title.startsWith(pq->filter, Qt::CaseInsensitive))
                    r.spans = { { 0, int(pq->filter.size()) } };
                rows.append(r);
            }
        } else {
            QList<Item> parsed;
            if (auto c = calcItem(query)) parsed.append(*c);
            else if (auto c = conversionItem(query, m_rates->rates(), m_settings->homeCurrency())) parsed.append(*c);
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
        }
    }
    m_results->setRows(rows);
    m_browsing = browsing;
    m_breadcrumb = crumbs;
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
    ActionContext ctx{ m_pinStore->contains(it->key), m_host && m_host->canStash(), list == u"pins" };
    for (const Action &a : actionsFor(*it, ctx))
        out.append(QVariantMap{ { QStringLiteral("id"), a.id }, { QStringLiteral("label"), a.label },
                                { QStringLiteral("glyph"), a.glyph } });
    return out;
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
    else if (it->kind == ItemKind::File || it->kind == ItemKind::Folder)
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
    m_history->record(item, m_query.trimmed());
}

// True when Pocket should close: something was opened or copied.
bool Pocket::runItem(const Item &item, const QString &id)
{
    const QString &t = item.target;
    bool opened = false;
    if (id == u"open") {
        if (item.kind == ItemKind::App) opened = Launcher::openApp(t);
        else if (item.kind == ItemKind::Setting) opened = Launcher::openUri(t);
        else opened = Launcher::openPath(t);
    } else if (id == u"admin") {
        opened = Launcher::openApp(t, true);
    } else if (id == u"location") {
        opened = Launcher::openAppLocation(t);
    } else if (id == u"uninstall") {
        return Launcher::openUri(QStringLiteral("ms-settings:appsfeatures"));
    } else if (id == u"switch") {
        if (m_host) m_host->showWindow(hwndOf(item));
        else switchToWindow(hwndOf(item));
        opened = true;
    } else if (id == u"close") {
        closeWindow(hwndOf(item));
        // Pocket stays: the window leaves the list once it has gone.
        QTimer::singleShot(300, this, [this] {
            refreshWindows();
            search(m_query);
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
    } else if (id == u"run") {
        if (item.data.value(QStringLiteral("confirm")).toBool()) {
            m_confirmItem = item;
            m_confirming = { { QStringLiteral("title"), item.title }, { QStringLiteral("icon"), item.icon } };
            emit confirmingChanged();
            return false;
        }
        record(item);
        return runSystemCommand(t);
    } else if (id == u"copyResult") {
        Launcher::copyText(item.data.value(QStringLiteral("text")).toString());
        return true;
    } else if (id == u"copyExpression") {
        Launcher::copyText(item.data.value(QStringLiteral("expression")).toString());
        return true;
    } else if (id == u"search") {
        return Launcher::openUri(t);
    } else if (id == u"pin") {
        m_pinStore->pin(item);
        return false;
    } else if (id == u"unpin") {
        m_pinStore->unpin(item.key);
        return false;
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
    case ItemKind::File:
    case ItemKind::Folder: {
        m_preview.insert(QStringLiteral("folder"), displayPath(QFileInfo(item.target).absolutePath(), home()));
        m_preview.insert(QStringLiteral("loading"), true);
        const QString path = item.target, key = item.key;
        auto *w = new QFutureWatcher<Peek>(this);
        connect(w, &QFutureWatcher<Peek>::finished, this, [this, w, path, key] {
            w->deleteLater();
            if (key != m_previewKey) return;
            Peek p = w->result();
            static const char *const types[] = { "none", "image", "text", "markdown", "folder", "other" };
            m_preview.insert(QStringLiteral("loading"), false);
            m_preview.insert(QStringLiteral("type"), QString::fromLatin1(types[p.type]));
            m_preview.insert(QStringLiteral("text"), p.text);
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
