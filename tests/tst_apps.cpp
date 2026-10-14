#include "win/AppIcons.h"
#include "win/Apps.h"
#include "win/Launcher.h"

#include <QElapsedTimer>
#include <QFileInfo>
#include <QQuickTextureFactory>
#include <QSignalSpy>
#include <QUrl>
#include <QtTest>

// Nothing here launches anything: the user is at the machine. Launcher is
// tested through what it would run and through calls that are refused before
// anything starts.

namespace {

// On every Windows 11, whatever the display language.
const QString kSettings = QStringLiteral("windows.immersivecontrolpanel_cw5n1h2txyewy!microsoft.windows.immersivecontrolpanel");
const QString kExplorer = QStringLiteral("Microsoft.Windows.Explorer");

bool opaqueSomewhere(const QImage &img)
{
    for (int y = 0; y < img.height(); ++y)
        for (int x = 0; x < img.width(); ++x)
            if (qAlpha(img.pixel(x, y)) > 0) return true;
    return false;
}

} // namespace

class TestApps : public QObject
{
    Q_OBJECT

    QList<Item> m_items;

    const Item *find(const QString &target) const
    {
        for (const Item &i : m_items)
            if (i.target.compare(target, Qt::CaseInsensitive) == 0) return &i;
        return nullptr;
    }

private slots:
    void initTestCase()
    {
        QElapsedTimer t;
        t.start();
        m_items = Apps::enumerate();
        qInfo("enumerated %lld apps in %lld ms", qint64(m_items.size()), t.elapsed());
        QVERIFY2(t.elapsed() < 5000, "enumeration took too long");
    }

    // Apps

    void enumeratesMany() { QVERIFY(m_items.size() > 10); }

    void everyItemIsComplete()
    {
        QSet<QString> keys;
        for (const Item &i : std::as_const(m_items)) {
            QCOMPARE(i.kind, ItemKind::App);
            QVERIFY2(!i.title.isEmpty(), qPrintable(i.key));
            QVERIFY(!i.target.isEmpty());
            QCOMPARE(i.key, QStringLiteral("app:") + i.target);
            QCOMPARE(i.icon, pocket::AppIcons::appSource(i.target));
            QVERIFY(i.data.contains(QStringLiteral("packaged")));
            QVERIFY2(!keys.contains(i.key), qPrintable(i.key));
            keys.insert(i.key);
        }
    }

    void includesKnownApps()
    {
        const Item *settings = find(kSettings);
        QVERIFY(settings);
        QVERIFY(settings->data.value(QStringLiteral("packaged")).toBool());
        const Item *explorer = find(kExplorer);
        QVERIFY(explorer);
        QVERIFY(!explorer->data.value(QStringLiteral("packaged")).toBool());
    }

    void classicAppsCarryTheirProgram()
    {
        int withPath = 0;
        for (const Item &i : std::as_const(m_items)) {
            const QString path = i.data.value(QStringLiteral("path")).toString();
            if (path.isEmpty()) continue;
            QVERIFY(!i.data.value(QStringLiteral("packaged")).toBool());
            ++withPath;
        }
        QVERIFY(withPath > 0);
    }

    void leavesOutClutter()
    {
        QVERIFY(Apps::isClutter(QStringLiteral("Uninstall Node.js"), QStringLiteral("C:\\Windows\\SysWOW64\\msiexec.exe")));
        QVERIFY(Apps::isClutter(QStringLiteral("Solibri Uninstaller"), QStringLiteral("C:\\Program Files\\Solibri\\uninstall Solibri.exe")));
        QVERIFY(Apps::isClutter(QStringLiteral("Foo"), QStringLiteral("C:\\Program Files\\Foo\\unins000.exe")));
        QVERIFY(Apps::isClutter(QStringLiteral("Node.js website"), QStringLiteral("https://nodejs.org/")));
        QVERIFY(Apps::isClutter(QStringLiteral("HWiNFO Manual"), QStringLiteral("C:\\Program Files\\HWiNFO64\\HWiNFO Manual.pdf")));
        QVERIFY(Apps::isClutter(QStringLiteral("Help"), QStringLiteral("{7C5A40EF-A0FB-4BFC-874A-C0F2E0B9FA8E}\\Inno Setup 6\\ISetup.chm")));
        QVERIFY(Apps::isClutter(QStringLiteral("Website"), QStringLiteral("C:\\Program Files\\VideoLAN\\VLC\\VideoLAN Website.url")));
        QVERIFY(!Apps::isClutter(QStringLiteral("VLC media player"), QStringLiteral("C:\\Program Files\\VideoLAN\\VLC\\vlc.exe")));
        QVERIFY(!Apps::isClutter(QStringLiteral("Examples"), QStringLiteral("C:\\Program Files (x86)\\Inno Setup 6\\Examples")));
        QVERIFY(!Apps::isClutter(QStringLiteral("Terminal"), QStringLiteral("Microsoft.WindowsTerminal_8wekyb3d8bbwe!App")));
        for (const Item &i : std::as_const(m_items)) {
            QVERIFY2(!i.title.contains(QStringLiteral("uninstall"), Qt::CaseInsensitive), qPrintable(i.title));
            QVERIFY2(!i.target.startsWith(QStringLiteral("http"), Qt::CaseInsensitive), qPrintable(i.target));
        }
    }

