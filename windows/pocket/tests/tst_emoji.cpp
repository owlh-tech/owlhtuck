#include "core/Emoji.h"

#include <QElapsedTimer>
#include <QtTest>

namespace {

// The emoji are written as escapes so no source file carries an emoji.
const QString kSmile = QString::fromUtf8("\xF0\x9F\x98\x84");           // grinning face with smiling eyes
const QString kRedHeart = QString::fromUtf8("\xE2\x9D\xA4\xEF\xB8\x8F"); // red heart, with its selector
const QString kThumbsUp = QString::fromUtf8("\xF0\x9F\x91\x8D");
const QString kParty = QString::fromUtf8("\xF0\x9F\x8E\x89");            // party popper
const QString kSweden = QString::fromUtf8("\xF0\x9F\x87\xB8\xF0\x9F\x87\xAA");

int indexOf(const QString &text)
{
    const QList<Emoji> &list = emojiList();
    for (int i = 0; i < list.size(); ++i)
        if (list.at(i).text == text) return i;
    return -1;
}

// Where `text` lands in the results for `query`, or -1.
int rankOf(const QString &query, const QString &text)
{
    return int(searchEmoji(query).indexOf(indexOf(text)));
}

} // namespace

class TestEmoji : public QObject
{
    Q_OBJECT

private slots:
    void loads()
    {
        const QList<Emoji> &list = emojiList();
        QVERIFY2(list.size() > 1500, qPrintable(QString::number(list.size())));
        QVERIFY(&emojiList() == &list);
        for (const Emoji &e : list) {
            QVERIFY(!e.text.isEmpty());
            QVERIFY(!e.name.isEmpty());
            QVERIFY(!e.group.isEmpty());
        }
        QVERIFY(indexOf(kSmile) >= 0);
        QVERIFY(indexOf(kRedHeart) >= 0);
        QVERIFY(indexOf(kSweden) >= 0);
    }

    void noSkinTones()
    {
        for (const Emoji &e : emojiList()) {
            for (const char32_t c : e.text.toUcs4())
                QVERIFY2(c < 0x1F3FB || c > 0x1F3FF, qPrintable(e.name));
        }
    }

    void groups()
    {
        const QStringList groups = emojiGroups();
        QVERIFY(!groups.isEmpty());
        QCOMPARE(groups.first(), QStringLiteral("Smileys & Emotion"));
        QCOMPARE(groups.last(), QStringLiteral("Flags"));
        QVERIFY(!groups.contains(QStringLiteral("Component")));
        // The list runs through the groups in order, each in one stretch.
        int at = 0;
        for (const Emoji &e : emojiList()) {
            const int g = int(groups.indexOf(e.group));
            QVERIFY2(g >= 0, qPrintable(e.group));
            QVERIFY2(g >= at, qPrintable(e.name));
            at = g;
        }
        QCOMPARE(at, groups.size() - 1);
    }

    void names()
    {
        const Emoji &party = emojiList().at(indexOf(kParty));
        QCOMPARE(party.name, QStringLiteral("party popper"));
        QCOMPARE(party.group, QStringLiteral("Activities"));
        QVERIFY(party.keywords.contains(QStringLiteral("tada")));
        // Keywords that only repeat the name are left out.
        QVERIFY(!party.keywords.contains(QStringLiteral("party")));
        QCOMPARE(emojiList().at(indexOf(kSweden)).name, QStringLiteral("flag: Sweden"));
    }

