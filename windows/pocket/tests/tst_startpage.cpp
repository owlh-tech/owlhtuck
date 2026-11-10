#include "core/Item.h"
#include "ui/ItemModel.h"

#include <QQmlComponent>
#include <QQmlEngine>
#include <QQmlPropertyMap>
#include <QQuickItem>
#include <QtTest>
#include <QtQml/qqmlextensionplugin.h>

Q_IMPORT_QML_PLUGIN(PocketPlugin)

// The start page's keyboard menu, on the real QML (module Pocket): with more
// pins than fit in a row, Down and Up must move by row through the grid, and
// only leave it at its top edge, for All apps and then Recent above.
class TestStartPage : public QObject
{
    Q_OBJECT

    QQmlEngine m_engine;
    QQmlPropertyMap m_pocket;
    ItemModel m_pins, m_recent;
    std::unique_ptr<QObject> m_page;

    static QList<Item> items(int n, const QString &prefix)
    {
        QList<Item> out;
        for (int i = 0; i < n; ++i) {
            Item it;
            it.key = prefix + QString::number(i);
            it.title = prefix + QString::number(i);
            out.append(it);
        }
        return out;
    }
    QString zone() const { return m_page->property("zone").toString(); }
    int index() const { return m_page->property("index").toInt(); }
    void call(const char *fn) { QVERIFY(QMetaObject::invokeMethod(m_page.get(), fn)); }

private slots:
    void init()
    {
        m_pins.setItems(items(12, QStringLiteral("pin")));
        m_recent.setItems(items(3, QStringLiteral("recent")));
        m_pocket.insert(QStringLiteral("pins"), QVariant::fromValue<QObject *>(&m_pins));
        m_pocket.insert(QStringLiteral("recent"), QVariant::fromValue<QObject *>(&m_recent));
        m_pocket.insert(QStringLiteral("profile"), QVariantMap());
        m_pocket.insert(QStringLiteral("stats"), QVariantMap());
        m_pocket.insert(QStringLiteral("accent"), QColor(0x60, 0xcd, 0xff));
        QQmlComponent c(&m_engine, QStringLiteral("Pocket"), QStringLiteral("StartPage"));
        QJSValue px = m_engine.evaluate(QStringLiteral("(function (v) { return v })"));
        m_page.reset(c.createWithInitialProperties({
            { QStringLiteral("pocket"), QVariant::fromValue<QObject *>(&m_pocket) },
            { QStringLiteral("px"), QVariant::fromValue(px) },
            { QStringLiteral("iconSize"), QVariant::fromValue(px) },
        }));
        QVERIFY2(m_page, qPrintable(c.errorString()));
        call("reset");
    }
    void cleanup() { m_page.reset(); }

    void opensOnTheFirstTile()
    {
        QCOMPARE(zone(), QStringLiteral("pins"));
        QCOMPARE(index(), 0);
    }

    // The bug: Down from the first row jumped to Recent.
    void downMovesToTheNextRow()
    {
        call("moveRight");
        call("moveRight");                 // tile 2
        call("moveDown");
        QCOMPARE(zone(), QStringLiteral("pins"));
        QCOMPARE(index(), 10);             // the same column, one row down
    }

    void downOnAShortLastRowTakesItsLastTile()
    {
        for (int i = 0; i < 6; ++i) call("moveRight");   // tile 6; row 2 holds 8..11
        call("moveDown");
        QCOMPARE(index(), 11);
    }

    void downStaysOnTheBottomRow()
    {
        call("moveDown");
        call("moveDown");
        QCOMPARE(zone(), QStringLiteral("pins"));
        QCOMPARE(index(), 8);
    }

    // Up goes back the way it came: rows, then All apps, then Recent from
    // its bottom row.
    void upClimbsToAllAppsAndRecent()
    {
        call("moveDown");                  // 8
        call("moveUp");
        QCOMPARE(index(), 0);
        call("moveUp");
        QCOMPARE(zone(), QStringLiteral("allApps"));
        call("moveUp");
        QCOMPARE(zone(), QStringLiteral("recent"));
        QCOMPARE(index(), 2);
        call("moveDown");                  // the last Recent row: on to All apps
        QCOMPARE(zone(), QStringLiteral("allApps"));
        call("moveDown");
        QCOMPARE(zone(), QStringLiteral("pins"));
        QCOMPARE(index(), 0);
    }

    // Rename edits one tile and selects it; reopening (reset) or the tiles
    // changing under it ends it.
    void renameSelectsTheTileAndEnds()
    {
        auto renaming = [this] { return m_page->property("renaming").toInt(); };
        QCOMPARE(renaming(), -1);
        QVERIFY(QMetaObject::invokeMethod(m_page.get(), "beginRename", Q_ARG(QVariant, 99)));
        QCOMPARE(renaming(), -1);
        call("moveUp");                    // All apps
        QVERIFY(QMetaObject::invokeMethod(m_page.get(), "beginRename", Q_ARG(QVariant, 3)));
        QCOMPARE(renaming(), 3);
        QCOMPARE(zone(), QStringLiteral("pins"));
        QCOMPARE(index(), 3);
        call("reset");
        QCOMPARE(renaming(), -1);
        QVERIFY(QMetaObject::invokeMethod(m_page.get(), "beginRename", Q_ARG(QVariant, 2)));
        QSignalSpy ended(m_page.get(), SIGNAL(renameEnded()));
        m_pins.setItems(items(11, QStringLiteral("pin")));
        QCOMPARE(ended.size(), 1);
    }
};

QTEST_MAIN(TestStartPage)
#include "tst_startpage.moc"