    void noDuplicates()
    {
        QSet<QString> seen;
        for (const Item &i : std::as_const(m_items)) {
            const QString path = i.data.value(QStringLiteral("path")).toString();
            const QString same = i.title.toLower() + u'|' + (path.isEmpty() ? i.target : path).toLower();
            QVERIFY2(!seen.contains(same), qPrintable(same));
            seen.insert(same);
        }
    }

    void loadsAsynchronously()
    {
        Apps apps;
        QSignalSpy spy(&apps, &Apps::changed);
        QVERIFY(!apps.loaded());
        QVERIFY(spy.wait(10000));
        QVERIFY(apps.loaded());
        QCOMPARE(apps.items().size(), m_items.size());
        // A refresh that finds nothing new says nothing.
        apps.refresh();
        QVERIFY(!spy.wait(3000));
        QCOMPARE(spy.count(), 1);
    }

    // AppIcons

    void snapsSizes()
    {
        QCOMPARE(pocket::AppIcons::snap(0), 32);
        QCOMPARE(pocket::AppIcons::snap(-1), 32);
        QCOMPARE(pocket::AppIcons::snap(10), 16);
        QCOMPARE(pocket::AppIcons::snap(16), 16);
        QCOMPARE(pocket::AppIcons::snap(18), 20);   // a tie goes to the bigger
        QCOMPARE(pocket::AppIcons::snap(25), 24);
        QCOMPARE(pocket::AppIcons::snap(30), 32);
        QCOMPARE(pocket::AppIcons::snap(40), 48);
        QCOMPARE(pocket::AppIcons::snap(60), 64);
        QCOMPARE(pocket::AppIcons::snap(100), 96);
        QCOMPARE(pocket::AppIcons::snap(200), 256);
        QCOMPARE(pocket::AppIcons::snap(1000), 256);
    }

    void sourcesRoundTrip()
    {
        for (const QString &s : { kSettings, QStringLiteral("{6D809377-6AF0-444B-8957-A3773F02200E}\\Git\\cmd\\git-gui.exe"),
                                  QStringLiteral("C:\\a b\\100% #1?.txt") }) {
            const QString src = pocket::AppIcons::appSource(s);
            const QString id = src.mid(QStringLiteral("image://pocket-appicon/").size());
            QVERIFY(!id.contains(u'#') && !id.contains(u'?') && !id.contains(u' ') && !id.contains(u'\\'));
            QCOMPARE(QUrl::fromPercentEncoding(id.toUtf8()), s);
            // What QML hands the provider: the URL's path as Qt prints it.
            const QUrl url(src);
            QCOMPARE(QUrl::fromPercentEncoding(url.toString(QUrl::RemoveScheme | QUrl::RemoveAuthority).mid(1).toUtf8()), s);
        }
    }

    void packagedAppIcon()
    {
        for (int px : { 16, 24, 32, 48 }) {
            const QImage img = pocket::AppIcons::appIcon(kSettings, px);
            QVERIFY(!img.isNull());
            QCOMPARE(img.size(), QSize(px, px));
            QVERIFY(opaqueSomewhere(img));
        }
    }

    void classicAppIcon()
    {
        const QImage img = pocket::AppIcons::appIcon(kExplorer, 32);
        QVERIFY(!img.isNull());
        QCOMPARE(img.size(), QSize(32, 32));
        QVERIFY(opaqueSomewhere(img));
    }

    void unknownAppHasNoIcon() { QVERIFY(pocket::AppIcons::appIcon(QStringLiteral("No.Such.App_xyz!App"), 32).isNull()); }

    void folderIcon()
    {
        const QImage img = pocket::AppIcons::fileIcon(QStringLiteral("C:\\Windows"), 48);
        QVERIFY(!img.isNull());
        QCOMPARE(img.size(), QSize(48, 48));
        QVERIFY(opaqueSomewhere(img));
    }

