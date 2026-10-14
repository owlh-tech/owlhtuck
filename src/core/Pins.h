#pragma once

#include "core/Item.h"

#include <QList>
#include <QObject>
#include <QSet>

// pins.json in the state folder: everything the user pinned, in the user's
// own order. Each pin is a full Item, so the start page can draw it before
// its source has loaded. A missing or broken file is no pins (a broken one is
// copied aside to pins.json.bad first); every change is written atomically.
class Pins : public QObject
{
    Q_OBJECT

public:
    explicit Pins(const QString &path, QObject *parent = nullptr);

    QString path() const { return m_path; }
    QList<Item> items() const { return m_items; }
    bool contains(const QString &key) const { return m_keys.contains(key); }

    void pin(const Item &item);          // appends; pinning again refreshes the item in place
    void unpin(const QString &key);
    void move(const QString &key, int to);   // to is clamped to the list

signals:
    void changed();

private:
    void load();
    void save() const;
    int indexOf(const QString &key) const;

    QString m_path;
    QList<Item> m_items;
    QSet<QString> m_keys;   // contains() runs once per candidate per keystroke
};
