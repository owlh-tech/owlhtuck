#include "core/Favicons.h"
#include "core/History.h"
#include "core/Matcher.h"
#include "core/PageTitles.h"
#include "core/Pins.h"
#include "core/Ranker.h"
#include "core/Url.h"

#include <QBuffer>
#include <QDir>
#include <QFile>
#include <QImageReader>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSignalSpy>
#include <QTcpServer>
#include <QTcpSocket>
#include <QTemporaryDir>
#include <QTimeZone>
#include <QtEndian>
#include <QtTest>

namespace {

const QDateTime kNow(QDate(2026, 10, 14), QTime(12, 0), QTimeZone::UTC);

Item make(ItemKind kind, const QString &key, const QString &title)
{
    Item i;
    i.kind = kind;
    i.key = key;
    i.title = title;
    return i;
}

Item web(const QString &query)
{
    return make(ItemKind::Web, QStringLiteral("web:"), QStringLiteral("Search the web for ") + query);
}

QList<Ranked> section(const Results &r, const QString &name)
{
    for (const auto &s : r.sections)
        if (s.first == name) return s.second;
    return {};
}

QByteArray png(int w, int h, QColor color)
{
    QImage img(w, h, QImage::Format_ARGB32);
    img.fill(color);
    QByteArray bytes;
    QBuffer b(&bytes);
    b.open(QIODevice::WriteOnly);
    img.save(&b, "PNG");
    return bytes;
}

// An .ico holding PNG frames, the way modern favicons are made.
QByteArray icoOfPngs(const QList<QPair<int, QByteArray>> &frames)
{
    QByteArray out;
    auto u16 = [&](quint16 v) {
        char b[2];
        qToLittleEndian(v, b);
        out.append(b, 2);
    };
    auto u32 = [&](quint32 v) {
        char b[4];
        qToLittleEndian(v, b);
        out.append(b, 4);
    };
    u16(0);
    u16(1);
    u16(quint16(frames.size()));
    quint32 offset = 6 + 16 * quint32(frames.size());
    for (const auto &f : frames) {
        out.append(char(f.first >= 256 ? 0 : f.first));
        out.append(char(f.first >= 256 ? 0 : f.first));
        out.append(char(0));
        out.append(char(0));
        u16(1);
        u16(32);
        u32(quint32(f.second.size()));
        u32(offset);
        offset += quint32(f.second.size());
    }
    for (const auto &f : frames) out.append(f.second);
    return out;
}

// A tiny HTTP/1.0 server on 127.0.0.1 for the fetch tests: path -> status,
// body. Counts the requests per path.
class TestServer : public QObject
{
public:
    struct Route
    {
        int status = 200;
        QByteArray type;
        QByteArray body;
    };
    QHash<QString, Route> routes;
    QHash<QString, int> hits;

    TestServer()
    {
        connect(&m_server, &QTcpServer::newConnection, this, [this] {
            while (QTcpSocket *s = m_server.nextPendingConnection()) {
                auto buffer = std::make_shared<QByteArray>();
                connect(s, &QTcpSocket::readyRead, this, [this, s, buffer] {
                    buffer->append(s->readAll());
                    if (!buffer->contains("\r\n\r\n")) return;
                    const QList<QByteArray> line = buffer->left(buffer->indexOf("\r\n")).split(' ');
                    const QString path = line.size() > 1 ? QString::fromLatin1(line[1]) : QString();
                    hits[path] += 1;
                    const Route r = routes.value(path, Route{404, "text/plain", "not found"});
                    QByteArray reply = "HTTP/1.0 " + QByteArray::number(r.status) + " X\r\nContent-Type: " + r.type
                                       + "\r\nContent-Length: " + QByteArray::number(r.body.size())
                                       + "\r\nConnection: close\r\n\r\n" + r.body;
                    s->write(reply);
                    s->disconnectFromHost();
                });
                connect(s, &QTcpSocket::disconnected, s, &QObject::deleteLater);
            }
        });
        m_server.listen(QHostAddress::LocalHost);
    }
    QString host() const { return QStringLiteral("127.0.0.1:%1").arg(m_server.serverPort()); }

private:
    QTcpServer m_server;
};

} // namespace

class TestUrl : public QObject
{
    Q_OBJECT

    QTemporaryDir m_dir;
    QString historyPath() const { return m_dir.filePath(QStringLiteral("history.json")); }
    QString pinsPath() const { return m_dir.filePath(QStringLiteral("pins.json")); }

private slots:
    // Page titles: the parse

