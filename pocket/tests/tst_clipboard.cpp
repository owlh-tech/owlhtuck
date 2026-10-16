#include "win/ClipboardHistory.h"

#include <QFileInfo>
#include <QSignalSpy>
#include <QTemporaryDir>
#include <QUrl>
#include <QtTest>

// clipItem is tested on made-up entries. The one test against Windows only
// reads the history: it never activates or removes anything, as the clipboard
// it would touch is the user's own.
class TestClipboard : public QObject
{
    Q_OBJECT

    static ClipContent entry(const QString &id = QStringLiteral("{abc}"))
    {
        ClipContent c;
        c.id = id;
        c.when = QDateTime(QDate(2026, 10, 16), QTime(9, 30));
        return c;
    }
    static ClipContent text(const QString &t)
    {
        ClipContent c = entry();
        c.hasText = true;
        c.text = t;
        return c;
    }
    static QString fmt(const Item &it) { return it.data.value(QStringLiteral("format")).toString(); }
    static QString txt(const Item &it) { return it.data.value(QStringLiteral("text")).toString(); }

private slots:
    void commonFields()
    {
        const ClipContent c = text(QStringLiteral("hello"));
        const Item it = clipItem(c);
        QCOMPARE(it.kind, ItemKind::Clip);
        QCOMPARE(it.key, QStringLiteral("clip:{abc}"));
        QCOMPARE(it.target, QStringLiteral("{abc}"));
        QCOMPARE(it.data.value(QStringLiteral("when")).toDateTime(), c.when);
    }

    void plainText()
    {
        const Item it = clipItem(text(QStringLiteral("hello world")));
        QCOMPARE(it.title, QStringLiteral("hello world"));
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 1 line"));
        QCOMPARE(it.icon, QStringLiteral("glyph:E8C8"));
        QCOMPARE(fmt(it), QStringLiteral("text"));
        QCOMPARE(txt(it), QStringLiteral("hello world"));
    }

    void titleIsFirstNonEmptyLine()
    {
        const Item it = clipItem(text(QStringLiteral("\r\n   \r\n  second line here  \r\nthird\r\n")));
        QCOMPARE(it.title, QStringLiteral("second line here"));
        // The trailing line break does not make a fourth line.
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 4 lines"));
    }

    void titleCapped()
    {
        const Item it = clipItem(text(QString(500, QLatin1Char('x'))));
        QCOMPARE(it.title.size(), 200);
    }

    void titleCapKeepsSurrogatePairs()
    {
        // 199 letters then an emoji: the cut must not leave half of it.
        const QString t = QString(199, QLatin1Char('a')) + QStringLiteral("\U0001F600") + QStringLiteral("tail");
        const Item it = clipItem(text(t));
        QCOMPARE(it.title, QString(199, QLatin1Char('a')));
    }

    void longTextCountsCharacters()
    {
        const Item it = clipItem(text(QString(1204, QLatin1Char('a'))));
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 1,204 characters"));
    }

    void characterCountIsCodePoints()
    {
        QString t;
        for (int i = 0; i < 1000; ++i) t += QStringLiteral("\U0001F600");
        const Item it = clipItem(text(t));
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 1,000 characters"));
    }

    void shortTextCountsLines()
    {
        const Item it = clipItem(text(QStringLiteral("a\nb\nc\nd\ne\nf\ng\nh\ni\nj\nk\nl")));
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 12 lines"));
    }

    void textCappedAt64K()
    {
        const QString t = QString(1234567, QLatin1Char('a'));
        const Item it = clipItem(text(t));
        QCOMPARE(txt(it).size(), 64 * 1024);
        // The subtitle tells the real size, not the kept part's.
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 1,234,567 characters"));
    }

