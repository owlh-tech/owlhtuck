#include "core/History.h"
#include "core/Matcher.h"
#include "core/Pins.h"
#include "core/Ranker.h"

#include <QElapsedTimer>
#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QTemporaryDir>
#include <QTimeZone>
#include <QtTest>
#include <limits>
#include <memory>

namespace {

using Spans = QList<QPair<int, int>>;

Item make(ItemKind kind, const QString &key, const QString &title, const QStringList &keywords = {})
{
    Item i;
    i.kind = kind;
    i.key = key;
    i.title = title;
    i.keywords = keywords;
    return i;
}

Item app(const QString &title, const QStringList &keywords = {})
{
    return make(ItemKind::App, QStringLiteral("app:") + title, title, keywords);
}

Item file(const QString &title)
{
    return make(ItemKind::File, QStringLiteral("path:C:\\") + title, title);
}

Item folder(const QString &title)
{
    return make(ItemKind::Folder, QStringLiteral("path:C:\\") + title, title);
}

Item web(const QString &query)
{
    return make(ItemKind::Web, QStringLiteral("web:"), QStringLiteral("Search the web for ") + query);
}

Match m(const char *query, const Item &item) { return matchItem(QString::fromUtf8(query), item); }

// A fixed clock, so frecency does not depend on when the tests run.
const QDateTime kNow(QDate(2026, 10, 14), QTime(12, 0), QTimeZone::UTC);

QStringList sectionNames(const Results &r)
{
    QStringList names;
    for (const auto &s : r.sections) names << s.first;
    return names;
}

QList<Ranked> section(const Results &r, const QString &name)
{
    for (const auto &s : r.sections)
        if (s.first == name) return s.second;
    return {};
}

// 2000 candidates of mixed kinds with long keywords, some history and
// pins: about what a full Start menu plus windows and recent files gives.
void bigCandidateSet(History &h, Pins &p, QList<Item> &c)
{
    const QStringList words{QStringLiteral("Visual"), QStringLiteral("Studio"), QStringLiteral("Code"), QStringLiteral("Microsoft"),
                            QStringLiteral("Edge"), QStringLiteral("Terminal"), QStringLiteral("Paint"), QStringLiteral("Office"),
                            QStringLiteral("Photo"), QStringLiteral("Editor"), QStringLiteral("Manager"), QStringLiteral("Café"),
                            QStringLiteral("Settings"), QStringLiteral("OneDrive"), QStringLiteral("Notes"), QStringLiteral("Player")};
    for (int i = 0; i < 2000; ++i) {
        QString title = words[i % 16] + QLatin1Char(' ') + words[(i / 16) % 16] + QLatin1Char(' ') + words[(i * 7) % 16]
                        + QString::number(i);
        Item it = make(ItemKind(i % 6), QStringLiteral("k:%1").arg(i), title,
                       {QStringLiteral("a description of item number %1 with several words").arg(i)});
        c << it;
    }
    h.setCap(History::DefaultCap);
    for (int i = 0; i < 300; ++i) h.record(c[i * 5], QStringLiteral("q%1").arg(i % 7), kNow.addSecs(-i * 3600));
    for (int i = 0; i < 40; ++i) p.pin(c[i * 11]);
}

} // namespace

class TestRanking : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;
    QString historyPath() const { return m_dir.filePath(QStringLiteral("history.json")); }
    QString pinsPath() const { return m_dir.filePath(QStringLiteral("pins.json")); }
    void write(const QString &path, const QByteArray &text)
    {
        QFile f(path);
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write(text);
    }
    // The big candidate set for the speed tests, built once: QBENCHMARK reruns
    // its whole slot, and building means a few hundred file writes.
    std::unique_ptr<History> m_bigHistory;
    std::unique_ptr<Pins> m_bigPins;
    QList<Item> m_big;
    void ensureBig()
    {
        if (m_bigHistory) return;
        m_bigHistory = std::make_unique<History>(m_dir.filePath(QStringLiteral("big-history.json")));
        m_bigPins = std::make_unique<Pins>(m_dir.filePath(QStringLiteral("big-pins.json")));
        bigCandidateSet(*m_bigHistory, *m_bigPins, m_big);
    }
    QJsonDocument reread(const QString &path)
    {
        QFile f(path);
        if (!f.open(QIODevice::ReadOnly)) return {};
        return QJsonDocument::fromJson(f.readAll());
    }

