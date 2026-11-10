#pragma once

#include "core/Item.h"

#include <QHash>
#include <QList>
#include <QObject>
#include <QSet>

// pins.json in the state folder: everything the user pinned, in the user's
// own order. Each pin is a full Item, so the start page can draw it before
// its source has loaded. A missing or broken file is no pins (a broken one is
// copied aside to pins.json.bad first); every change is written atomically.
//
// A pin can have a name of the user's own, kept apart from the item (a
// "name" next to it in the file), so pinning again, which refreshes the item,
// never loses it. shown() puts it in place of the item's title.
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

    // The user's own name for a pin; "" when it has none.
    QString name(const QString &key) const { return m_names.value(key); }
    // "" (or the item's own title) goes back to the item's own title.
    void rename(const QString &key, const QString &name);
    // A pinned site's page title, looked up once: it becomes the pin's own
    // title, and the address it had moves to the keywords so typing it still
    // finds the pin. An empty title only marks the lookup as done (data
    // "titled"), so it is not asked again.
    void setPageTitle(const QString &key, const QString &title);

    // The item as Pocket shows it: a pinned item with a name of the user's
    // own takes it as its title and keeps its own title as a keyword. A
    // pinned site also takes the pin's title (its page title). Anything else
    // is returned as it came.
    Item shown(Item item) const;
    // The item with its own title back, for what history keeps.
    Item plain(Item item) const;

signals:
    void changed();

private:
    void load();
    void save() const;
    int indexOf(const QString &key) const;

    QString m_path;
    QList<Item> m_items;
    QSet<QString> m_keys;   // contains() runs once per candidate per keystroke
    QHash<QString, QString> m_names;   // key -> the user's own name
};
