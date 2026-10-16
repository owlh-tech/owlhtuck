#include "History.h"

#include "Matcher.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QSaveFile>
#include <QSet>
#include <QTimeZone>
#include <algorithm>
#include <cmath>

namespace {

struct KindName
{
    ItemKind kind;
    const char *name;
};

// Names rather than enum values in the file, so reordering ItemKind never
// turns old files into the wrong kinds.
constexpr KindName kKinds[] = {
    {ItemKind::App, "app"},          {ItemKind::Window, "window"},   {ItemKind::Folder, "folder"},
    {ItemKind::File, "file"},        {ItemKind::Setting, "setting"}, {ItemKind::System, "system"},
    {ItemKind::Calculation, "calculation"}, {ItemKind::Conversion, "conversion"}, {ItemKind::Web, "web"},
    {ItemKind::Url, "url"},          {ItemKind::Emoji, "emoji"},     {ItemKind::Clip, "clip"},
};

QString kindName(ItemKind kind)
{
    for (const KindName &k : kKinds)
        if (k.kind == kind) return QString::fromLatin1(k.name);
    return {};
}

std::optional<ItemKind> kindFromName(const QString &name)
{
    for (const KindName &k : kKinds)
        if (name == QLatin1String(k.name)) return k.kind;
    return std::nullopt;
}

QString normalizeQuery(const QString &query) { return foldForMatch(query.simplified()); }

const QString kWhen = QStringLiteral("when");
const QString kKey = QStringLiteral("key");
const QString kQuery = QStringLiteral("query");

} // namespace

QJsonObject StateFile::read(const QString &path)
{
    QFile f(path);
    if (!f.open(QIODevice::ReadOnly)) return {};
    const QByteArray bytes = f.readAll();
    f.close();
    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(bytes, &err);
    if (err.error == QJsonParseError::NoError && doc.isObject()) return doc.object();
    // Copied aside so a bad edit or a crash mid-write never silently throws
    // away the user's history or pins; the next save starts afresh.
    const QString bad = path + QStringLiteral(".bad");
    QFile::remove(bad);
    QFile::copy(path, bad);
    return {};
}

bool StateFile::write(const QString &path, const QJsonObject &o)
{
    QDir().mkpath(QFileInfo(path).absolutePath());
    QSaveFile f(path);   // written to a temporary file and renamed, so a crash never leaves half a file
    if (!f.open(QIODevice::WriteOnly)) return false;
    f.write(QJsonDocument(o).toJson(QJsonDocument::Indented));
    return f.commit();
}

QJsonObject itemToJson(const Item &item)
{
    QJsonObject o;
    o.insert(QStringLiteral("kind"), kindName(item.kind));
    o.insert(QStringLiteral("key"), item.key);
    o.insert(QStringLiteral("title"), item.title);
    if (!item.subtitle.isEmpty()) o.insert(QStringLiteral("subtitle"), item.subtitle);
    if (!item.icon.isEmpty()) o.insert(QStringLiteral("icon"), item.icon);
    if (!item.target.isEmpty()) o.insert(QStringLiteral("target"), item.target);
    if (!item.keywords.isEmpty()) o.insert(QStringLiteral("keywords"), QJsonArray::fromStringList(item.keywords));
    if (!item.data.isEmpty()) o.insert(QStringLiteral("data"), QJsonObject::fromVariantMap(item.data));
    return o;
}

std::optional<Item> itemFromJson(const QJsonObject &o)
{
    const auto kind = kindFromName(o.value(QStringLiteral("kind")).toString());
    const QString key = o.value(QStringLiteral("key")).toString();
    if (!kind || key.isEmpty()) return std::nullopt;
    Item item;
    item.kind = *kind;
    item.key = key;
    item.title = o.value(QStringLiteral("title")).toString();
    item.subtitle = o.value(QStringLiteral("subtitle")).toString();
    item.icon = o.value(QStringLiteral("icon")).toString();
    item.target = o.value(QStringLiteral("target")).toString();
    for (const QJsonValue &v : o.value(QStringLiteral("keywords")).toArray())
        if (v.isString()) item.keywords << v.toString();
    item.data = o.value(QStringLiteral("data")).toObject().toVariantMap();
    return item;
}

History::History(const QString &path, QObject *parent) : QObject(parent), m_path(path)
{
    load();
}

void History::load()
{
    m_launches.clear();
    m_items.clear();
    const QJsonObject root = StateFile::read(m_path);

    const QJsonObject items = root.value(QStringLiteral("items")).toObject();
    for (auto it = items.begin(); it != items.end(); ++it) {
        std::optional<Item> item = itemFromJson(it.value().toObject());
        if (item && item->key == it.key()) m_items.insert(item->key, *item);
    }

    // Entries that are not objects, have no key or have no readable time are
    // skipped one by one; the rest of the file still counts.
    for (const QJsonValue &v : root.value(QStringLiteral("launches")).toArray()) {
        const QJsonObject o = v.toObject();
        Launch l;
        l.key = o.value(kKey).toString();
        l.query = o.value(kQuery).toString();
        l.when = QDateTime::fromString(o.value(kWhen).toString(), Qt::ISODateWithMs);
        if (l.key.isEmpty() || !l.when.isValid()) continue;
        m_launches.append(l);
    }
    std::stable_sort(m_launches.begin(), m_launches.end(),
                     [](const Launch &a, const Launch &b) { return a.when < b.when; });
    trim();
    reindex();
}