    void titleIsReadAndCleaned()
    {
        QCOMPARE(pageTitle("<html><head><title>Hello</title></head></html>"), QStringLiteral("Hello"));
        QCOMPARE(pageTitle("<TITLE data-x=\"1\">\n  Pull requests \xC2\xB7 owlhtuck\n</TITLE>"),
                 QStringLiteral("Pull requests \u00B7 owlhtuck"));
        QCOMPARE(pageTitle("<title>A &amp; B &#8212; C &#x2019;s &middot; &unknown; &lt;x&gt;</title>"),
                 QStringLiteral("A & B \u2014 C \u2019s \u00B7 &unknown; <x>"));
        QCOMPARE(pageTitle("<html><body>no title</body></html>"), QString());
        QCOMPARE(pageTitle("<title></title>"), QString());
        QCOMPARE(pageTitle(QByteArray("<title>") + QByteArray(500, 'a') + "</title>").size(), 200);
    }
    void titleFollowsCharset()
    {
        // "Blåbär" in Latin-1, said by the header or by the page itself.
        const QByteArray latin1 = "<title>Bl\xE5" "b\xE4" "r</title>";
        QCOMPARE(pageTitle(latin1, "text/html; charset=ISO-8859-1"), QStringLiteral("Bl\u00E5b\u00E4r"));
        QCOMPARE(pageTitle("<meta charset=\"iso-8859-1\">" + latin1), QStringLiteral("Bl\u00E5b\u00E4r"));
        QCOMPARE(pageTitle("<title>Bl\xC3\xA5" "b\xC3\xA4" "r</title>"), QStringLiteral("Bl\u00E5b\u00E4r"));
    }

    // Page titles: the fetch, against a local server

    void fetchesPageTitle()
    {
        TestServer server;
        server.routes.insert(QStringLiteral("/board"), {200, "text/html; charset=utf-8", "<title>Sprint board</title>"});
        server.routes.insert(QStringLiteral("/file.pdf"), {200, "application/pdf", "<title>not html</title>"});
        PageTitles titles;
        QSignalSpy done(&titles, &PageTitles::done);
        const QString base = QStringLiteral("http://") + server.host();
        titles.fetch(base + QStringLiteral("/board"));
        titles.fetch(base + QStringLiteral("/board"));   // already in flight: nothing more
        QVERIFY(done.wait(10000));
        QCOMPARE(done.size(), 1);
        QCOMPARE(done[0][0].toString(), base + QStringLiteral("/board"));
        QCOMPARE(done[0][1].toString(), QStringLiteral("Sprint board"));
        QVERIFY(done[0][2].toBool());
        // An error page or something that is not HTML: answered, no title.
        done.clear();
        titles.fetch(base + QStringLiteral("/missing"));
        QVERIFY(done.wait(10000));
        QCOMPARE(done[0][1].toString(), QString());
        QVERIFY(done[0][2].toBool());
        done.clear();
        titles.fetch(base + QStringLiteral("/file.pdf"));
        QVERIFY(done.wait(10000));
        QCOMPARE(done[0][1].toString(), QString());
    }
    void unreachablePageIsNotAnswered()
    {
        quint16 port;
        {
            QTcpServer s;
            s.listen(QHostAddress::LocalHost);
            port = s.serverPort();
        }
        PageTitles titles;
        QSignalSpy done(&titles, &PageTitles::done);
        titles.fetch(QStringLiteral("http://127.0.0.1:%1/").arg(port));
        QVERIFY(done.wait(10000));
        QVERIFY(!done[0][2].toBool());
    }

    // Page titles: a pinned site takes its title, and its address still finds it

    void pinnedSiteTakesPageTitle()
    {
        Pins pins(pinsPath());
        const Item site = *urlItem(QStringLiteral("github.com/oliwer/owlhtuck/pulls"));
        pins.pin(site);
        pins.setPageTitle(site.key, QStringLiteral("Pull requests"));
        QCOMPARE(pins.items()[0].title, QStringLiteral("Pull requests"));
        QVERIFY(pins.items()[0].data.value(QStringLiteral("titled")).toBool());
        QVERIFY(pins.items()[0].keywords.contains(site.title));
        // Typed again, the address shows under the pin's title.
        QCOMPARE(pins.shown(site).title, QStringLiteral("Pull requests"));
        QVERIFY(pins.shown(site).keywords.contains(site.title));
        // A name of the user's own wins, and pinning again keeps the title.
        pins.rename(site.key, QStringLiteral("PRs"));
        QCOMPARE(pins.shown(site).title, QStringLiteral("PRs"));
        pins.pin(site);
        QCOMPARE(pins.items()[0].title, QStringLiteral("Pull requests"));
        QCOMPARE(pins.name(site.key), QStringLiteral("PRs"));
        // Matching finds it by the address too.
        QVERIFY(matchItem(QStringLiteral("github"), pins.shown(site)).tier > 0);
        // No title: only marked as looked up.
        pins.unpin(site.key);
        pins.pin(site);
        pins.setPageTitle(site.key, QString());
        QCOMPARE(pins.items()[0].title, site.title);
        QVERIFY(pins.items()[0].data.value(QStringLiteral("titled")).toBool());
    }
    void cleanup()
    {
        QFile::remove(historyPath());
        QFile::remove(pinsPath());
    }

