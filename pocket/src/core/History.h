#pragma once

#include "core/Item.h"

#include <QDateTime>
#include <QHash>
#include <QJsonObject>
#include <QList>
#include <QObject>
#include <QPair>
#include <functional>
#include <optional>

// history.json in the state folder: every launch through Pocket (which item,
// the query that found it, when), for ranking and for the start page's
// Recent. It keeps a snapshot of each launched item (kind, key, title,
// subtitle, icon, target) so Recent can show it without asking its source.
//
// The file is capped (oldest launches trimmed first) and written atomically
// on every launch. A missing or broken file is an empty history; a broken one
// is copied aside to history.json.bad first so nothing is silently lost.
class History : public QObject
{
    Q_OBJECT

public:
    static constexpr int DefaultCap = 2000;        // launches kept
    static constexpr double HalfLifeDays = 7.0;    // a launch a week ago counts half

    explicit History(const QString &path, QObject *parent = nullptr);

    QString path() const { return m_path; }

    void record(const Item &item, const QString &query, const QDateTime &when = QDateTime::currentDateTime());

    // Sum over the item's launches of 0.5^(age / HalfLifeDays): 1.0 for one
    // launch right now, 0.5 for one a week ago. 0 when never opened.
    double frecency(const QString &key, const QDateTime &now) const;

    // How often this item was chosen for this query before. Every earlier
    // launch with the same query (case and accents ignored) counts 1; one
    // where either query is a prefix of the other ("te" now, "term" then, or
    // the reverse) counts 0.5. 0 when there is no such launch.
    double queryBoost(const QString &query, const QString &key) const;

    int count(const QString &key) const;
    QDateTime last(const QString &key) const;     // invalid when never opened

    // Newest first, one entry per key, with the time of its latest launch.
    QList<QPair<Item, QDateTime>> recent(int n, std::function<bool(const Item &)> filter = {}) const;

    int size() const { return int(m_launches.size()); }   // launches kept
    int cap() const { return m_cap; }
    void setCap(int cap);           // trims (and saves) at once when over

signals:
    void changed();

private:
    void load();
    void save() const;
    void trim();
    void reindex();

    struct KeyStats
    {
        QList<qint64> when;         // msecs since epoch, UTC
        QStringList queries;        // normalized (folded, trimmed)
    };

    QString m_path;
    int m_cap = DefaultCap;
    QList<Launch> m_launches;       // oldest first
    QHash<QString, Item> m_items;   // the latest snapshot per key
    QHash<QString, KeyStats> m_index;
};

// The JSON form of an Item that history.json and pins.json share. Keywords
// and data are written only when present. Reading gives nullopt for anything
// without a key or with an unknown kind, so one bad entry never spoils a file.
QJsonObject itemToJson(const Item &item);
std::optional<Item> itemFromJson(const QJsonObject &o);

// Reading and writing the JSON state files (history.json, pins.json). read()
// gives an empty object for a missing file; a file that does not parse is
// copied aside to <path>.bad first. write() creates the folder and replaces
// the file atomically (QSaveFile).
namespace StateFile {
QJsonObject read(const QString &path);
bool write(const QString &path, const QJsonObject &o);
}