    void search()
    {
        const int smile = rankOf(QStringLiteral("smile"), kSmile);
        QVERIFY2(smile >= 0 && smile < 5, qPrintable(QString::number(smile)));

        // Names that start with "heart" come first (heart with arrow, ...),
        // then names with the word, red heart among them.
        const QList<int> heart = searchEmoji(QStringLiteral("heart"));
        QVERIFY(!heart.isEmpty());
        QVERIFY(emojiList().at(heart.first()).name.startsWith(QStringLiteral("heart")));
        const int red = rankOf(QStringLiteral("heart"), kRedHeart);
        QVERIFY2(red >= 0 && red < 20, qPrintable(QString::number(red)));
        qInfo("red heart is result %d for \"heart\", grinning face with smiling eyes %d for \"smile\"", red, smile);

        QCOMPARE(rankOf(QStringLiteral("thumbs"), kThumbsUp), 0);
        QCOMPARE(rankOf(QStringLiteral("Thumbs UP"), kThumbsUp), 0);
        // "partying face" also starts with "party" and comes first in Unicode.
        const int party = rankOf(QStringLiteral("party"), kParty);
        QVERIFY2(party >= 0 && party < 3, qPrintable(QString::number(party)));
        const int tada = rankOf(QStringLiteral("tada"), kParty);
        QVERIFY2(tada >= 0 && tada < 3, qPrintable(QString::number(tada)));

        QCOMPARE(rankOf(QStringLiteral("red heart"), kRedHeart), 0);
        QCOMPARE(rankOf(QStringLiteral("  red   he "), kRedHeart), 0);
        QCOMPARE(rankOf(QStringLiteral("heart red"), kRedHeart), 0);
        QCOMPARE(rankOf(QStringLiteral("sweden"), kSweden), 0);
        QCOMPARE(rankOf(QStringLiteral("flag: swe"), kSweden), 0);
    }

    void everyWordMustMatch()
    {
        for (const int i : searchEmoji(QStringLiteral("red heart"))) {
            const Emoji &e = emojiList().at(i);
            const QString all = (e.name + u' ' + e.keywords.join(u' ')).toLower();
            QVERIFY2(all.contains(QStringLiteral("red")) && all.contains(QStringLiteral("heart")),
                     qPrintable(e.name));
        }
    }

    void tiers()
    {
        // "grinning face": the names that start with it come first, in
        // Unicode order, then the ones that only hold both words.
        const QList<int> r = searchEmoji(QStringLiteral("grinning face"));
        QVERIFY(r.size() > 2);
        QCOMPARE(emojiList().at(r.at(0)).name, QStringLiteral("grinning face"));
        bool inFirst = true;
        int last = -1;
        for (const int i : r) {
            const bool first = emojiList().at(i).name.startsWith(QStringLiteral("grinning face"));
            QVERIFY(!first || inFirst);
            if (first) QVERIFY(i > last);
            inFirst = first;
            last = i;
        }
        QVERIFY(!inFirst);
    }

    void emptyAndNonsense()
    {
        const QList<int> all = searchEmoji(QString());
        QCOMPARE(all.size(), emojiList().size());
        for (int i = 0; i < all.size(); ++i) QCOMPARE(all.at(i), i);
        QCOMPARE(searchEmoji(QStringLiteral("   ")).size(), emojiList().size());
        QVERIFY(searchEmoji(QStringLiteral("qzxqzx")).isEmpty());
        QVERIFY(searchEmoji(QStringLiteral("heart qzxqzx")).isEmpty());
    }

    void fast()
    {
        emojiList();
        const QStringList queries = {QStringLiteral("a"), QStringLiteral("e"), QStringLiteral("face"),
                                     QStringLiteral("red heart"), QStringLiteral("qzxqzx"),
                                     QStringLiteral("s m i l e")};
        qint64 slowest = 0;
        for (const QString &q : queries) {
            QElapsedTimer t;
            t.start();
            searchEmoji(q);
            slowest = qMax(slowest, t.nsecsElapsed());
        }
        qInfo("slowest search: %.3f ms", slowest / 1e6);
        // Loose so a busy machine does not fail it; a search is well under
        // 2 ms here.
        QVERIFY2(slowest < 20'000'000, qPrintable(QString::number(slowest)));
    }

    void item()
    {
        const Emoji &e = emojiList().at(indexOf(kParty));
        const Item it = emojiItem(e);
        QCOMPARE(it.kind, ItemKind::Emoji);
        QCOMPARE(it.key, QStringLiteral("emoji:") + kParty);
        QCOMPARE(it.title, QStringLiteral("party popper"));
        QCOMPARE(it.subtitle, QStringLiteral("Activities"));
        QCOMPARE(it.icon, QStringLiteral("emoji:") + kParty);
        QCOMPARE(it.target, kParty);
        QCOMPARE(it.data.value(QStringLiteral("group")).toString(), QStringLiteral("Activities"));
    }
};

QTEST_GUILESS_MAIN(TestEmoji)
#include "tst_emoji.moc"
