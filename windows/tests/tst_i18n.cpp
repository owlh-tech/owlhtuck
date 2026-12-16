#include "../src/Translations.h"

#include <QFile>
#include <QQmlComponent>
#include <QQmlEngine>
#include <QTemporaryDir>
#include <QtTest>

// The language files (i18n/ at the top of the repository) as tuck-win reads
// them: Translations.h.
class I18nTests : public QObject
{
    Q_OBJECT
    QTemporaryDir m_dir;
    QString file(const QString &name, const QByteArray &json)
    {
        QFile f(m_dir.filePath(name));
        if (!f.open(QIODevice::WriteOnly)) return {};
        f.write(json);
        return f.fileName();
    }

private slots:
    void aTextIsLookedUpByItsEnglish()
    {
        JsonTranslator t;
        QVERIFY(t.loadFile(file("a.json", R"({ "Restore all": "Återställ alla", "%1 windows stashed": "%1 fönster undanlagda" })")));
        QCOMPARE(t.translate("AnyContext", "Restore all"), QString::fromUtf8("Återställ alla"));
        QCOMPARE(t.translate(nullptr, "%1 windows stashed"), QString::fromUtf8("%1 fönster undanlagda"));
    }
    // Qt shows the English text when the answer is empty.
    void aMissingOrEmptyTextIsLeftToEnglish()
    {
        JsonTranslator t;
        QVERIFY(t.loadFile(file("b.json", R"({ "Quit": "" })")));
        QVERIFY(t.translate("C", "Quit").isEmpty());
        QVERIFY(t.translate("C", "Settings").isEmpty());
    }
    void aCommentTellsTwoMeaningsApart()
    {
        JsonTranslator t;
        QVERIFY(t.loadFile(file("c.json", R"({ "Left": "Vänster", "Left @key": "Vänsterpil" })")));
        QCOMPARE(t.translate("C", "Left"), QString::fromUtf8("Vänster"));
        QCOMPARE(t.translate("C", "Left", "key"), QString::fromUtf8("Vänsterpil"));
        // No entry of its own: the plain one.
        QCOMPARE(t.translate("C", "Left", "side"), QString::fromUtf8("Vänster"));
    }
    void aBrokenFileIsRefused()
    {
        JsonTranslator t;
        QVERIFY(!t.loadFile(file("d.json", "[1, 2]")));
        QVERIFY(!t.loadFile(file("e.json", "{ not json")));
        QVERIFY(!t.loadFile(m_dir.filePath("none.json")));
        QVERIFY(t.isEmpty());
    }
    void theSystemLanguageIsTheFirstOneTuckHas()
    {
        const QStringList codes{ "en", "sv", "pt-BR" };
        QCOMPARE(Translations::pick({ "sv-SE", "en-US" }, codes), QString("sv"));
        QCOMPARE(Translations::pick({ "pt-BR" }, codes), QString("pt-BR"));
        QCOMPARE(Translations::pick({ "pt_BR" }, codes), QString("pt-BR"));
        // Portugal's Portuguese gets Brazil's rather than English.
        QCOMPARE(Translations::pick({ "pt-PT", "en-GB" }, codes), QString("pt-BR"));
        QCOMPARE(Translations::pick({ "en-GB", "sv-SE" }, codes), QString("en"));
        QCOMPARE(Translations::pick({ "de-DE", "fr-FR" }, codes), QString("en"));
        QCOMPARE(Translations::pick({ "de-DE", "sv" }, codes), QString("sv"));
        QCOMPARE(Translations::pick({}, codes), QString("en"));
    }
    // The settings window stayed in the old language until this held: a
    // text already on screen is written again when the language changes.
    void qmlAlreadyShownFollowsTheLanguage()
    {
        file("sv.json", R"({ "Quit": "Avsluta" })");
        Translations t(m_dir.path());
        QQmlEngine engine;
        t.follow(&engine);
        QQmlComponent c(&engine);
        c.setData("import QtQml\nQtObject { property string s: qsTr(\"Quit\") }", QUrl());
        std::unique_ptr<QObject> o(c.create());
        QVERIFY2(o, qPrintable(c.errorString()));
        QCOMPARE(o->property("s").toString(), QString("Quit"));
        t.use("sv");
        QCOMPARE(t.language(), QString("sv"));
        QCOMPARE(o->property("s").toString(), QString("Avsluta"));
        t.use("en");
        QCOMPARE(o->property("s").toString(), QString("Quit"));
        // A code tuck doesn't have is English.
        t.use("xx");
        QCOMPARE(t.language(), QString("en"));
    }
};

QTEST_GUILESS_MAIN(I18nTests)
#include "tst_i18n.moc"