    void link_data()
    {
        QTest::addColumn<QString>("in");
        QTest::addColumn<bool>("isLink");
        QTest::newRow("https") << QStringLiteral("https://example.com/a?b=c#d") << true;
        QTest::newRow("http") << QStringLiteral("http://example.com") << true;
        QTest::newRow("upper scheme") << QStringLiteral("HTTPS://Example.com") << true;
        QTest::newRow("padded") << QStringLiteral("  https://example.com/x \r\n") << true;
        QTest::newRow("sentence") << QStringLiteral("see https://example.com") << false;
        QTest::newRow("two urls") << QStringLiteral("https://a.com\nhttps://b.com") << false;
        QTest::newRow("ftp") << QStringLiteral("ftp://example.com") << false;
        QTest::newRow("no host") << QStringLiteral("http://") << false;
        QTest::newRow("bare domain") << QStringLiteral("example.com") << false;
    }
    void link()
    {
        QFETCH(QString, in);
        QFETCH(bool, isLink);
        const Item it = clipItem(text(in));
        if (isLink) {
            QCOMPARE(fmt(it), QStringLiteral("link"));
            QCOMPARE(it.title, in.trimmed());
            QCOMPARE(it.subtitle, QStringLiteral("Link"));
            QCOMPARE(it.icon, QStringLiteral("glyph:E71B"));
            QCOMPARE(txt(it), in.trimmed());
        } else {
            QCOMPARE(fmt(it), QStringLiteral("text"));
            QCOMPARE(it.icon, QStringLiteral("glyph:E8C8"));
        }
    }

    void webLinkWithoutText()
    {
        ClipContent c = entry();
        c.webLink = QStringLiteral("https://example.com/");
        const Item it = clipItem(c);
        QCOMPARE(fmt(it), QStringLiteral("link"));
        QCOMPARE(it.title, QStringLiteral("https://example.com/"));
    }

    void htmlOrRtfWithText()
    {
        ClipContent c = text(QStringLiteral("Rich words"));
        c.hasHtml = true;
        Item it = clipItem(c);
        QCOMPARE(fmt(it), QStringLiteral("html"));
        QCOMPARE(it.title, QStringLiteral("Rich words"));
        QCOMPARE(it.icon, QStringLiteral("glyph:E8C8"));
        QCOMPARE(txt(it), QStringLiteral("Rich words"));

        c.hasHtml = false;
        c.hasRtf = true;
        QCOMPARE(fmt(clipItem(c)), QStringLiteral("html"));

        // A link copied from a page is still a link.
        c.text = QStringLiteral("https://example.com");
        QCOMPARE(fmt(clipItem(c)), QStringLiteral("link"));
    }

    void htmlWithoutText()
    {
        ClipContent c = entry();
        c.hasHtml = true;
        c.htmlText = QStringLiteral("Heading\nBody");
        const Item it = clipItem(c);
        QCOMPARE(fmt(it), QStringLiteral("html"));
        QCOMPARE(it.title, QStringLiteral("Heading"));
        QCOMPARE(it.subtitle, QStringLiteral("Text \u00B7 2 lines"));
    }

    void image()
    {
        ClipContent c = entry();
        c.imagePath = QStringLiteral("C:\\cache\\clip-abc.png");
        c.width = 1920;
        c.height = 1080;
        const Item it = clipItem(c);
        QCOMPARE(it.title, QStringLiteral("Image"));
        QCOMPARE(it.subtitle, QStringLiteral("1920 \u00D7 1080"));
        QCOMPARE(it.icon, QUrl::fromLocalFile(c.imagePath).toString());
        QVERIFY(it.icon.startsWith(QStringLiteral("file:///")));
        QCOMPARE(fmt(it), QStringLiteral("image"));
        QCOMPARE(it.data.value(QStringLiteral("image")).toString(), c.imagePath);
        QCOMPARE(it.data.value(QStringLiteral("width")).toInt(), 1920);
        QCOMPARE(it.data.value(QStringLiteral("height")).toInt(), 1080);
    }

    void textWinsOverImage()
    {
        // Excel and Word put a picture of the selection next to its text.
        ClipContent c = text(QStringLiteral("A1\tB1"));
        c.hasHtml = true;
        c.imagePath = QStringLiteral("C:\\cache\\clip-abc.png");
        c.width = c.height = 10;
        QCOMPARE(fmt(clipItem(c)), QStringLiteral("html"));
    }

