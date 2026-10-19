#pragma once

#include "core/Item.h"

#include <QAbstractListModel>
#include <QColor>
#include <QDateTime>
#include <QList>
#include <QPair>

// A list of Items for QML: the results (with section headers and a top hit
// as rows of their own), the pins, Recent and All apps. Header rows can't be
// selected; `next`/`prev` skip them so the arrow keys only land on items.
class ItemModel : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int count READ rowCount NOTIFY countChanged)

public:
    enum Role {
        KindRole = Qt::UserRole + 1,   // "app", "window", "folder", ... "header"
        KeyRole,
        TitleRole,
        TitleHtmlRole,                 // the title with the matched part in the accent colour
        SubtitleRole,
        IconRole,
        TargetRole,
        TopRole,                       // the top hit
        HeaderRole,                    // a section header row
        WhenRole,                      // "2 min ago", "yesterday", "Mon" (Recent)
        DataRole,                      // Item::data
    };

    struct Row
    {
        Item item;
        bool header = false;
        bool top = false;
        QList<QPair<int, int>> spans;
        QDateTime when;
    };

    explicit ItemModel(QObject *parent = nullptr);

    void setRows(const QList<Row> &rows);
    void setItems(const QList<Item> &items);
    void setAccent(const QColor &c) { m_accent = c; }
    const Row *row(int i) const { return i >= 0 && i < m_rows.size() ? &m_rows[i] : nullptr; }
    const QList<Row> &rows() const { return m_rows; }

    // The selectable row after / before i (wrapping off: stays at the ends);
    // -1 when there is none.
    Q_INVOKABLE int next(int i) const;
    Q_INVOKABLE int prev(int i) const;
    Q_INVOKABLE int first() const { return next(-1); }
    Q_INVOKABLE QVariantMap get(int i) const;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    static QString kindName(ItemKind k);
    static QString whenText(const QDateTime &when, const QDateTime &now = QDateTime::currentDateTime());

signals:
    void countChanged();

private:
    QString titleHtml(const Row &r) const;

    QList<Row> m_rows;
    QColor m_accent = QColor(0x60, 0xcd, 0xff);
};