    void providerSnapsAndAnswers_data()
    {
        QTest::addColumn<int>("kind");
        QTest::addColumn<QString>("source");
        QTest::addColumn<int>("asked");
        QTest::addColumn<int>("expected");
        QTest::newRow("app 30") << int(pocket::AppIcons::App) << pocket::AppIcons::appSource(kSettings) << 30 << 32;
        QTest::newRow("app 20") << int(pocket::AppIcons::App) << pocket::AppIcons::appSource(kExplorer) << 20 << 20;
        QTest::newRow("file 40") << int(pocket::AppIcons::File) << pocket::AppIcons::fileSource(QStringLiteral("C:\\Windows")) << 40 << 48;
        QTest::newRow("cached") << int(pocket::AppIcons::File) << pocket::AppIcons::fileSource(QStringLiteral("C:\\Windows")) << 40 << 48;
    }

    void providerSnapsAndAnswers()
    {
        QFETCH(int, kind);
        QFETCH(QString, source);
        QFETCH(int, asked);
        QFETCH(int, expected);
        pocket::AppIcons provider{ pocket::AppIcons::Kind(kind) };
        const QString id = source.section(u'/', 3);
        QQuickImageResponse *r = provider.requestImageResponse(id, QSize(asked, asked));
        QSignalSpy spy(r, &QQuickImageResponse::finished);
        QVERIFY(spy.wait(5000));
        QQuickTextureFactory *f = r->textureFactory();
        QVERIFY(f);
        QCOMPARE(f->image().size(), QSize(expected, expected));
        delete f;
        delete r;
    }

    // Launcher (nothing is run)

    void terminalCommand()
    {
        const Launcher::Command c = Launcher::terminalCommand(QStringLiteral("C:\\"));
        QVERIFY(!c.program.isEmpty());
        QCOMPARE(c.directory, QStringLiteral("C:\\"));
        if (!Launcher::terminalPath().isEmpty()) {
            QCOMPARE(c.program, Launcher::terminalPath());
            QCOMPARE(c.arguments, QStringLiteral("-d \"C:\\.\""));
            const Launcher::Command d = Launcher::terminalCommand(QStringLiteral("C:\\a;b"));
            QCOMPARE(d.arguments, QStringLiteral("-d \"C:\\a\\;b\""));
        } else {
            QVERIFY(c.arguments.startsWith(QStringLiteral("/K cd /d ")));
        }
        qInfo() << "terminal:" << c.program << c.arguments;
    }

    void vsCodeCommand()
    {
        const QString code = Launcher::vsCodePath();
        const Launcher::Command c = Launcher::vsCodeCommand(QStringLiteral("C:\\Windows"));
        if (code.isEmpty()) {
            QVERIFY(c.program.isEmpty());
            QVERIFY(!Launcher::openInVSCode(QStringLiteral("C:\\Windows")));   // refused before anything runs
        } else {
            QVERIFY(QFileInfo(code).isFile());
            QCOMPARE(c.program, code);
            QCOMPARE(c.arguments, QStringLiteral("\"C:\\Windows\""));
        }
        qInfo() << "vs code:" << (code.isEmpty() ? QStringLiteral("(not installed)") : code);
    }

    void findsShortcuts()
    {
        QVERIFY(Launcher::shortcutFor(kSettings).isEmpty());   // packaged: none
        QVERIFY(Launcher::shortcutFor(QStringLiteral("No.Such.App")).isEmpty());
        int found = 0, tried = 0;
        for (const Item &i : std::as_const(m_items)) {
            if (i.data.value(QStringLiteral("path")).toString().isEmpty()) continue;
            if (++tried > 15) break;
            const QString lnk = Launcher::shortcutFor(i.target);
            if (lnk.isEmpty()) continue;
            QVERIFY(lnk.endsWith(QStringLiteral(".lnk"), Qt::CaseInsensitive));
            QVERIFY(QFileInfo::exists(lnk));
            ++found;
        }
        qInfo("shortcuts found for %d of %d classic apps", found, qMin(tried, 15));
        QVERIFY(found > 0);
    }

    void refusesBadInput()
    {
        // Each of these is refused before any thread or shell call.
        QVERIFY(!Launcher::openApp(QString()));
        QVERIFY(!Launcher::openPath(QString()));
        QVERIFY(!Launcher::openWith(QString()));
        QVERIFY(!Launcher::showInFolder(QString()));
        QVERIFY(!Launcher::openAppLocation(QString()));
        QVERIFY(!Launcher::openUri(QStringLiteral("C:\\Windows")));
        QVERIFY(!Launcher::openUri(QStringLiteral("nothing")));
        QVERIFY(!Launcher::openInTerminal(QString()));
        QVERIFY(!Launcher::openInVSCode(QString()));
    }
};

QTEST_MAIN(TestApps)
#include "tst_apps.moc"
