#include "Pins.h"

#include "History.h"   // itemToJson / itemFromJson / StateFile, shared with history.json

#include <QJsonArray>

Pins::Pins(const QString &path, QObject *parent) : QObject(parent), m_path(path)
{
    load();
}

void Pins::load()
{
    m_items.clear();
    m_keys.clear();
    m_names.clear();
    // One unreadable or duplicated entry is skipped; the rest of the pins stay.
    for (const QJsonValue &v : StateFile::read(m_path).value(QStringLiteral("pins")).toArray()) {
        const QJsonObject o = v.toObject();
        std::optional<Item> item = itemFromJson(o);
        if (!item || m_keys.contains(item->key)) continue;
        m_keys.insert(item->key);
        m_items.append(*item);
        const QString name = o.value(QStringLiteral("name")).toString().trimmed();
        if (!name.isEmpty()) m_names.insert(item->key, name);
    }
}

void Pins::save() const
{
    QJsonArray pins;
    for (const Item &item : m_items) {
        QJsonObject o = itemToJson(item);
        const QString name = m_names.value(item.key);
        if (!name.isEmpty()) o.insert(QStringLiteral("name"), name);
        pins.append(o);
    }
    QJsonObject root;
    root.insert(QStringLiteral("version"), 1);
    root.insert(QStringLiteral("pins"), pins);
    StateFile::write(m_path, root);
}

int Pins::indexOf(const QString &key) const
{
    if (!m_keys.contains(key)) return -1;
    for (int i = 0; i < m_items.size(); ++i)
        if (m_items[i].key == key) return i;
    return -1;
}

void Pins::pin(const Item &item)
{
    if (item.key.isEmpty()) return;
    // Pinning something already pinned keeps its place and takes the newer
    // details (a renamed app, a new icon).
    const int i = indexOf(item.key);
    if (i >= 0) {
        // What it was found as may carry the user's name as its title, and
        // a site its page title: neither should come back as the item's own.
        Item fresh = item;
        if (fresh.title == m_names.value(item.key) || m_items[i].data.value(QStringLiteral("titled")).toBool()) {
            fresh.title = m_items[i].title;
            fresh.keywords = m_items[i].keywords;
            if (m_items[i].data.contains(QStringLiteral("titled")))
                fresh.data.insert(QStringLiteral("titled"), m_items[i].data.value(QStringLiteral("titled")));
        }
        m_items[i] = fresh;
    } else {
        m_items.append(item);
        m_keys.insert(item.key);
    }
    save();
    emit changed();
}

void Pins::unpin(const QString &key)
{
    const int i = indexOf(key);
    if (i < 0) return;
    m_items.removeAt(i);
    m_keys.remove(key);
    m_names.remove(key);
    save();
    emit changed();
}

void Pins::move(const QString &key, int to)
{
    const int from = indexOf(key);
    if (from < 0) return;
    to = qBound(0, to, int(m_items.size()) - 1);
    if (to == from) return;
    m_items.move(from, to);
    save();
    emit changed();
}

void Pins::rename(const QString &key, const QString &name)
{
    const int i = indexOf(key);
    if (i < 0) return;
    const QString n = name.simplified();
    if (n.isEmpty() || n == m_items[i].title) {
        if (!m_names.remove(key)) return;
    } else {
        if (m_names.value(key) == n) return;
        m_names.insert(key, n);
    }
    save();
    emit changed();
}

void Pins::setPageTitle(const QString &key, const QString &title)
{
    const int i = indexOf(key);
    if (i < 0) return;
    Item &item = m_items[i];
    const QString t = title.simplified();
    if (!t.isEmpty() && t != item.title) {
        if (!item.title.isEmpty() && !item.keywords.contains(item.title)) item.keywords.append(item.title);
        item.title = t;
    }
    item.data.insert(QStringLiteral("titled"), true);
    save();
    emit changed();
}

Item Pins::shown(Item item) const
{
    const int i = indexOf(item.key);
    if (i < 0) return item;
    const Item &pinned = m_items[i];
    const QString name = m_names.value(item.key);
    if (item.kind == ItemKind::Url && item.title != pinned.title) {
        // Typed or from history, a site has its address as its title.
        if (!item.keywords.contains(item.title)) item.keywords.append(item.title);
        item.title = pinned.title;
    }
    if (!name.isEmpty() && name != item.title) {
        if (!item.keywords.contains(item.title)) item.keywords.append(item.title);
        item.title = name;
    }
    return item;
}

Item Pins::plain(Item item) const
{
    const int i = indexOf(item.key);
    if (i >= 0 && !m_names.value(item.key).isEmpty() && item.title == m_names.value(item.key))
        item.title = m_items[i].title;
    return item;
}