private slots:
    void cleanup()
    {
        for (const QString &name : {QStringLiteral("history.json"), QStringLiteral("pins.json"),
                                    QStringLiteral("history.json.bad"), QStringLiteral("pins.json.bad")})
            QFile::remove(m_dir.filePath(name));
    }

    // Matcher: tiers

    void tierTitleStartsWith()
    {
        Match r = m("vis", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 6);
        QCOMPARE(r.spans, (Spans{{0, 3}}));
        QCOMPARE(m("VIS", app(QStringLiteral("Visual Studio Code"))).tier, 6);
        QCOMPARE(m("visual st", app(QStringLiteral("Visual Studio Code"))).spans, (Spans{{0, 9}}));
    }
    void tierWordStartsWith()
    {
        Match r = m("stu", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 5);
        QCOMPARE(r.spans, (Spans{{7, 3}}));
        // A phrase that starts at a word counts as a word start too.
        QCOMPARE(m("studio code", app(QStringLiteral("Visual Studio Code"))).spans, (Spans{{7, 11}}));
    }
    void wordsSplitOnPunctuationCamelCaseAndDigits()
    {
        QCOMPARE(m("net", app(QStringLiteral("Paint.NET"))).spans, (Spans{{6, 3}}));
        QCOMPARE(m("net", app(QStringLiteral("Paint.NET"))).tier, 5);
        QCOMPARE(m("drive", app(QStringLiteral("OneDrive"))).spans, (Spans{{3, 5}}));
        QCOMPARE(m("drive", app(QStringLiteral("OneDrive"))).tier, 5);
        QCOMPARE(m("2024", app(QStringLiteral("Photoshop2024"))).spans, (Spans{{9, 4}}));
        QCOMPARE(m("2024", app(QStringLiteral("Photoshop2024"))).tier, 5);
        QCOMPARE(m("editor", app(QStringLiteral("HTMLEditor"))).spans, (Spans{{4, 6}}));
        QCOMPARE(m("file", app(QStringLiteral("my_file"))).tier, 5);
    }
    void tierInitials()
    {
        Match r = m("vsc", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 4);
        QCOMPARE(r.spans, (Spans{{0, 1}, {7, 1}, {14, 1}}));
        QCOMPARE(m("VSC", app(QStringLiteral("Visual Studio Code"))).tier, 4);
        Match camel = m("od", app(QStringLiteral("OneDrive")));
        QCOMPARE(camel.tier, 4);
        QCOMPARE(camel.spans, (Spans{{0, 1}, {3, 1}}));
    }
    void tierContains()
    {
        Match r = m("isual", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 3);
        QCOMPARE(r.spans, (Spans{{1, 5}}));
    }
    void tierKeyword()
    {
        Item notepad = app(QStringLiteral("Notepad"), {QStringLiteral("Plain text editor")});
        Match r = m("edit", notepad);
        QCOMPARE(r.tier, 2);
        QVERIFY(r.spans.isEmpty());
        QCOMPARE(m("text ed", notepad).tier, 2);
        QCOMPARE(m("plain", notepad).tier, 2);
    }
    void tierFuzzy()
    {
        Match r = m("vsde", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 1);
        QCOMPARE(r.spans, (Spans{{0, 1}, {2, 1}, {10, 1}, {17, 1}}));
    }
    void noMatch()
    {
        Match r = m("xyz", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 0);
        QCOMPARE(r.score, 0.0);
        QVERIFY(r.spans.isEmpty());
        QCOMPARE(m("", app(QStringLiteral("Visual Studio Code"))).tier, 0);
        QCOMPARE(m("   ", app(QStringLiteral("Visual Studio Code"))).tier, 0);
        QCOMPARE(m("edoc", app(QStringLiteral("Visual Studio Code"))).tier, 0);   // letters out of order
    }
    void scoresStayInsideTheirTier()
    {
        const Item vsc = app(QStringLiteral("Visual Studio Code"));
        for (const char *q : {"vis", "stu", "vsc", "isual", "vsde"}) {
            Match r = m(q, vsc);
            QVERIFY2(r.score >= r.tier && r.score < r.tier + 1, q);
        }
        QVERIFY(m("vis", vsc).score > m("stu", vsc).score);
        QVERIFY(m("stu", vsc).score > m("vsc", vsc).score);
        QVERIFY(m("vsc", vsc).score > m("isual", vsc).score);
        QVERIFY(m("isual", vsc).score > m("vsde", vsc).score);
    }
    void shorterTitleWinsWithinTier()
    {
        QVERIFY(m("note", app(QStringLiteral("Notepad"))).score
                > m("note", app(QStringLiteral("Notepad++ Portable Edition"))).score);
    }
    void earlierWordWinsWithinTier()
    {
        QVERIFY(m("code", app(QStringLiteral("Visual Code Studio"))).score
                > m("code", app(QStringLiteral("Visual Studio Code"))).score);
    }
    void ignoresDiacritics()
    {
        Match r = m("cafe", app(QStringLiteral("Café Menu")));
        QCOMPARE(r.tier, 6);
        QCOMPARE(r.spans, (Spans{{0, 4}}));
        QCOMPARE(m("café", app(QStringLiteral("Cafe Menu"))).tier, 6);
        QCOMPARE(m("ol", app(QStringLiteral("Ölbryggeri"))).tier, 6);
        QCOMPARE(m("rak", app(QStringLiteral("Räknare"))).tier, 6);
        QCOMPARE(foldForMatch(QStringLiteral("Ångström")), QStringLiteral("angstrom"));
    }
    void multiWordQueries()
    {
        Match r = m("vis code", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(r.tier, 5);
        QCOMPARE(r.spans, (Spans{{0, 3}, {14, 4}}));
        Match reversed = m("code vis", app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(reversed.tier, 5);
        QCOMPARE(reversed.spans, (Spans{{0, 3}, {14, 4}}));
        QCOMPARE(m("vis  code ", app(QStringLiteral("Visual Studio Code"))).tier, 5);
        // Every query word must match its own title word.
        QVERIFY(m("vis xyz", app(QStringLiteral("Visual Studio Code"))).tier < 5);
        QVERIFY(m("code code", app(QStringLiteral("Visual Studio Code"))).tier < 5);
    }

    // History

    void historyEmptyWhenMissing()
    {
        History h(historyPath());
        QCOMPARE(h.size(), 0);
        QCOMPARE(h.count(QStringLiteral("app:x")), 0);
        QCOMPARE(h.frecency(QStringLiteral("app:x"), kNow), 0.0);
        QCOMPARE(h.queryBoost(QStringLiteral("x"), QStringLiteral("app:x")), 0.0);
        QVERIFY(!h.last(QStringLiteral("app:x")).isValid());
        QVERIFY(h.recent(5).isEmpty());
    }
    void historyRecordsCountAndLast()
    {
        History h(historyPath());
        QSignalSpy spy(&h, &History::changed);
        Item t = app(QStringLiteral("Terminal"));
        h.record(t, QStringLiteral("te"), kNow.addDays(-2));
        h.record(t, QStringLiteral("te"), kNow.addDays(-1));
        QCOMPARE(spy.count(), 2);
        QCOMPARE(h.count(t.key), 2);
        QCOMPARE(h.last(t.key), kNow.addDays(-1));
        h.record(Item{}, QStringLiteral("x"), kNow);   // no key: nothing to remember
        QCOMPARE(h.size(), 2);
    }
    void historyFrecencyDecays()
    {
        History h(historyPath());
        h.record(app(QStringLiteral("A")), {}, kNow);
        h.record(app(QStringLiteral("B")), {}, kNow.addDays(-7));
        h.record(app(QStringLiteral("C")), {}, kNow.addDays(-14));
        QVERIFY(qAbs(h.frecency(QStringLiteral("app:A"), kNow) - 1.0) < 1e-6);
        QVERIFY(qAbs(h.frecency(QStringLiteral("app:B"), kNow) - 0.5) < 1e-6);
        QVERIFY(qAbs(h.frecency(QStringLiteral("app:C"), kNow) - 0.25) < 1e-6);
        // Counts add up: two launches a week ago weigh as much as one now.
        h.record(app(QStringLiteral("B")), {}, kNow.addDays(-7));
        QVERIFY(qAbs(h.frecency(QStringLiteral("app:B"), kNow) - 1.0) < 1e-6);
    }
    void historyPersists()
    {
        {
            History h(historyPath());
            Item t = app(QStringLiteral("Terminal"));
            t.subtitle = QStringLiteral("App");
            t.icon = QStringLiteral("image://pocket-appicon/wt");
            t.target = QStringLiteral("Microsoft.WindowsTerminal_8wekyb3d8bbwe!App");
            h.record(t, QStringLiteral("te"), kNow.addSecs(-90));
            h.record(file(QStringLiteral("notes.txt")), QStringLiteral("no"), kNow);
        }
        History h(historyPath());
        QCOMPARE(h.size(), 2);
        QCOMPARE(h.count(QStringLiteral("app:Terminal")), 1);
        QCOMPARE(h.last(QStringLiteral("app:Terminal")), kNow.addSecs(-90));
        QVERIFY(h.queryBoost(QStringLiteral("te"), QStringLiteral("app:Terminal")) > 0);
        auto recent = h.recent(5);
        QCOMPARE(recent.size(), 2);
        QCOMPARE(recent[1].first.title, QStringLiteral("Terminal"));
        QCOMPARE(recent[1].first.kind, ItemKind::App);
        QCOMPARE(recent[1].first.subtitle, QStringLiteral("App"));
        QCOMPARE(recent[1].first.icon, QStringLiteral("image://pocket-appicon/wt"));
        QCOMPARE(recent[1].first.target, QStringLiteral("Microsoft.WindowsTerminal_8wekyb3d8bbwe!App"));
        QCOMPARE(recent[0].first.kind, ItemKind::File);
    }
    void historyRecentNewestFirstOnePerKey()
    {
        History h(historyPath());
        h.record(app(QStringLiteral("A")), {}, kNow.addSecs(-30));
        h.record(file(QStringLiteral("b.txt")), {}, kNow.addSecs(-20));
        h.record(app(QStringLiteral("A")), {}, kNow.addSecs(-10));
        auto r = h.recent(5);
        QCOMPARE(r.size(), 2);
        QCOMPARE(r[0].first.key, QStringLiteral("app:A"));
        QCOMPARE(r[0].second, kNow.addSecs(-10));
        QCOMPARE(r[1].first.key, QStringLiteral("path:C:\\b.txt"));
        QCOMPARE(h.recent(1).size(), 1);
        auto files = h.recent(5, [](const Item &i) { return i.kind == ItemKind::File; });
        QCOMPARE(files.size(), 1);
        QCOMPARE(files[0].first.key, QStringLiteral("path:C:\\b.txt"));
    }
    void historyRecentUsesLatestSnapshot()
    {
        History h(historyPath());
        Item a = app(QStringLiteral("A"));
        h.record(a, {}, kNow.addSecs(-20));
        a.title = QStringLiteral("A renamed");
        h.record(a, {}, kNow.addSecs(-10));
        QCOMPARE(h.recent(5)[0].first.title, QStringLiteral("A renamed"));
    }
    void historyOutOfOrderRecordsStaySorted()
    {
        History h(historyPath());
        h.record(app(QStringLiteral("New")), {}, kNow);
        h.record(app(QStringLiteral("Old")), {}, kNow.addDays(-3));
        QCOMPARE(h.recent(5)[0].first.key, QStringLiteral("app:New"));
        QCOMPARE(h.last(QStringLiteral("app:Old")), kNow.addDays(-3));
    }
    void historyIsCappedOldestTrimmed()
    {
        QCOMPARE(History::DefaultCap, 2000);
        History h(historyPath());
        h.setCap(50);
        for (int i = 0; i < 60; ++i) h.record(app(QStringLiteral("k%1").arg(i)), {}, kNow.addSecs(i));
        QCOMPARE(h.size(), 50);
        QCOMPARE(h.count(QStringLiteral("app:k0")), 0);
        QCOMPARE(h.count(QStringLiteral("app:k9")), 0);
        QCOMPARE(h.count(QStringLiteral("app:k10")), 1);
        QCOMPARE(h.count(QStringLiteral("app:k59")), 1);
        // Trimmed keys lose their snapshot too.
        for (const auto &r : h.recent(100)) QVERIFY(r.first.key != QStringLiteral("app:k0"));
        // And the file holds the trimmed list.
        QCOMPARE(reread(historyPath()).object().value(QStringLiteral("launches")).toArray().size(), 50);
        // Lowering the cap trims at once.
        h.setCap(10);
        QCOMPARE(h.size(), 10);
        QCOMPARE(h.count(QStringLiteral("app:k49")), 0);
        QCOMPARE(h.count(QStringLiteral("app:k50")), 1);
    }
    void historyToleratesCorruptFile()
    {
        write(historyPath(), "{ this is not json");
        History h(historyPath());
        QCOMPARE(h.size(), 0);
        QVERIFY(QFile::exists(historyPath() + QStringLiteral(".bad")));
        h.record(app(QStringLiteral("A")), QStringLiteral("a"), kNow);
        QCOMPARE(History(historyPath()).count(QStringLiteral("app:A")), 1);
    }
    void historyToleratesWrongShapes()
    {
        write(historyPath(), R"({"launches": 5, "items": []})");
        QCOMPARE(History(historyPath()).size(), 0);
        write(historyPath(), R"({"items": {"app:A": {"key": "app:A", "kind": "app", "title": "A"}},
                                 "launches": [{"key": "app:A", "when": "2026-10-14T11:00:00Z", "query": "a"},
                                              {"when": "2026-10-14T11:00:00Z"},
                                              {"key": "app:B", "when": "not a date"},
                                              7]})");
        History h(historyPath());
        QCOMPARE(h.size(), 1);
        QCOMPARE(h.count(QStringLiteral("app:A")), 1);
        QCOMPARE(h.recent(5)[0].first.title, QStringLiteral("A"));
    }
    void historyWritesAtomicallyValidJson()
    {
        History h(historyPath());
        h.record(app(QStringLiteral("A")), QStringLiteral("a"), kNow);
        QJsonDocument doc = reread(historyPath());
        QVERIFY(doc.isObject());
        QCOMPARE(doc.object().value(QStringLiteral("launches")).toArray().size(), 1);
    }
    void historyQueryBoost()
    {
        History h(historyPath());
        const QString key = QStringLiteral("app:Terminal");
        h.record(app(QStringLiteral("Terminal")), QStringLiteral("te"), kNow);
        double exact = h.queryBoost(QStringLiteral("te"), key);
        QCOMPARE(exact, 1.0);
        QCOMPARE(h.queryBoost(QStringLiteral(" TE "), key), 1.0);           // case and spaces ignored
        QCOMPARE(h.queryBoost(QStringLiteral("t"), key), 0.5);              // a prefix of the old query
        QCOMPARE(h.queryBoost(QStringLiteral("ter"), key), 0.5);            // the old query is a prefix
        QCOMPARE(h.queryBoost(QStringLiteral("xy"), key), 0.0);
        QCOMPARE(h.queryBoost(QStringLiteral("te"), QStringLiteral("app:Teams")), 0.0);
        QCOMPARE(h.queryBoost(QString(), key), 0.0);
        h.record(app(QStringLiteral("Terminal")), QStringLiteral("te"), kNow);
        h.record(app(QStringLiteral("Terminal")), QStringLiteral("te"), kNow);
        QCOMPARE(h.queryBoost(QStringLiteral("te"), key), 3.0);
        // Launches from the start page (no query) never boost a query.
        h.record(app(QStringLiteral("Teams")), QString(), kNow);
        QCOMPARE(h.queryBoost(QStringLiteral("te"), QStringLiteral("app:Teams")), 0.0);
    }

    // Pins

    void pinsEmptyWhenMissing()
    {
        Pins p(pinsPath());
        QVERIFY(p.items().isEmpty());
        QVERIFY(!p.contains(QStringLiteral("app:A")));
    }
    void pinsAppendAndPersistInOrder()
    {
        {
            Pins p(pinsPath());
            QSignalSpy spy(&p, &Pins::changed);
            Item a = app(QStringLiteral("A"), {QStringLiteral("alpha")});
            a.icon = QStringLiteral("glyph:e700");
            a.target = QStringLiteral("a.exe");
            a.subtitle = QStringLiteral("App");
            a.data.insert(QStringLiteral("packaged"), true);
            p.pin(a);
            p.pin(folder(QStringLiteral("Projects")));
            p.pin(app(QStringLiteral("C")));
            QCOMPARE(spy.count(), 3);
        }
        Pins p(pinsPath());
        auto items = p.items();
        QCOMPARE(items.size(), 3);
        QCOMPARE(items[0].key, QStringLiteral("app:A"));
        QCOMPARE(items[1].key, QStringLiteral("path:C:\\Projects"));
        QCOMPARE(items[1].kind, ItemKind::Folder);
        QCOMPARE(items[2].key, QStringLiteral("app:C"));
        QCOMPARE(items[0].icon, QStringLiteral("glyph:e700"));
        QCOMPARE(items[0].target, QStringLiteral("a.exe"));
        QCOMPARE(items[0].subtitle, QStringLiteral("App"));
        QCOMPARE(items[0].keywords, QStringList{QStringLiteral("alpha")});
        QVERIFY(items[0].data.value(QStringLiteral("packaged")).toBool());
        QVERIFY(p.contains(QStringLiteral("app:C")));
    }
    void pinsRenameKeepsOwnTitleAndPersists()
    {
        {
            Pins p(pinsPath());
            p.pin(app(QStringLiteral("Visual Studio Code")));
            QSignalSpy spy(&p, &Pins::changed);
            p.rename(QStringLiteral("app:Visual Studio Code"), QStringLiteral("  Code  "));
            QCOMPARE(spy.count(), 1);
            p.rename(QStringLiteral("app:Visual Studio Code"), QStringLiteral("Code"));   // the same: nothing
            QCOMPARE(spy.count(), 1);
            QCOMPARE(p.name(QStringLiteral("app:Visual Studio Code")), QStringLiteral("Code"));
            QCOMPARE(p.items()[0].title, QStringLiteral("Visual Studio Code"));
        }
        Pins p(pinsPath());
        QCOMPARE(p.name(QStringLiteral("app:Visual Studio Code")), QStringLiteral("Code"));
        const Item shown = p.shown(app(QStringLiteral("Visual Studio Code")));
        QCOMPARE(shown.title, QStringLiteral("Code"));
        QVERIFY(shown.keywords.contains(QStringLiteral("Visual Studio Code")));
        QCOMPARE(p.plain(shown).title, QStringLiteral("Visual Studio Code"));
        // Not pinned: as it came.
        QCOMPARE(p.shown(app(QStringLiteral("B"))).title, QStringLiteral("B"));
    }
    void pinsRenameBackToOwnName()
    {
        Pins p(pinsPath());
        p.pin(app(QStringLiteral("A")));
        p.rename(QStringLiteral("app:A"), QStringLiteral("Mine"));
        p.rename(QStringLiteral("app:A"), QString());
        QVERIFY(p.name(QStringLiteral("app:A")).isEmpty());
        p.rename(QStringLiteral("app:A"), QStringLiteral("Mine"));
        p.rename(QStringLiteral("app:A"), QStringLiteral("A"));   // its own title: no name
        QVERIFY(p.name(QStringLiteral("app:A")).isEmpty());
        p.rename(QStringLiteral("app:Nope"), QStringLiteral("x"));   // not pinned: nothing
        QVERIFY(p.name(QStringLiteral("app:Nope")).isEmpty());
    }
    void pinsNameSurvivesRepinButNotUnpin()
    {
        Pins p(pinsPath());
        p.pin(app(QStringLiteral("A")));
        p.rename(QStringLiteral("app:A"), QStringLiteral("Mine"));
        // Pinning again (from a row that shows the name) refreshes the item
        // but keeps both the name and the item's own title.
        Item again = p.shown(app(QStringLiteral("A")));
        again.subtitle = QStringLiteral("updated");
        p.pin(again);
        QCOMPARE(p.name(QStringLiteral("app:A")), QStringLiteral("Mine"));
        QCOMPARE(p.items()[0].title, QStringLiteral("A"));
        QCOMPARE(p.items()[0].subtitle, QStringLiteral("updated"));
        p.unpin(QStringLiteral("app:A"));
        p.pin(app(QStringLiteral("A")));
        QVERIFY(p.name(QStringLiteral("app:A")).isEmpty());
    }
    void pinsNoDuplicates()
    {
        Pins p(pinsPath());
        p.pin(app(QStringLiteral("A")));
        Item again = app(QStringLiteral("A"));
        again.subtitle = QStringLiteral("updated");
        p.pin(again);
        QCOMPARE(p.items().size(), 1);
        QCOMPARE(p.items()[0].subtitle, QStringLiteral("updated"));
    }
    void pinsUnpin()
    {
        Pins p(pinsPath());
        p.pin(app(QStringLiteral("A")));
        p.pin(app(QStringLiteral("B")));
        QSignalSpy spy(&p, &Pins::changed);
        p.unpin(QStringLiteral("app:A"));
        QCOMPARE(spy.count(), 1);
        QVERIFY(!p.contains(QStringLiteral("app:A")));
        p.unpin(QStringLiteral("app:nothing"));   // not pinned: no change, no signal
        QCOMPARE(spy.count(), 1);
        QCOMPARE(Pins(pinsPath()).items().size(), 1);
    }
    void pinsMove()
    {
        Pins p(pinsPath());
        p.pin(app(QStringLiteral("A")));
        p.pin(app(QStringLiteral("B")));
        p.pin(app(QStringLiteral("C")));
        auto keys = [](const Pins &pins) {
            QStringList k;
            for (const Item &i : pins.items()) k << i.key;
            return k;
        };
        p.move(QStringLiteral("app:C"), 0);
        QCOMPARE(keys(p), (QStringList{QStringLiteral("app:C"), QStringLiteral("app:A"), QStringLiteral("app:B")}));
        p.move(QStringLiteral("app:C"), 99);
        QCOMPARE(keys(p), (QStringList{QStringLiteral("app:A"), QStringLiteral("app:B"), QStringLiteral("app:C")}));
        p.move(QStringLiteral("app:A"), 1);
        QCOMPARE(keys(p), (QStringList{QStringLiteral("app:B"), QStringLiteral("app:A"), QStringLiteral("app:C")}));
        p.move(QStringLiteral("app:B"), -5);
        QCOMPARE(keys(p), (QStringList{QStringLiteral("app:B"), QStringLiteral("app:A"), QStringLiteral("app:C")}));
        QCOMPARE(keys(Pins(pinsPath())), keys(p));
    }
    void pinsSurviveCorruptFile()
    {
        write(pinsPath(), "[[[ broken");
        Pins p(pinsPath());
        QVERIFY(p.items().isEmpty());
        QVERIFY(QFile::exists(pinsPath() + QStringLiteral(".bad")));
        p.pin(app(QStringLiteral("A")));
        QCOMPARE(Pins(pinsPath()).items().size(), 1);
    }
    void pinsSkipBadEntries()
    {
        write(pinsPath(), R"({"pins": [{"key": "app:A", "kind": "app", "title": "A"},
                                       {"title": "no key"},
                                       {"key": "x:y", "kind": "spaceship", "title": "unknown kind"},
                                       "not an object"]})");
        Pins p(pinsPath());
        QCOMPARE(p.items().size(), 1);
        QCOMPARE(p.items()[0].title, QStringLiteral("A"));
    }

    // Ranker

    void rankNothingForNoMatch()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Results r = rank(QStringLiteral("zzz"), {app(QStringLiteral("Notepad"))}, {}, h, p, kNow);
        QVERIFY(!r.top);
        QVERIFY(r.sections.isEmpty());
        QVERIFY(!rank(QString(), {app(QStringLiteral("Notepad"))}, {}, h, p, kNow).top);
    }
    void rankCalculationAlwaysTop()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item calc = make(ItemKind::Calculation, QStringLiteral("calc:2+2"), QStringLiteral("4"));
        Item app2 = app(QStringLiteral("2+2 Trainer"));
        for (int i = 0; i < 5; ++i) h.record(app2, QStringLiteral("2+2"), kNow);
        Results r = rank(QStringLiteral("2+2"), {app2}, {calc, web(QStringLiteral("2+2"))}, h, p, kNow);
        QVERIFY(r.top);
        QCOMPARE(r.top->item.kind, ItemKind::Calculation);
        QCOMPARE(section(r, QStringLiteral("Apps")).size(), 1);
        for (const auto &s : r.sections)
            for (const Ranked &x : s.second) QVERIFY(x.item.kind != ItemKind::Calculation);
    }
    void rankConversionAlwaysTop()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item conv = make(ItemKind::Conversion, QStringLiteral("convert:5 km"), QStringLiteral("3.11 mi"));
        Results r = rank(QStringLiteral("5 km"), {app(QStringLiteral("5 km Run"))}, {conv}, h, p, kNow);
        QCOMPARE(r.top->item.kind, ItemKind::Conversion);
        QCOMPARE(sectionNames(r), QStringList{QStringLiteral("Apps")});
    }
    void rankClearlyAheadWins()
    {
        History h(historyPath());
        Pins p(pinsPath());
        // The folder matches at the start of its title, the app only by its initials.
        Results r = rank(QStringLiteral("proj"), {app(QStringLiteral("Paint Roller Object Jam")), folder(QStringLiteral("Projects"))},
                         {}, h, p, kNow);
        QCOMPARE(r.top->item.key, QStringLiteral("path:C:\\Projects"));
    }
    void rankNearTieGoesToApp()
    {
        History h(historyPath());
        Pins p(pinsPath());
        // "Notes" scores a hair above "Notepad" (shorter title), but not clearly.
        Item notes = file(QStringLiteral("Notes"));
        Item notepad = app(QStringLiteral("Notepad"));
        QVERIFY(matchItem(QStringLiteral("note"), notes).score > matchItem(QStringLiteral("note"), notepad).score);
        Results r = rank(QStringLiteral("note"), {notes, notepad}, {}, h, p, kNow);
        QCOMPARE(r.top->item.key, notepad.key);
        QCOMPARE(section(r, QStringLiteral("Folders and files")).size(), 1);
        QVERIFY(section(r, QStringLiteral("Apps")).isEmpty());
    }
    void rankNearTieWithoutAppGoesToBest()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Results r = rank(QStringLiteral("note"), {folder(QStringLiteral("Notes archive")), file(QStringLiteral("Notes"))},
                         {}, h, p, kNow);
        QCOMPARE(r.top->item.key, QStringLiteral("path:C:\\Notes"));
    }
    void rankAppFarBehindDoesNotWin()
    {
        History h(historyPath());
        Pins p(pinsPath());
        // Two near-tied files and an app that only matches by its initials.
        Results r = rank(QStringLiteral("notes"),
                         {app(QStringLiteral("Night Owl Text Editor Suite")), file(QStringLiteral("Notes")),
                          file(QStringLiteral("Notes 2"))},
                         {}, h, p, kNow);
        QCOMPARE(r.top->item.key, QStringLiteral("path:C:\\Notes"));
    }
    void rankTeMeansTerminal()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item teams = app(QStringLiteral("Teams"));
        Item terminal = app(QStringLiteral("Windows Terminal"));
        QList<Item> apps{teams, terminal, app(QStringLiteral("Text Editor"))};
        QCOMPARE(rank(QStringLiteral("te"), apps, {}, h, p, kNow).top->item.key, teams.key);
        // Teams is a better pure match and is opened a lot from the start page...
        for (int i = 0; i < 5; ++i) h.record(teams, QString(), kNow.addSecs(-i * 60));
        // ...but Terminal was picked for "te" three times.
        for (int i = 0; i < 3; ++i) h.record(terminal, QStringLiteral("te"), kNow.addDays(-i));
        Results r = rank(QStringLiteral("te"), apps, {}, h, p, kNow);
        QCOMPARE(r.top->item.key, terminal.key);
        // Typing on ("ter") still favours it; it is the only match there anyway,
        // and "t" (a prefix of "te") leans towards it as well.
        QCOMPARE(rank(QStringLiteral("t"), apps, {}, h, p, kNow).top->item.key, terminal.key);
    }
    void rankFrecencyReordersEqualMatches()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item a = app(QStringLiteral("Mail"));
        Item b = app(QStringLiteral("Maps"));
        QCOMPARE(rank(QStringLiteral("ma"), {a, b}, {}, h, p, kNow).top->item.key, a.key);
        h.record(b, QString(), kNow.addDays(-1));
        Results r = rank(QStringLiteral("ma"), {a, b}, {}, h, p, kNow);
        QCOMPARE(r.top->item.key, b.key);
        // An old launch counts for less than a recent one.
        QVERIFY(usageBoost(h, QStringLiteral("ma"), b.key, kNow) > usageBoost(h, QStringLiteral("ma"), b.key, kNow.addDays(30)));
        QCOMPARE(usageBoost(h, QStringLiteral("ma"), a.key, kNow), 0.0);
    }
    void rankFrecencyDoesNotLiftFuzzyOverTitle()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item fuzzy = app(QStringLiteral("Microsoft Teams Admin"));     // "msta" only in order
        Item title = app(QStringLiteral("MSTA Viewer"));
        for (int i = 0; i < 30; ++i) h.record(fuzzy, QString(), kNow);
        QCOMPARE(matchItem(QStringLiteral("msta"), fuzzy).tier, 1);
        Results r = rank(QStringLiteral("msta"), {fuzzy, title}, {}, h, p, kNow);
        QCOMPARE(r.top->item.key, title.key);
    }
    void rankPinBoostIsSmall()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item a = app(QStringLiteral("Mail"));
        Item b = app(QStringLiteral("Maps"));
        p.pin(b);
        Results r = rank(QStringLiteral("ma"), {a, b}, {}, h, p, kNow);
        QCOMPARE(r.top->item.key, b.key);
        // A pin never jumps a tier: a title start beats a pinned word start.
        Pins p2(m_dir.filePath(QStringLiteral("pins2.json")));
        Item word = app(QStringLiteral("Big Map"));
        p2.pin(word);
        QList<Ranked> apps = section(rank(QStringLiteral("map"), {word, b, app(QStringLiteral("Zebra"))}, {}, h, p2, kNow),
                                     QStringLiteral("Apps"));
        QCOMPARE(apps.size(), 1);   // the other was the top hit
        QCOMPARE(apps[0].item.key, word.key);
        QFile::remove(m_dir.filePath(QStringLiteral("pins2.json")));
    }
    void rankSectionsInFixedOrder()
    {
        History h(historyPath());
        Pins p(pinsPath());
        QList<Item> c{
            make(ItemKind::System, QStringLiteral("system:mute"), QStringLiteral("Mute")),
            make(ItemKind::Setting, QStringLiteral("setting:ms-settings:mouse"), QStringLiteral("Mouse settings")),
            file(QStringLiteral("Mum.txt")),
            folder(QStringLiteral("Music")),
            make(ItemKind::Window, QStringLiteral("window:1a2b"), QStringLiteral("Music player")),
            app(QStringLiteral("Mu Editor")),
            app(QStringLiteral("Mumble")),
        };
        Results r = rank(QStringLiteral("mu"), c, {web(QStringLiteral("mu"))}, h, p, kNow);
        QVERIFY(r.top);
        QCOMPARE(sectionNames(r), (QStringList{QStringLiteral("Apps"), QStringLiteral("Windows"), QStringLiteral("Folders and files"),
                                               QStringLiteral("Settings and system"), QStringLiteral("Web")}));
        QCOMPARE(section(r, QStringLiteral("Folders and files")).size(), 2);
        QCOMPARE(section(r, QStringLiteral("Settings and system")).size(), 2);
        QCOMPARE(section(r, QStringLiteral("Web")).size(), 1);
    }
    void rankEmptySectionsOmitted()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Results r = rank(QStringLiteral("mu"), {app(QStringLiteral("Mumble")), app(QStringLiteral("Mu")), folder(QStringLiteral("Music"))},
                         {}, h, p, kNow);
        QCOMPARE(sectionNames(r), (QStringList{QStringLiteral("Apps"), QStringLiteral("Folders and files")}));
        // When the top hit was the only item in its section, the section goes.
        Results one = rank(QStringLiteral("mu"), {app(QStringLiteral("Mumble")), folder(QStringLiteral("Some Music"))}, {}, h, p, kNow);
        QCOMPARE(one.top->item.key, QStringLiteral("app:Mumble"));
        QCOMPARE(sectionNames(one), QStringList{QStringLiteral("Folders and files")});
    }
    void rankSectionsCappedAndSorted()
    {
        History h(historyPath());
        Pins p(pinsPath());
        QList<Item> c;
        for (int i = 0; i < 10; ++i) c << app(QStringLiteral("Tool %1").arg(i));
        c << app(QStringLiteral("Tool"));        // the best: exact title
        c << app(QStringLiteral("My Tool"));     // word start: after all "Tool n"
        Results r = rank(QStringLiteral("tool"), c, {}, h, p, kNow);
        QCOMPARE(r.top->item.key, QStringLiteral("app:Tool"));
        QList<Ranked> apps = section(r, QStringLiteral("Apps"));
        QCOMPARE(apps.size(), Ranking::SectionRows);
        for (int i = 1; i < apps.size(); ++i) QVERIFY(apps[i - 1].score >= apps[i].score);
        for (const Ranked &x : apps) {
            QVERIFY(x.item.key != r.top->item.key);
            QVERIFY(x.item.key != QStringLiteral("app:My Tool"));
            QCOMPARE(x.match.tier, 6);
        }
    }
    void rankTopNotDuplicated()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Results r = rank(QStringLiteral("mu"), {app(QStringLiteral("Mumble")), app(QStringLiteral("Musescore"))}, {}, h, p, kNow);
        for (const auto &s : r.sections)
            for (const Ranked &x : s.second) QVERIFY(x.item.key != r.top->item.key);
        QCOMPARE(section(r, QStringLiteral("Apps")).size(), 1);
    }
    void rankDuplicateKeysCountOnce()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item a = app(QStringLiteral("Mumble"));
        Results r = rank(QStringLiteral("mu"), {a, a, app(QStringLiteral("Musescore")), a}, {}, h, p, kNow);
        int seen = r.top->item.key == a.key ? 1 : 0;
        for (const auto &s : r.sections)
            for (const Ranked &x : s.second) seen += x.item.key == a.key ? 1 : 0;
        QCOMPARE(seen, 1);
    }
    void rankWebIsLast()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item w = web(QStringLiteral("mu"));
        for (int i = 0; i < 10; ++i) h.record(w, QStringLiteral("mu"), kNow);
        Results r = rank(QStringLiteral("mu"), {app(QStringLiteral("Mumble"))}, {w}, h, p, kNow);
        QCOMPARE(r.top->item.key, QStringLiteral("app:Mumble"));
        QCOMPARE(sectionNames(r).constLast(), QStringLiteral("Web"));
        // With nothing else, the web search is the top hit.
        Results alone = rank(QStringLiteral("zzz"), {app(QStringLiteral("Mumble"))}, {web(QStringLiteral("zzz"))}, h, p, kNow);
        QCOMPARE(alone.top->item.kind, ItemKind::Web);
        QVERIFY(alone.sections.isEmpty());
    }
    void rankParsedPathItemsKeepOrder()
    {
        History h(historyPath());
        Pins p(pinsPath());
        QList<Item> listing{folder(QStringLiteral("b")), folder(QStringLiteral("a")), file(QStringLiteral("c.txt"))};
        Results r = rank(QStringLiteral("C:\\"), {}, listing, h, p, kNow);
        QCOMPARE(r.top->item.key, QStringLiteral("path:C:\\b"));
        QList<Ranked> files = section(r, QStringLiteral("Folders and files"));
        QCOMPARE(files.size(), 2);
        QCOMPARE(files[0].item.key, QStringLiteral("path:C:\\a"));
        QCOMPARE(files[1].item.key, QStringLiteral("path:C:\\c.txt"));
    }

    // Speed: ranking runs on every keystroke on the UI thread.

    void rankIsFast()
    {
        ensureBig();
        const History &h = *m_bigHistory;
        const Pins &p = *m_bigPins;
        const QList<Item> &c = m_big;
        const QStringList queries{QStringLiteral("e"), QStringLiteral("vis"), QStringLiteral("vsc"), QStringLiteral("ter edi"),
                                  QStringLiteral("zzqx"), QStringLiteral("notes plr")};
        for (const QString &q : queries) {
            qint64 best = std::numeric_limits<qint64>::max();
            for (int run = 0; run < 7; ++run) {
                QElapsedTimer t;
                t.start();
                Results r = rank(q, c, {}, h, p, kNow);
                best = qMin(best, t.nsecsElapsed());
                Q_UNUSED(r);
            }
#ifdef QT_DEBUG
            const qint64 bound = 50'000'000;   // Debug builds are many times slower; only catch the absurd
#else
            const qint64 bound = 5'000'000;
#endif
            qInfo("rank(\"%s\") over 2000: %.3f ms", qPrintable(q), best / 1e6);
            QVERIFY2(best < bound, qPrintable(q));
        }
    }
    void rankBenchmark()
    {
        ensureBig();
        const History &h = *m_bigHistory;
        const Pins &p = *m_bigPins;
        const QList<Item> &c = m_big;
        QBENCHMARK {
            rank(QStringLiteral("vis"), c, {}, h, p, kNow);
        }
    }
};

QTEST_GUILESS_MAIN(TestRanking)
#include "tst_ranking.moc"