    // urlItem

    void accepts_data()
    {
        QTest::addColumn<QString>("query");
        QTest::addColumn<QString>("title");
        QTest::addColumn<QString>("target");
        QTest::addColumn<QString>("host");
        QTest::addColumn<bool>("strong");
        auto row = [](const char *q, const char *title, const char *target, const char *host, bool strong) {
            QTest::newRow(q) << QString::fromUtf8(q) << QString::fromUtf8(title) << QString::fromUtf8(target)
                             << QString::fromUtf8(host) << strong;
        };
        row("github.com", "github.com", "https://github.com", "github.com", true);
        row("GitHub.com/qt/qtbase", "github.com/qt/qtbase", "https://github.com/qt/qtbase", "github.com", true);
        row("https://example.com/a?b=c#d", "example.com/a?b=c#d", "https://example.com/a?b=c#d", "example.com", true);
        row("http://x.y", "x.y", "http://x.y", "x.y", true);
        row("HTTPS://Example.COM/Path", "example.com/Path", "https://example.com/Path", "example.com", true);
        row("www.svt.se", "www.svt.se", "https://www.svt.se", "svt.se", true);
        row("localhost", "localhost", "http://localhost", "localhost", true);
        row("localhost:3000", "localhost:3000", "http://localhost:3000", "localhost:3000", true);
        row("localhost:3000/api", "localhost:3000/api", "http://localhost:3000/api", "localhost:3000", true);
        row("192.168.1.1", "192.168.1.1", "http://192.168.1.1", "192.168.1.1", true);
        row("192.168.1.1/admin", "192.168.1.1/admin", "http://192.168.1.1/admin", "192.168.1.1", true);
        row("https://192.168.1.1", "192.168.1.1", "https://192.168.1.1", "192.168.1.1", true);
        row("[::1]:8080", "[::1]:8080", "http://[::1]:8080", "[::1]:8080", true);
        row("sub.domain.co.uk", "sub.domain.co.uk", "https://sub.domain.co.uk", "sub.domain.co.uk", true);
        row("example.com:8080", "example.com:8080", "https://example.com:8080", "example.com:8080", true);
        row("  github.com  ", "github.com", "https://github.com", "github.com", true);
        row("github.com/", "github.com", "https://github.com", "github.com", true);
        row("github.com/qt/", "github.com/qt", "https://github.com/qt/", "github.com", true);
        row("http://intranet", "intranet", "http://intranet", "intranet", true);
        row("www.example.berlin", "www.example.berlin", "https://www.example.berlin", "example.berlin", true);
        row("docs.python.org", "docs.python.org", "https://docs.python.org", "docs.python.org", true);
        row("räksmörgås.se", "räksmörgås.se", "https://räksmörgås.se", "räksmörgås.se", true);
        // Weak: a bare name on a TLD that is also a file extension.
        row("readme.md", "readme.md", "https://readme.md", "readme.md", false);
        row("setup.py", "setup.py", "https://setup.py", "setup.py", false);
        row("notes.zip", "notes.zip", "https://notes.zip", "notes.zip", false);
        row("claude.ai", "claude.ai", "https://claude.ai", "claude.ai", false);
        row("Makefile.in", "makefile.in", "https://makefile.in", "makefile.in", false);
        // ...but anything more makes it an address.
        row("https://setup.py", "setup.py", "https://setup.py", "setup.py", true);
        row("www.setup.py", "www.setup.py", "https://www.setup.py", "setup.py", true);
        row("readme.md/x", "readme.md/x", "https://readme.md/x", "readme.md", true);
        row("claude.ai:443", "claude.ai:443", "https://claude.ai:443", "claude.ai:443", true);
    }
    void accepts()
    {
        QFETCH(QString, query);
        QFETCH(QString, title);
        QFETCH(QString, target);
        QFETCH(QString, host);
        QFETCH(bool, strong);
        auto item = urlItem(query);
        QVERIFY2(item, qPrintable(query));
        QCOMPARE(item->kind, ItemKind::Url);
        QCOMPARE(item->title, title);
        QCOMPARE(item->target, target);
        QCOMPARE(item->key, QStringLiteral("url:") + target);
        QCOMPARE(item->data.value(QStringLiteral("host")).toString(), host);
        QCOMPARE(item->data.value(QStringLiteral("strong")).toBool(), strong);
        QCOMPARE(item->subtitle, QStringLiteral("Open in browser"));
        QCOMPARE(item->icon, QStringLiteral("glyph:E774"));
    }