    void files()
    {
        ClipContent c = entry();
        c.files = { QStringLiteral("report.docx"), QStringLiteral("photo.jpg"), QStringLiteral("Folder") };
        Item it = clipItem(c);
        QCOMPARE(it.title, QStringLiteral("report.docx"));
        QCOMPARE(it.subtitle, QStringLiteral("3 files"));
        QCOMPARE(it.icon, QStringLiteral("glyph:E8A5"));
        QCOMPARE(fmt(it), QStringLiteral("files"));

        c.files = { QStringLiteral("one.txt") };
        QCOMPARE(clipItem(c).subtitle, QStringLiteral("1 file"));

        // Files win over a text form of their names.
        c.hasText = true;
        c.text = QStringLiteral("C:\\one.txt");
        QCOMPARE(fmt(clipItem(c)), QStringLiteral("files"));
    }

    void blankText()
    {
        const Item it = clipItem(text(QStringLiteral("   \n\t ")));
        QVERIFY(!it.key.isEmpty());
        QCOMPARE(it.title, QStringLiteral("Blank text"));
        QCOMPARE(fmt(it), QStringLiteral("text"));
    }

    void nothingToShow()
    {
        ClipContent c = entry();
        c.hasRtf = true;   // RTF alone
        QVERIFY(clipItem(c).key.isEmpty());
        QVERIFY(clipItem(entry()).key.isEmpty());
    }

    // Reads the real history, read-only. Clipboard contents are private, so
    // only the status and the count are printed.
    void readsHistory()
    {
        QTemporaryDir cache;
        QVERIFY(cache.isValid());
        ClipboardHistory history(cache.path());
        QCOMPARE(history.status(), ClipboardHistory::Status::Unknown);
        QSignalSpy spy(&history, &ClipboardHistory::changed);
        history.refresh();
        QVERIFY(spy.wait(5000));
        QVERIFY(history.status() != ClipboardHistory::Status::Unknown);

        const QList<Item> items = history.items();
        static const char *names[] = { "Unknown", "Ok", "Disabled", "Denied", "Unavailable" };
        QMap<QString, int> perFormat;
        for (const Item &it : items) ++perFormat[fmt(it)];
        QStringList counts;
        for (auto i = perFormat.cbegin(); i != perFormat.cend(); ++i)
            counts << QStringLiteral("%1 %2").arg(i.value()).arg(i.key());
        qInfo("clipboard history: status %s, %d items (%s)", names[int(history.status())], int(items.size()),
              qPrintable(counts.join(QStringLiteral(", "))));
        if (history.status() != ClipboardHistory::Status::Ok) QVERIFY(items.isEmpty());

        static const QStringList formats = { QStringLiteral("text"), QStringLiteral("link"), QStringLiteral("image"),
                                             QStringLiteral("html"), QStringLiteral("files") };
        QDateTime previous;
        for (const Item &it : items) {
            QCOMPARE(it.kind, ItemKind::Clip);
            QVERIFY(it.key.startsWith(QStringLiteral("clip:")));
            QVERIFY(!it.target.isEmpty());
            QCOMPARE(it.key.mid(5), it.target);
            QVERIFY(!it.title.isEmpty());
            QVERIFY(!it.subtitle.isEmpty());
            QVERIFY(!it.icon.isEmpty());
            QVERIFY(formats.contains(fmt(it)));
            const QDateTime when = it.data.value(QStringLiteral("when")).toDateTime();
            QVERIFY(when.isValid());
            if (previous.isValid()) QVERIFY(when <= previous);   // newest first
            previous = when;
            if (fmt(it) == QStringLiteral("image")) {
                const QString png = it.data.value(QStringLiteral("image")).toString();
                QVERIFY(QFileInfo::exists(png));
                QVERIFY(it.data.value(QStringLiteral("width")).toInt() > 0);
            } else {
                QVERIFY(txt(it).size() <= 64 * 1024);
            }
        }
    }

    // Destroying the object right after asking for work must neither hang
    // nor run a late result against the dead object.
    void destroyWhileBusy()
    {
        QTemporaryDir cache;
        QElapsedTimer t;
        t.start();
        {
            ClipboardHistory history(cache.path());
            history.refresh();
        }
        QVERIFY(t.elapsed() < 3000);
        QCoreApplication::processEvents();
        QTest::qWait(200);
    }
};

QTEST_GUILESS_MAIN(TestClipboard)
#include "tst_clipboard.moc"
