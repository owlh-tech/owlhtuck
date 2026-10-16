#include "ItemModel.h"

#include <QLocale>

ItemModel::ItemModel(QObject *parent) : QAbstractListModel(parent) {}

void ItemModel::setRows(const QList<Row> &rows)
{
    int before = m_rows.size();
    beginResetModel();
    m_rows = rows;
    endResetModel();
    if (before != m_rows.size()) emit countChanged();
}

void ItemModel::setItems(const QList<Item> &items)
{
    QList<Row> rows;
    rows.reserve(items.size());
    for (const Item &it : items) rows.append(Row{ it });
    setRows(rows);
}

int ItemModel::next(int i) const
{
    for (int j = i + 1; j < m_rows.size(); ++j)
        if (!m_rows[j].header) return j;
    return -1;
}

int ItemModel::prev(int i) const
{
    for (int j = qMin(i, int(m_rows.size())) - 1; j >= 0; --j)
        if (!m_rows[j].header) return j;
    return -1;
}

QVariantMap ItemModel::get(int i) const
{
    QVariantMap m;
    const Row *r = row(i);
    if (!r) return m;
    const QHash<int, QByteArray> names = roleNames();
    for (auto it = names.cbegin(); it != names.cend(); ++it)
        m.insert(QString::fromLatin1(it.value()), data(index(i), it.key()));
    return m;
}

int ItemModel::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : int(m_rows.size());
}

QString ItemModel::kindName(ItemKind k)
{
    switch (k) {
    case ItemKind::App: return QStringLiteral("app");
    case ItemKind::Window: return QStringLiteral("window");
    case ItemKind::Folder: return QStringLiteral("folder");
    case ItemKind::File: return QStringLiteral("file");
    case ItemKind::Setting: return QStringLiteral("setting");
    case ItemKind::System: return QStringLiteral("system");
    case ItemKind::Calculation: return QStringLiteral("calculation");
    case ItemKind::Conversion: return QStringLiteral("conversion");
    case ItemKind::Web: return QStringLiteral("web");
    case ItemKind::Url: return QStringLiteral("url");
    case ItemKind::Emoji: return QStringLiteral("emoji");
    case ItemKind::Clip: return QStringLiteral("clip");
    }
    return {};
}

// Recent's quiet times: "just now", "2 min ago", "3 h ago", "yesterday",
// a weekday within the week, else a short date.
QString ItemModel::whenText(const QDateTime &when, const QDateTime &now)
{
    if (!when.isValid()) return {};
    qint64 s = when.secsTo(now);
    if (s < 60) return QStringLiteral("just now");
    if (s < 3600) return QStringLiteral("%1 min ago").arg(s / 60);
    int days = when.date().daysTo(now.date());
    if (days == 0) return QStringLiteral("%1 h ago").arg(s / 3600);
    if (days == 1) return QStringLiteral("yesterday");
    QLocale en(QLocale::English);
    if (days < 7) return en.toString(when.date(), QStringLiteral("ddd"));
    if (when.date().year() == now.date().year()) return en.toString(when.date(), QStringLiteral("d MMM"));
    return en.toString(when.date(), QStringLiteral("d MMM yyyy"));
}

QString ItemModel::titleHtml(const Row &r) const
{
    const QString &t = r.item.title;
    if (r.spans.isEmpty()) return t.toHtmlEscaped();
    QString out;
    int at = 0;
    const QString open = QStringLiteral("<font color=\"%1\">").arg(m_accent.name());
    for (const auto &[start, len] : r.spans) {
        if (start < at || start + len > t.size()) continue;
        out += t.mid(at, start - at).toHtmlEscaped();
        out += open + t.mid(start, len).toHtmlEscaped() + QStringLiteral("</font>");
        at = start + len;
    }
    out += t.mid(at).toHtmlEscaped();
    return out;
}

QVariant ItemModel::data(const QModelIndex &index, int role) const
{
    const Row *r = row(index.row());
    if (!r) return {};
    switch (role) {
    case KindRole: return r->header ? QStringLiteral("header") : kindName(r->item.kind);
    case KeyRole: return r->item.key;
    case Qt::DisplayRole:
    case TitleRole: return r->item.title;
    case TitleHtmlRole: return titleHtml(*r);
    case SubtitleRole: return r->item.subtitle;
    case IconRole: return r->item.icon;
    case TargetRole: return r->item.target;
    case TopRole: return r->top;
    case HeaderRole: return r->header;
    case WhenRole: return whenText(r->when);
    case DataRole: return r->item.data;
    }
    return {};
}

QHash<int, QByteArray> ItemModel::roleNames() const
{
    return {
        { KindRole, "kind" },       { KeyRole, "key" },       { TitleRole, "title" },
        { TitleHtmlRole, "titleHtml" }, { SubtitleRole, "subtitle" }, { IconRole, "icon" },
        { TargetRole, "target" },   { TopRole, "topHit" },       { HeaderRole, "header" },
        { WhenRole, "when" },       { DataRole, "data" },
    };
}