void History::save() const
{
    QJsonObject items;
    for (auto it = m_items.begin(); it != m_items.end(); ++it) items.insert(it.key(), itemToJson(it.value()));
    QJsonArray launches;
    for (const Launch &l : m_launches) {
        QJsonObject o;
        o.insert(kKey, l.key);
        if (!l.query.isEmpty()) o.insert(kQuery, l.query);
        o.insert(kWhen, l.when.toUTC().toString(Qt::ISODateWithMs));
        launches.append(o);
    }
    QJsonObject root;
    root.insert(QStringLiteral("version"), 1);
    root.insert(QStringLiteral("items"), items);
    root.insert(QStringLiteral("launches"), launches);
    StateFile::write(m_path, root);
}

// Drops the oldest launches over the cap, and the snapshots of keys that no
// launch mentions any more, so the file stays bounded.
void History::trim()
{
    if (m_launches.size() > m_cap) m_launches.remove(0, m_launches.size() - m_cap);
    QSet<QString> live;
    for (const Launch &l : m_launches) live.insert(l.key);
    for (auto it = m_items.begin(); it != m_items.end();) {
        if (live.contains(it.key()))
            ++it;
        else
            it = m_items.erase(it);
    }
}

// Per-key launch times and queries, so ranking looks up one key's launches
// instead of walking the whole history for every candidate.
void History::reindex()
{
    m_index.clear();
    for (const Launch &l : m_launches) {
        KeyStats &s = m_index[l.key];
        s.when.append(l.when.toMSecsSinceEpoch());
        s.queries.append(normalizeQuery(l.query));
    }
}

void History::record(const Item &item, const QString &query, const QDateTime &when)
{
    if (item.key.isEmpty() || !when.isValid()) return;

    // Keep the launches in time order even if one comes in late, so trimming
    // always removes the oldest and Recent is newest first.
    Launch l{item.key, query, when};
    auto pos = std::upper_bound(m_launches.begin(), m_launches.end(), when,
                                [](const QDateTime &w, const Launch &x) { return w < x.when; });
    m_launches.insert(pos, l);

    // The snapshot is only what Recent draws; keywords and data can be long
    // (an app's description) and are not needed to show or reopen it.
    Item snapshot = item;
    snapshot.keywords.clear();
    snapshot.data.clear();
    m_items.insert(item.key, snapshot);

    trim();
    reindex();
    save();
    emit changed();
}

void History::setCap(int cap)
{
    m_cap = qMax(1, cap);
    if (m_launches.size() <= m_cap) return;
    trim();
    reindex();
    save();
    emit changed();
}

double History::frecency(const QString &key, const QDateTime &now) const
{
    auto it = m_index.constFind(key);
    if (it == m_index.constEnd()) return 0;
    const qint64 nowMs = now.toMSecsSinceEpoch();
    constexpr double halfLifeMs = HalfLifeDays * 24 * 3600 * 1000;
    double sum = 0;
    for (qint64 w : it->when) {
        const double age = qMax<qint64>(0, nowMs - w);   // a launch "in the future" counts as now
        sum += std::exp2(-age / halfLifeMs);
    }
    return sum;
}

double History::queryBoost(const QString &query, const QString &key) const
{
    auto it = m_index.constFind(key);
    if (it == m_index.constEnd()) return 0;
    const QString q = normalizeQuery(query);
    if (q.isEmpty()) return 0;
    double boost = 0;
    for (const QString &past : it->queries) {
        if (past.isEmpty()) continue;
        if (past == q)
            boost += 1.0;
        else if (past.startsWith(q) || q.startsWith(past))
            boost += 0.5;
    }
    return boost;
}

int History::count(const QString &key) const
{
    auto it = m_index.constFind(key);
    return it == m_index.constEnd() ? 0 : int(it->when.size());
}

QDateTime History::last(const QString &key) const
{
    auto it = m_index.constFind(key);
    if (it == m_index.constEnd() || it->when.isEmpty()) return {};
    return QDateTime::fromMSecsSinceEpoch(it->when.last(), QTimeZone::UTC);
}

QList<QPair<Item, QDateTime>> History::recent(int n, std::function<bool(const Item &)> filter) const
{
    QList<QPair<Item, QDateTime>> out;
    QSet<QString> seen;
    for (auto it = m_launches.crbegin(); it != m_launches.crend() && out.size() < n; ++it) {
        if (seen.contains(it->key)) continue;
        seen.insert(it->key);
        auto item = m_items.constFind(it->key);
        if (item == m_items.constEnd()) continue;   // a launch whose snapshot was lost: nothing to draw
        if (filter && !filter(*item)) continue;
        out.append({*item, it->when});
    }
    return out;
}