    void rejects_data()
    {
        QTest::addColumn<QString>("query");
        const char *rows[] = {
            "", "   ", "notepad", "github", "5 km", "12*1.25", "C:\\foo.txt", "C:/foo", "C:", "~\\x", "~/x",
            "\\\\server\\share", "github .com", "github.com /x", "go to github.com", "e.g", "i.e.", "1.5", "3.14",
            "1.2.3", "999.1.1.1", "a.b", "foo.bar", "file.txt", "index.ts", "node.js", "foo.", ".com", "foo..com",
            "-foo.com", "foo-.com", "mailto:me@x.com", "me@example.com", "ftp://example.com", "file:///C:/x",
            "e github.com", ":github.com", ":", "localhost:", "localhost:99999", "localhost:12ab", "github.com:x",
            "http://", "https:///path", "[::1", "[nonsense]:80", "2+2", "20% of 340", "v1.2",
        };
        for (const char *q : rows) QTest::newRow(q) << QString::fromUtf8(q);
    }
    void rejects()
    {
        QFETCH(QString, query);
        auto item = urlItem(query);
        QVERIFY2(!item, qPrintable(query + QStringLiteral(" -> ") + (item ? item->target : QString())));
    }

    void sameAddressSameKey()
    {
        QCOMPARE(urlItem(QStringLiteral("GitHub.com"))->key, urlItem(QStringLiteral("github.com/"))->key);
        QCOMPARE(urlItem(QStringLiteral("https://github.com"))->key, urlItem(QStringLiteral("github.com"))->key);
        QVERIFY(urlItem(QStringLiteral("http://github.com"))->key != urlItem(QStringLiteral("github.com"))->key);
    }

    // Ranking

