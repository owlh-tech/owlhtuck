#include "win/SettingsPages.h"
#include "win/SystemInfo.h"
#include "win/Windows.h"

#include <QElapsedTimer>
#include <QSet>
#include <QtTest>

// Reads only. Nothing here locks, sleeps, restarts, switches or closes a
// window: the tests run on the machine someone is working at.
class TestSystem : public QObject
{
    Q_OBJECT

private slots:
    void profile()
    {
        QElapsedTimer t;
        t.start();
        const Profile p = readProfile();
        qInfo() << "profile in" << t.elapsed() << "ms:" << p.displayName << p.userName << p.machine << p.edition
                << p.version << p.picturePath;
        QVERIFY(!p.displayName.isEmpty());
        QVERIFY(!p.userName.isEmpty());
        QVERIFY(!p.machine.isEmpty());
        QVERIFY(p.edition.contains(QLatin1String("Windows")));
        QVERIFY(!p.version.isEmpty());
        // ProductName says "Windows 10" on Windows 11; the build decides.
        if (QSysInfo::kernelVersion().section(QLatin1Char('.'), 2, 2).toInt() >= 22000)
            QVERIFY(!p.edition.contains(QLatin1String("Windows 10")));
        if (!p.picturePath.isEmpty()) QVERIFY(QFileInfo(p.picturePath).isFile());
    }

    void stats()
    {
        readStats();   // the first call opens the WLAN handle
        QElapsedTimer t;
        t.start();
        const Stats s = readStats();
        const qint64 ms = t.elapsed();
        qInfo() << "stats in" << ms << "ms:" << s.uptimeMs << s.network << s.memUsed << s.memTotal << s.diskFree
                << s.diskTotal << s.battery << s.charging;
        QVERIFY(s.uptimeMs > 0);
        QVERIFY(s.memTotal > 0);
        QVERIFY(s.memUsed <= s.memTotal);
        QVERIFY(s.diskTotal > 0);
        QVERIFY(s.diskFree <= s.diskTotal);
        QVERIFY(s.battery >= -1 && s.battery <= 100);
        QVERIFY(!s.network.isEmpty());
        QVERIFY2(ms < 50, qPrintable(QStringLiteral("readStats took %1 ms").arg(ms)));
        t.restart();
        for (int i = 0; i < 20; ++i) readStats();
        qInfo() << "stats average" << t.elapsed() / 20.0 << "ms";
    }

    void windows()
    {
        QElapsedTimer t;
        t.start();
        const QList<Item> ws = openWindows();
        qInfo() << "windows in" << t.elapsed() << "ms:" << ws.size();
        QVERIFY(!ws.isEmpty());
        QSet<QString> keys;
        for (const Item &w : ws) {
            qInfo() << "  " << w.title << "|" << w.subtitle << w.data.value(QStringLiteral("pid")).toInt();
            QCOMPARE(w.kind, ItemKind::Window);
            QVERIFY(!w.title.isEmpty());
            QVERIFY(!w.subtitle.isEmpty());
            QCOMPARE(w.data.value(QStringLiteral("app")).toString(), w.subtitle);
            QVERIFY(w.data.value(QStringLiteral("pid")).toInt() > 0);
            QVERIFY(w.key.startsWith(QLatin1String("window:")));
            QCOMPARE(w.key, QStringLiteral("window:") + w.target);
            QCOMPARE(w.icon, QStringLiteral("image://pocket-windowicon/") + w.target);
            QVERIFY(IsWindow(windowFromHex(w.target)));
            QCOMPARE(windowHex(windowFromHex(w.target)), w.target);
            QVERIFY(!keys.contains(w.key));
            keys.insert(w.key);
        }
        // A second listing is served from the name cache.
        t.restart();
        openWindows();
        qInfo() << "windows again in" << t.elapsed() << "ms";
    }

    void windowIcons()
    {
        const QList<Item> ws = openWindows();
        QVERIFY(!ws.isEmpty());
        WindowIcons icons;
        int drawn = 0;
        for (const Item &w : ws) {
            QSize size;
            const QImage img = icons.requestImage(w.target, &size, QSize(32, 32));
            if (!img.isNull()) {
                QCOMPARE(img.size(), QSize(32, 32));
                QCOMPARE(size, QSize(32, 32));
                ++drawn;
            }
        }
        qInfo() << "icons:" << drawn << "of" << ws.size();
        QVERIFY(drawn > 0);
        QVERIFY(icons.requestImage(QStringLiteral("0"), nullptr, QSize(32, 32)).isNull());
    }

    void settings()
    {
        const QList<Item> pages = settingsPages();
        qInfo() << "settings pages:" << pages.size();
        QVERIFY(pages.size() >= 60);
        QSet<QString> keys;
        for (const Item &p : pages) {
            QCOMPARE(p.kind, ItemKind::Setting);
            QVERIFY2(p.target.startsWith(QLatin1String("ms-settings:")), qPrintable(p.target));
            QCOMPARE(p.key, QStringLiteral("setting:") + p.target);
            QVERIFY(!p.title.isEmpty());
            QVERIFY(p.subtitle.startsWith(QLatin1String("Settings")));
            QVERIFY2(p.icon.startsWith(QLatin1String("glyph:")) && p.icon.size() > 6, qPrintable(p.title));
            bool ok = false;
            p.icon.mid(6).toUInt(&ok, 16);
            QVERIFY2(ok, qPrintable(p.icon));
            QVERIFY2(!keys.contains(p.key), qPrintable(p.key));
            keys.insert(p.key);
        }
        auto find = [&](const QString &uri) {
            for (const Item &p : pages)
                if (p.target == uri) return p;
            return Item();
        };
        const Item night = find(QStringLiteral("ms-settings:nightlight"));
        QCOMPARE(night.title, QStringLiteral("Night light"));
        QCOMPARE(night.subtitle, QStringLiteral("Settings > System > Display"));
        QCOMPARE(find(QStringLiteral("ms-settings:bluetooth")).icon, QStringLiteral("glyph:E702"));
        QCOMPARE(find(QStringLiteral("ms-settings:windowsupdate")).icon, QStringLiteral("glyph:E895"));
    }

    void commands()
    {
        const QList<Item> cmds = systemCommands();
        QCOMPARE(cmds.size(), 6);
        const QHash<QString, bool> confirm = {
            { QStringLiteral("lock"), false }, { QStringLiteral("sleep"), false },
            { QStringLiteral("restart"), true }, { QStringLiteral("shutdown"), true },
            { QStringLiteral("signout"), true }, { QStringLiteral("emptybin"), true },
        };
        QSet<QString> seen;
        for (const Item &c : cmds) {
            QCOMPARE(c.kind, ItemKind::System);
            QVERIFY2(confirm.contains(c.target), qPrintable(c.target));
            QCOMPARE(c.key, QStringLiteral("system:") + c.target);
            QCOMPARE(c.data.value(QStringLiteral("confirm")).toBool(), confirm.value(c.target));
            QVERIFY(c.icon.startsWith(QLatin1String("glyph:")));
            QVERIFY(!c.title.isEmpty());
            QVERIFY(!c.keywords.isEmpty());
            seen.insert(c.target);
        }
        QCOMPARE(seen.size(), 6);
    }
};

QTEST_MAIN(TestSystem)
#include "tst_system.moc"
