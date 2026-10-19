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
    // One unreadable or duplicated entry is skipped; the rest of the pins stay.
    for (const QJsonValue &v : StateFile::read(m_path).value(QStringLiteral("pins")).toArray()) {
        std::optional<Item> item = itemFromJson(v.toObject());
        if (!item || m_keys.contains(item->key)) continue;
        m_keys.insert(item->key);
        m_items.append(*item);
    }
}

void Pins::save() const
{
    QJsonArray pins;
    for (const Item &item : m_items) pins.append(itemToJson(item));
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
    if (i >= 0)
        m_items[i] = item;
    else {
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