    void strongUrlIsTopHit()
    {
        History h(historyPath());
        Pins p(pinsPath());
        const QString q = QStringLiteral("github.com");
        // A file whose title starts with the query, opened often and pinned.
        Item notes = make(ItemKind::File, QStringLiteral("path:C:\\github.com notes.txt"), QStringLiteral("github.com notes.txt"));
        for (int i = 0; i < 5; ++i) h.record(notes, q, kNow);
        p.pin(notes);
        Results r = rank(q, {notes}, {*urlItem(q), web(q)}, h, p, kNow);
        QVERIFY(r.top);
        QCOMPARE(r.top->item.kind, ItemKind::Url);
        QCOMPARE(r.top->item.target, QStringLiteral("https://github.com"));
        QCOMPARE(section(r, QStringLiteral("Folders and files")).size(), 1);
        QList<Ranked> webs = section(r, QStringLiteral("Web"));
        QCOMPARE(webs.size(), 1);
        QCOMPARE(webs[0].item.kind, ItemKind::Web);
    }
    void calculationBeatsStrongUrl()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item url = *urlItem(QStringLiteral("example.com"));
        Item calc = make(ItemKind::Calculation, QStringLiteral("calc:x"), QStringLiteral("4"));
        // Whichever order the parsers give them in.
        for (const QList<Item> &parsed : {QList<Item>{url, calc, web(QStringLiteral("x"))}, QList<Item>{calc, url, web(QStringLiteral("x"))}}) {
            Results r = rank(QStringLiteral("example.com"), {}, parsed, h, p, kNow);
            QCOMPARE(r.top->item.kind, ItemKind::Calculation);
            QList<Ranked> webs = section(r, QStringLiteral("Web"));
            QCOMPARE(webs.size(), 2);
            QCOMPARE(webs[0].item.kind, ItemKind::Url);
            QCOMPARE(webs[1].item.kind, ItemKind::Web);
        }
    }
    void weakUrlYieldsToMatches()
    {
        History h(historyPath());
        Pins p(pinsPath());
        const QString q = QStringLiteral("readme.md");
        Item file = make(ItemKind::File, QStringLiteral("path:C:\\readme.md"), QStringLiteral("readme.md"));
        Item url = *urlItem(q);
        QVERIFY(!url.data.value(QStringLiteral("strong")).toBool());
        Results r = rank(q, {file}, {url, web(q)}, h, p, kNow);
        QCOMPARE(r.top->item.key, file.key);
        QList<Ranked> webs = section(r, QStringLiteral("Web"));
        QCOMPARE(webs.size(), 2);
        QCOMPARE(webs[0].item.key, url.key);   // above "Search the web"
        QCOMPARE(webs[1].item.kind, ItemKind::Web);
        // Even a fuzzy match beats it.
        Item fuzzy = make(ItemKind::App, QStringLiteral("app:rx"), QStringLiteral("Read Me Daily"));
        QVERIFY(matchItem(QStringLiteral("rmd"), fuzzy).tier > 0);
        Item rmd = url;
        rmd.title = QStringLiteral("rmd");   // stands in for a weak address typed as "rmd"
        QCOMPARE(rank(QStringLiteral("rmd"), {fuzzy}, {rmd, web(q)}, h, p, kNow).top->item.key, fuzzy.key);
    }
    void weakUrlTopWhenNothingElse()
    {
        History h(historyPath());
        Pins p(pinsPath());
        const QString q = QStringLiteral("setup.py");
        Results r = rank(q, {make(ItemKind::App, QStringLiteral("app:Notepad"), QStringLiteral("Notepad"))},
                         {*urlItem(q), web(q)}, h, p, kNow);
        QCOMPARE(r.top->item.kind, ItemKind::Url);
        QList<Ranked> webs = section(r, QStringLiteral("Web"));
        QCOMPARE(webs.size(), 1);
        QCOMPARE(webs[0].item.kind, ItemKind::Web);
    }
    void urlCandidatesRankNormally()
    {
        History h(historyPath());
        Pins p(pinsPath());
        // A pinned address shows in Web when the query matches it, like any pin.
        Item pinned = *urlItem(QStringLiteral("github.com/qt"));
        p.pin(pinned);
        Item app = make(ItemKind::App, QStringLiteral("app:Git Bash"), QStringLiteral("Git Bash"));
        // Both start with "git" and the pin's lift is within a near tie, so the app wins.
        Results r = rank(QStringLiteral("git"), {app, pinned}, {web(QStringLiteral("git"))}, h, p, kNow);
        QCOMPARE(r.top->item.key, app.key);
        QList<Ranked> webs = section(r, QStringLiteral("Web"));
        QCOMPARE(webs.size(), 2);
        QCOMPARE(webs[0].item.key, pinned.key);
        QCOMPARE(webs[1].item.kind, ItemKind::Web);
        // Opened before for this query: the address is the top hit.
        for (int i = 0; i < 3; ++i) h.record(pinned, QStringLiteral("git"), kNow);
        QCOMPARE(rank(QStringLiteral("git"), {app, pinned}, {web(QStringLiteral("git"))}, h, p, kNow).top->item.key, pinned.key);
    }
    void weakUrlWithAnOpenedCopyShowsOnce()
    {
        History h(historyPath());
        Pins p(pinsPath());
        const QString q = QStringLiteral("setup.py");
        Item url = *urlItem(q);
        Item file = make(ItemKind::File, QStringLiteral("path:C:\\setup.py"), QStringLiteral("setup.py"));
        for (int i = 0; i < 3; ++i) h.record(url, q, kNow);
        // The history copy matches and ranks on its merits: a weak parsed copy
        // does not drag it down, and it shows once.
        Results r = rank(q, {file, url}, {url, web(q)}, h, p, kNow);
        QCOMPARE(r.top->item.key, url.key);
        int seen = 0;
        for (const auto &s : r.sections)
            for (const Ranked &x : s.second) seen += x.item.key == url.key ? 1 : 0;
        QCOMPARE(seen, 0);
    }
    void strongUrlWithAPinnedCopyShowsOnce()
    {
        History h(historyPath());
        Pins p(pinsPath());
        Item url = *urlItem(QStringLiteral("github.com"));
        p.pin(url);
        Results r = rank(QStringLiteral("github.com"), {url}, {*urlItem(QStringLiteral("github.com")), web(QStringLiteral("x"))}, h, p, kNow);
        QCOMPARE(r.top->item.key, url.key);
        QList<Ranked> webs = section(r, QStringLiteral("Web"));
        QCOMPARE(webs.size(), 1);
        QCOMPARE(webs[0].item.kind, ItemKind::Web);
    }

    // Favicons: the pure parts

    void candidatesPickTheBest()
    {
        // Plain literals: moc loses its place in a raw string spanning lines.
        const QByteArray html = "<!doctype html><html><head>\n"
                                "<meta charset=\"utf-8\">\n"
                                "<!-- <link rel=\"icon\" href=\"/old.png\" sizes=\"512x512\"> -->\n"
                                "<link rel=\"stylesheet\" href=\"/site.css\">\n"
                                "<link href='/favicon-16.png' rel='icon' type='image/png' sizes='16x16'>\n"
                                "<LINK REL=\"Shortcut Icon\" HREF=\"/favicon.ico\">\n"
                                "<link rel=icon type=image/svg+xml href=/logo.svg>\n"
                                "<link rel=\"mask-icon\" href=\"/mask.svg\" color=\"black\">\n"
                                "<link sizes=\"32x32 192x192\" rel=\"icon\" href=\"/favicon-192.png?v=2&amp;x=1\">\n"
                                "<link rel=\"apple-touch-icon\" href=\"https://cdn.example.net/touch.png\">\n"
                                "<link rel=\"manifest\" href=\"/site.webmanifest\">\n"
                                "</head><body></body></html>";
        const QList<QUrl> c = faviconCandidates(html, QUrl(QStringLiteral("https://www.example.com/start/index.html")));
        const QStringList got = [&] {
            QStringList s;
            for (const QUrl &u : c) s << u.toString();
            return s;
        }();
        QCOMPARE(got, (QStringList{
                          QStringLiteral("https://www.example.com/favicon-192.png?v=2&x=1"),
                          QStringLiteral("https://cdn.example.net/touch.png"),
                          QStringLiteral("https://www.example.com/favicon.ico"),
                          QStringLiteral("https://www.example.com/favicon-16.png"),
                          QStringLiteral("https://www.example.com/logo.svg"),
                      }));
    }
    void candidatesResolveRelativeAndBase()
    {
        const QUrl page(QStringLiteral("https://example.com/docs/page.html"));
        QList<QUrl> c = faviconCandidates("<link rel=\"icon\" href=\"img/i.png\">", page);
        QCOMPARE(c.first(), QUrl(QStringLiteral("https://example.com/docs/img/i.png")));
        QCOMPARE(c.last(), QUrl(QStringLiteral("https://example.com/favicon.ico")));
        c = faviconCandidates("<base href=\"https://static.example.com/assets/\"><link rel=\"icon\" href=\"i.png\">", page);
        QCOMPARE(c.first(), QUrl(QStringLiteral("https://static.example.com/assets/i.png")));
        // The fallback stays at the page's own origin, not the base's.
        QCOMPARE(c.last(), QUrl(QStringLiteral("https://example.com/favicon.ico")));
        c = faviconCandidates("<link rel=\"icon\" href=\"//cdn.example.org/i.png\">", page);
        QCOMPARE(c.first(), QUrl(QStringLiteral("https://cdn.example.org/i.png")));
    }
    void candidatesFallBackToFaviconIco()
    {
        const QUrl page(QStringLiteral("https://example.com:8443/a/b?c"));
        QCOMPARE(faviconCandidates({}, page), QList<QUrl>{QUrl(QStringLiteral("https://example.com:8443/favicon.ico"))});
        QCOMPARE(faviconCandidates("<html><link rel=\"icon\" href=\"/favicon.ico\"></html>", page),
                 QList<QUrl>{QUrl(QStringLiteral("https://example.com:8443/favicon.ico"))});
        // Junk and odd schemes are skipped.
        QCOMPARE(faviconCandidates("<link rel=\"icon\"><link rel=\"icon\" href=\"\"><link rel=\"icon\" href=\"javascript:void(0)\">", page).size(), 1);
    }
    void candidatesKeepDataUrls()
    {
        const QList<QUrl> c = faviconCandidates("<link rel=\"icon\" href=\"data:image/png;base64,iVBORw0KGgo=\">",
                                                QUrl(QStringLiteral("https://example.com/")));
        QCOMPARE(c.size(), 2);
        QCOMPARE(c.first().scheme(), QStringLiteral("data"));
    }
    void fileNames()
    {
        QCOMPARE(faviconFileName(QStringLiteral("GitHub.com")), QStringLiteral("github.com"));
        QCOMPARE(faviconFileName(QStringLiteral("www.svt.se")), QStringLiteral("svt.se"));
        QCOMPARE(faviconFileName(QStringLiteral("localhost:3000")), QStringLiteral("localhost_3000"));
        QCOMPARE(faviconFileName(QStringLiteral("[::1]:8080")), QStringLiteral("__1_8080"));
        QCOMPARE(faviconFileName(QStringLiteral("räksmörgås.se")), QStringLiteral("xn--rksmrgs-5wao1o.se"));
        QCOMPARE(faviconFileName(QStringLiteral("../../evil")), QStringLiteral("evil"));
        QCOMPARE(faviconFileName(QStringLiteral("a/b\\c")), QStringLiteral("abc"));
        QVERIFY(faviconFileName(QString()).isEmpty());
        QVERIFY(faviconFileName(QStringLiteral("///")).isEmpty());
    }
    void imageFitsInto64()
    {
        QImage img = faviconImage(png(16, 16, Qt::red));
        QCOMPARE(img.size(), QSize(64, 64));
        QCOMPARE(img.pixelColor(32, 32), QColor(Qt::red));
        // Wide: kept in proportion, centered on transparency.
        img = faviconImage(png(128, 64, Qt::blue));
        QCOMPARE(img.size(), QSize(64, 64));
        QCOMPARE(img.pixelColor(32, 32), QColor(Qt::blue));
        QCOMPARE(img.pixelColor(32, 2).alpha(), 0);
        QVERIFY(faviconImage(QByteArray()).isNull());
        QVERIFY(faviconImage("<html>not an image</html>").isNull());
    }
    void icoTakesTheLargestFrame()
    {
        if (!QImageReader::supportedImageFormats().contains("ico")) QSKIP("Qt's ico image plugin is not deployed next to the test");
        const QByteArray ico = icoOfPngs({{16, png(16, 16, Qt::red)}, {48, png(48, 48, Qt::blue)}, {32, png(32, 32, Qt::green)}});
        const QImage img = faviconImage(ico);
        QCOMPARE(img.size(), QSize(64, 64));
        QCOMPARE(img.pixelColor(32, 32), QColor(Qt::blue));
    }

    // Favicons: the fetch, against a local server

    void fetchesLinkedIcon()
    {
        TestServer server;
        server.routes.insert(QStringLiteral("/"), {200, "text/html", "<link rel=\"icon\" sizes=\"32x32\" href=\"/i.png\">"});
        server.routes.insert(QStringLiteral("/i.png"), {200, "image/png", png(32, 32, Qt::green)});
        QTemporaryDir dir;
        Favicons icons(dir.path());
        const QString host = server.host();
        QCOMPARE(icons.iconFor(host), QStringLiteral("glyph:E774"));
        QVERIFY(!icons.has(host));
        QSignalSpy ready(&icons, &Favicons::ready);
        icons.fetch(host);
        icons.fetch(host);   // already in flight: nothing more
        QVERIFY(ready.wait(10000));
        QCOMPARE(ready.size(), 1);
        QCOMPARE(ready[0][0].toString(), host);
        QVERIFY(icons.has(host));
        const QString file = dir.filePath(faviconFileName(host) + QStringLiteral(".png"));
        QCOMPARE(icons.iconFor(host), QUrl::fromLocalFile(file).toString());
        QImage saved(file);
        QCOMPARE(saved.size(), QSize(64, 64));
        QCOMPARE(saved.pixelColor(32, 32), QColor(Qt::green));
        QCOMPARE(server.hits.value(QStringLiteral("/")), 1);
        QCOMPARE(server.hits.value(QStringLiteral("/i.png")), 1);
        // Cached: no more requests, and a new instance sees the file.
        icons.fetch(host);
        QTest::qWait(200);
        QCOMPARE(server.hits.value(QStringLiteral("/")), 1);
        QVERIFY(Favicons(dir.path()).has(host));
    }
    void fallsBackPastBrokenIcons()
    {
        TestServer server;
        // A missing icon, one too big to be an icon, one that is not an image,
        // and then /favicon.ico, which works.
        server.routes.insert(QStringLiteral("/"), {200, "text/html",
                                                   "<link rel=\"icon\" sizes=\"64x64\" href=\"/missing.png\">\n"
                                                   "<link rel=\"icon\" sizes=\"48x48\" href=\"/huge.png\">\n"
                                                   "<link rel=\"icon\" sizes=\"32x32\" href=\"/text.png\">"});
        server.routes.insert(QStringLiteral("/huge.png"), {200, "image/png", QByteArray(2 * 1024 * 1024, 'x')});
        server.routes.insert(QStringLiteral("/text.png"), {200, "image/png", "hello"});
        server.routes.insert(QStringLiteral("/favicon.ico"), {200, "image/x-icon", png(16, 16, Qt::red)});
        QTemporaryDir dir;
        Favicons icons(dir.path());
        QSignalSpy ready(&icons, &Favicons::ready);
        icons.fetch(server.host());
        QVERIFY(ready.wait(10000));
        for (const char *path : {"/missing.png", "/huge.png", "/text.png", "/favicon.ico"})
            QCOMPARE(server.hits.value(QString::fromLatin1(path)), 1);
        QCOMPARE(QImage(dir.filePath(faviconFileName(server.host()) + QStringLiteral(".png"))).pixelColor(32, 32), QColor(Qt::red));
    }
    void failureIsRememberedForADay()
    {
        TestServer server;   // 404 for everything
        QTemporaryDir dir;
        const QString host = server.host();
        const QString name = faviconFileName(host);
        const QString failedPath = dir.filePath(QStringLiteral("failed.json"));
        {
            Favicons icons(dir.path());
            QSignalSpy ready(&icons, &Favicons::ready);
            icons.fetch(host);
            QTRY_VERIFY_WITH_TIMEOUT(QFile::exists(failedPath), 10000);
            QVERIFY(ready.isEmpty());
            QCOMPARE(server.hits.value(QStringLiteral("/")), 1);
            QCOMPARE(server.hits.value(QStringLiteral("/favicon.ico")), 1);
            QCOMPARE(icons.iconFor(host), QStringLiteral("glyph:E774"));
        }
        QFile f(failedPath);
        QVERIFY(f.open(QIODevice::ReadOnly));
        QVERIFY(QJsonDocument::fromJson(f.readAll()).object().contains(name));
        f.close();
        // A new instance (Pocket restarted) still leaves it alone.
        {
            Favicons icons(dir.path());
            icons.fetch(host);
            QTest::qWait(300);
            QCOMPARE(server.hits.value(QStringLiteral("/")), 1);
        }
        // A day later it asks again, and a success clears the failure.
        QJsonObject old;
        old.insert(name, QDateTime::currentDateTimeUtc().addSecs(-25 * 3600).toString(Qt::ISODate));
        QVERIFY(f.open(QIODevice::WriteOnly | QIODevice::Truncate));
        f.write(QJsonDocument(old).toJson());
        f.close();
        server.routes.insert(QStringLiteral("/favicon.ico"), {200, "image/png", png(16, 16, Qt::red)});
        Favicons icons(dir.path());
        QSignalSpy ready(&icons, &Favicons::ready);
        icons.fetch(host);
        QVERIFY(ready.wait(10000));
        QCOMPARE(server.hits.value(QStringLiteral("/")), 2);
        QVERIFY(f.open(QIODevice::ReadOnly));
        QVERIFY(!QJsonDocument::fromJson(f.readAll()).object().contains(name));
    }
    void deadHostFailsQuietly()
    {
        // Nothing listens on this port: the fetch gives up without a signal.
        QTcpServer probe;
        QVERIFY(probe.listen(QHostAddress::LocalHost));
        const QString host = QStringLiteral("127.0.0.1:%1").arg(probe.serverPort());
        probe.close();
        QTemporaryDir dir;
        Favicons icons(dir.path());
        QSignalSpy ready(&icons, &Favicons::ready);
        icons.fetch(host);
        QTRY_VERIFY_WITH_TIMEOUT(QFile::exists(dir.filePath(QStringLiteral("failed.json"))), 15000);
        QVERIFY(ready.isEmpty());
        QVERIFY(!icons.has(host));
    }

    // A manual check against real sites, off unless POCKET_NET_TESTS is set.
    // POCKET_NET_DIR keeps the icons in a folder to look at.
    void realSites()
    {
        if (qEnvironmentVariableIsEmpty("POCKET_NET_TESTS")) QSKIP("set POCKET_NET_TESTS=1 to fetch real sites' icons");
        QTemporaryDir tmp;
        const QString dir = qEnvironmentVariableIsEmpty("POCKET_NET_DIR") ? tmp.path() : qEnvironmentVariable("POCKET_NET_DIR");
        Favicons icons(dir);
        QSignalSpy ready(&icons, &Favicons::ready);
        const QStringList hosts{QStringLiteral("github.com"), QStringLiteral("en.wikipedia.org"), QStringLiteral("svt.se"),
                                QStringLiteral("qt.io")};
        for (const QString &h : hosts) icons.fetch(h);
        QTRY_VERIFY_WITH_TIMEOUT(ready.size() == hosts.size(), 30000);
        for (const QString &h : hosts) {
            QVERIFY2(icons.has(h), qPrintable(h));
            qInfo() << h << icons.iconFor(h);
        }
    }
};

QTEST_GUILESS_MAIN(TestUrl)
#include "tst_url.moc"
