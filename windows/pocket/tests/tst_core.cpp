#include "core/Actions.h"
#include "core/Hotkey.h"
#include "core/Settings.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
#include <QtTest>

class TestCore : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;
    QString path() const { return m_dir.filePath(QStringLiteral("settings.json")); }
    void write(const QByteArray &text)
    {
        QFile f(path());
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write(text);
    }
    QJsonObject reread()
    {
        QFile f(path());
        if (!f.open(QIODevice::ReadOnly)) return {};
        return QJsonDocument::fromJson(f.readAll()).object();
    }

private slots:
    void cleanup() { QFile::remove(path()); }

    // Hotkey

    void parsesDefault()
    {
        auto h = parseHotkey(QStringLiteral("ctrl+shift+space"));
        QVERIFY(h);
        QVERIFY(h->ctrl && h->shift && !h->alt && !h->win);
        QCOMPARE(h->key, QStringLiteral("space"));
    }
    void ignoresCaseAndSpaces()
    {
        auto h = parseHotkey(QStringLiteral(" Alt + Space "));
        QVERIFY(h);
        QVERIFY(h->alt && !h->ctrl);
        QCOMPARE(h->key, QStringLiteral("space"));
    }
    void parsesLettersDigitsAndFunctionKeys()
    {
        QCOMPARE(parseHotkey(QStringLiteral("win+alt+P"))->key, QStringLiteral("p"));
        QCOMPARE(parseHotkey(QStringLiteral("ctrl+7"))->key, QStringLiteral("7"));
        QCOMPARE(parseHotkey(QStringLiteral("ctrl+F12"))->key, QStringLiteral("f12"));
        QVERIFY(parseHotkey(QStringLiteral("control+alt+space")));
    }
    void rejectsGarbage()
    {
        QVERIFY(!parseHotkey(QString()));
        QVERIFY(!parseHotkey(QStringLiteral("space")));          // no modifier
        QVERIFY(!parseHotkey(QStringLiteral("ctrl+")));
        QVERIFY(!parseHotkey(QStringLiteral("ctrl+shift")));     // no key
        QVERIFY(!parseHotkey(QStringLiteral("ctrl+a+b")));       // two keys
        QVERIFY(!parseHotkey(QStringLiteral("ctrl+banana")));
        QVERIFY(!parseHotkey(QStringLiteral("ctrl+f25")));
    }
    void describesForKeycaps()
    {
        QCOMPARE(hotkeyText(*parseHotkey(QStringLiteral("shift+ctrl+space"))), QStringLiteral("Ctrl Shift Space"));
        QCOMPARE(hotkeyText(*parseHotkey(QStringLiteral("alt+f1"))), QStringLiteral("Alt F1"));
    }

    // Actions

    void actionDefaultsComeFirst()
    {
        auto first = [](ItemKind k) { Item it; it.kind = k; return actionsFor(it, {}).value(0).id; };
        QCOMPARE(first(ItemKind::App), QStringLiteral("open"));
        QCOMPARE(first(ItemKind::Window), QStringLiteral("switch"));
        QCOMPARE(first(ItemKind::Folder), QStringLiteral("explorer"));
        QCOMPARE(first(ItemKind::File), QStringLiteral("open"));
        QCOMPARE(first(ItemKind::Setting), QStringLiteral("open"));
        QCOMPARE(first(ItemKind::System), QStringLiteral("run"));
        QCOMPARE(first(ItemKind::Calculation), QStringLiteral("copyResult"));
        QCOMPARE(first(ItemKind::Conversion), QStringLiteral("copyResult"));
        QCOMPARE(first(ItemKind::Web), QStringLiteral("search"));
    }
    void actionsFollowContext()
    {
        auto ids = [](ItemKind k, ActionContext c) {
            Item it; it.kind = k;
            QStringList out;
            for (const Action &a : actionsFor(it, c)) out << a.id;
            return out;
        };
        QVERIFY(!ids(ItemKind::Window, {}).contains(QStringLiteral("stashLeft")));
        QVERIFY(ids(ItemKind::Window, { false, true, false }).contains(QStringLiteral("stashRight")));
        QVERIFY(ids(ItemKind::App, {}).contains(QStringLiteral("pin")));
        QVERIFY(ids(ItemKind::App, { true, false, false }).contains(QStringLiteral("unpin")));
        QVERIFY(!ids(ItemKind::App, { true, false, false }).contains(QStringLiteral("moveLeft")));
        QVERIFY(ids(ItemKind::Folder, { true, false, true }).contains(QStringLiteral("moveLeft")));
        // Rename only on a pinned tile; Reset name only once renamed.
        QVERIFY(ids(ItemKind::Url, { true, false, true }).contains(QStringLiteral("rename")));
        QVERIFY(!ids(ItemKind::Url, { true, false, true }).contains(QStringLiteral("resetName")));
        QVERIFY(ids(ItemKind::Url, { true, false, true, true }).contains(QStringLiteral("resetName")));
        QVERIFY(!ids(ItemKind::Url, { true, false, false }).contains(QStringLiteral("rename")));
        QVERIFY(!ids(ItemKind::App, {}).contains(QStringLiteral("rename")));
        QVERIFY(!ids(ItemKind::Calculation, {}).contains(QStringLiteral("pin")));
        QVERIFY(ids(ItemKind::App, {}).contains(QStringLiteral("location")));
        Item packaged;
        packaged.data.insert(QStringLiteral("packaged"), true);
        QVERIFY(!actionsFor(packaged, {}).isEmpty());
        for (const Action &a : actionsFor(packaged, {})) QVERIFY(a.id != QStringLiteral("location"));
    }
    void wallpaperActionsOnPictures()
    {
        auto ids = [](const QString &path) {
            Item it; it.kind = ItemKind::File; it.target = path;
            QStringList out;
            for (const Action &a : actionsFor(it, {})) out << a.id;
            return out;
        };
        for (const QString &p : { QStringLiteral("C:\\Pictures\\beach.JPG"), QStringLiteral("C:\\a\\b.png"),
                                  QStringLiteral("C:\\a\\b.jfif") }) {
            QVERIFY(ids(p).contains(QStringLiteral("wallpaper")));
            QVERIFY(ids(p).contains(QStringLiteral("lockScreen")));
            QCOMPARE(ids(p).first(), QStringLiteral("open"));
        }
        for (const QString &p : { QStringLiteral("C:\\a\\notes.txt"), QStringLiteral("C:\\a\\logo.svg"),
                                  QStringLiteral("C:\\a\\app.ico"), QStringLiteral("C:\\a\\png") }) {
            QVERIFY(!ids(p).contains(QStringLiteral("wallpaper")));
            QVERIFY(!ids(p).contains(QStringLiteral("lockScreen")));
        }
        Item folder; folder.kind = ItemKind::Folder; folder.target = QStringLiteral("C:\\a\\holiday.jpg");
        for (const Action &a : actionsFor(folder, {})) QVERIFY(a.id != QStringLiteral("wallpaper"));
    }

    // Settings

    void settingsDefaultsWhenMissing()
    {
        Settings s(path());
        QCOMPARE(s.hotkey(), QStringLiteral("ctrl+shift+space"));
        QCOMPARE(s.homeCurrency(), QStringLiteral("SEK"));
        QCOMPARE(s.webSearch(), QStringLiteral("https://www.google.com/search?q=%s"));
        QCOMPARE(s.recentCount(), 5);
        QVERIFY(!s.autostart());
    }
    void settingsDefaultsWhenMalformed()
    {
        write("{ not json");
        Settings s(path());
        QCOMPARE(s.hotkey(), QStringLiteral("ctrl+shift+space"));
        QCOMPARE(s.recentCount(), 5);
    }
    void settingsWrongTypesFallBack()
    {
        write(R"({"recentCount":"many","autostart":"yes","hotkey":3,"homeCurrency":"kronor","webSearch":"no placeholder"})");
        Settings s(path());
        QCOMPARE(s.recentCount(), 5);
        QVERIFY(!s.autostart());
        QCOMPARE(s.hotkey(), QStringLiteral("ctrl+shift+space"));
        QCOMPARE(s.homeCurrency(), QStringLiteral("SEK"));
        QCOMPARE(s.webSearch(), QStringLiteral("https://www.google.com/search?q=%s"));
    }
    void settingsReadsValues()
    {
        write(R"({"hotkey":"alt+space","homeCurrency":"eur","recentCount":8,"autostart":true})");
        Settings s(path());
        QCOMPARE(s.hotkey(), QStringLiteral("alt+space"));
        QCOMPARE(s.homeCurrency(), QStringLiteral("EUR"));
        QCOMPARE(s.recentCount(), 8);
        QVERIFY(s.autostart());
    }
    void settingsClampsRecentCount()
    {
        write(R"({"recentCount":500})");
        QCOMPARE(Settings(path()).recentCount(), 20);
        write(R"({"recentCount":-3})");
        QCOMPARE(Settings(path()).recentCount(), 0);
    }
    void setValueKeepsOtherKeys()
    {
        write(R"({"hotkey":"alt+space","custom":1})");
        Settings s(path());
        s.setValue(QStringLiteral("autostart"), true);
        QJsonObject o = reread();
        QCOMPARE(o.value(QStringLiteral("custom")).toInt(), 1);
        QCOMPARE(o.value(QStringLiteral("hotkey")).toString(), QStringLiteral("alt+space"));
        QVERIFY(o.value(QStringLiteral("autostart")).toBool());
        QVERIFY(s.autostart());
    }
    void setValueSaysChangedAtOnce()
    {
        Settings s(m_dir.filePath(QStringLiteral("fresh/settings.json")));
        QSignalSpy spy(&s, &Settings::changed);
        s.setValue(QStringLiteral("autostart"), true);
        QCOMPARE(spy.count(), 1);
        QVERIFY(s.autostart());
    }
    void noticesFileInFolderMadeLater()
    {
        QString dir = m_dir.filePath(QStringLiteral("later/pocket"));
        Settings s(dir + QStringLiteral("/settings.json"));
        QSignalSpy spy(&s, &Settings::changed);
        QVERIFY(QDir().mkpath(dir));
        QTest::qWait(300);
        QFile f(dir + QStringLiteral("/settings.json"));
        QVERIFY(f.open(QIODevice::WriteOnly));
        f.write(R"({"hotkey":"alt+space"})");
        f.close();
        QTRY_COMPARE_WITH_TIMEOUT(s.hotkey(), QStringLiteral("alt+space"), 3000);
        QVERIFY(spy.count() >= 1);
    }
    void setValueCreatesFolderAndFile()
    {
        QString nested = m_dir.filePath(QStringLiteral("sub/dir/settings.json"));
        Settings s(nested);
        s.setValue(QStringLiteral("recentCount"), 3);
        QVERIFY(QFile::exists(nested));
        QCOMPARE(Settings(nested).recentCount(), 3);
    }
    void reloadsWhenFileChanges()
    {
        write(R"({"hotkey":"alt+space"})");
        Settings s(path());
        QSignalSpy spy(&s, &Settings::changed);
        write(R"({"hotkey":"ctrl+alt+k"})");
        QTRY_VERIFY_WITH_TIMEOUT(spy.count() > 0, 3000);
        QCOMPARE(s.hotkey(), QStringLiteral("ctrl+alt+k"));
    }
};

QTEST_GUILESS_MAIN(TestCore)
#include "tst_core.moc"
