#include "Favicons.h"

#include <QBuffer>
#include <QDir>
#include <QFile>
#include <QHostAddress>
#include <QImageReader>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QPainter>
#include <QRegularExpression>
#include <QSaveFile>
#include <algorithm>

namespace {

constexpr int kSize = 64;
constexpr int kTimeoutMs = 6000;            // without a byte for this long, give up
constexpr int kMaxRedirects = 5;
constexpr qint64 kHtmlCap = 512 * 1024;     // the <head> is near the top; the rest is not needed
constexpr qint64 kIconCap = 1024 * 1024;    // a bigger "icon" is not an icon
constexpr qint64 kFailedSecs = 24 * 3600;
const QString kGlobe = QStringLiteral("glyph:E774");
const QByteArray kUserAgent = QByteArrayLiteral("Mozilla/5.0 (Windows NT 10.0; Win64; x64) Pocket/0.1 (site icon)");

// Lower case, trimmed, no "www.": "WWW.SVT.se" and "svt.se" are one site.
QString normalizedHost(const QString &host)
{
    QString h = host.trimmed().toLower();
    if (h.startsWith(QLatin1String("www."))) h = h.mid(4);
    return h;
}

// The host without its port: "localhost:3000" -> "localhost", "[::1]:80" -> "::1".
QString bareHost(const QString &host)
{
    if (host.startsWith(QLatin1Char('['))) {
        const qsizetype close = host.indexOf(QLatin1Char(']'));
        return close < 0 ? host : host.mid(1, close - 1);
    }
    const qsizetype colon = host.indexOf(QLatin1Char(':'));
    return colon < 0 ? host : host.left(colon);
}

// Local servers rarely speak TLS, so they are asked over http.
bool isLocal(const QString &host)
{
    const QString h = bareHost(host);
    QHostAddress addr;
    return h == QLatin1String("localhost") || addr.setAddress(h);
}

QString decodeEntities(QString s)
{
    s.replace(QLatin1String("&quot;"), QLatin1String("\""));
    s.replace(QLatin1String("&#39;"), QLatin1String("'"));
    s.replace(QLatin1String("&apos;"), QLatin1String("'"));
    s.replace(QLatin1String("&lt;"), QLatin1String("<"));
    s.replace(QLatin1String("&gt;"), QLatin1String(">"));
    s.replace(QLatin1String("&#x2F;"), QLatin1String("/"), Qt::CaseInsensitive);
    s.replace(QLatin1String("&#47;"), QLatin1String("/"));
    s.replace(QLatin1String("&amp;"), QLatin1String("&"));   // last, so "&amp;lt;" stays "&lt;"
    return s;
}

// A tag's attributes, names lower case, the first of a name winning. Values
// may be double quoted, single quoted or bare; a name alone has an empty value.
QHash<QString, QString> attributes(const QString &text)
{
    static const QRegularExpression re(
        QStringLiteral(R"re(([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?)re"));
    QHash<QString, QString> attrs;
    for (auto it = re.globalMatch(text); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        const QString name = m.captured(1).toLower();
        if (attrs.contains(name)) continue;
        QString value = m.captured(2);
        if (m.capturedStart(3) >= 0) value = m.captured(3);
        if (m.capturedStart(4) >= 0) value = m.captured(4);
        attrs.insert(name, decodeEntities(value));
    }
    return attrs;
}

// The largest edge in a sizes attribute ("16x16 32x32" -> 32), 0 for "any"
// or nothing usable.
int largestSize(const QString &sizes)
{
    static const QRegularExpression re(QStringLiteral(R"((\d+)\s*[xX]\s*(\d+))"));
    int best = 0;
    for (auto it = re.globalMatch(sizes); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        best = std::max({best, m.captured(1).toInt(), m.captured(2).toInt()});
    }
    return best;
}

} // namespace

QList<QUrl> faviconCandidates(const QByteArray &html, const QUrl &pageUrl)
{
    QString text = QString::fromUtf8(html);
    // Commented-out links are not links.
    static const QRegularExpression comments(QStringLiteral("<!--.*?-->"), QRegularExpression::DotMatchesEverythingOption);
    text.remove(comments);

    static const QRegularExpression tags(QStringLiteral(R"(<(link|base)\b([^>]*)>)"),
                                         QRegularExpression::CaseInsensitiveOption);
    QUrl base = pageUrl;
    struct Candidate
    {
        QUrl url;
        bool svg;
        int size;
    };
    QList<Candidate> found;
    QList<QHash<QString, QString>> links;
    bool haveBase = false;
    for (auto it = tags.globalMatch(text); it.hasNext();) {
        const QRegularExpressionMatch m = it.next();
        QHash<QString, QString> attrs = attributes(m.captured(2));
        if (m.captured(1).compare(QLatin1String("base"), Qt::CaseInsensitive) == 0) {
            // Only the first <base href> counts, and it counts for every link.
            const QString href = attrs.value(QStringLiteral("href")).trimmed();
            if (!haveBase && !href.isEmpty()) {
                base = pageUrl.resolved(QUrl(href));
                haveBase = true;
            }
            continue;
        }
        links.append(std::move(attrs));
    }

    for (const auto &attrs : links) {
        const QStringList rel = attrs.value(QStringLiteral("rel")).toLower().split(QRegularExpression(QStringLiteral(R"(\s+)")),
                                                                                    Qt::SkipEmptyParts);
        const bool touch = rel.contains(QLatin1String("apple-touch-icon"))
                           || rel.contains(QLatin1String("apple-touch-icon-precomposed"));
        // "mask-icon" (Safari's one-colour SVG) is a different word, so it never matches.
        if (!touch && !rel.contains(QLatin1String("icon"))) continue;
        const QString href = attrs.value(QStringLiteral("href")).trimmed();
        if (href.isEmpty()) continue;
        const QUrl url = base.resolved(QUrl(href));
        const QString scheme = url.scheme();
        if (!url.isValid() || (scheme != QLatin1String("http") && scheme != QLatin1String("https") && scheme != QLatin1String("data")))
            continue;
        const QString type = attrs.value(QStringLiteral("type")).toLower();
        const bool svg = type.contains(QLatin1String("svg")) || url.path().toLower().endsWith(QLatin1String(".svg"))
                         || href.startsWith(QLatin1String("data:image/svg"), Qt::CaseInsensitive);
        int size = largestSize(attrs.value(QStringLiteral("sizes")));
        // Undeclared: a touch icon is 180 px by Apple's rules; a plain icon is
        // usually a 16 or 32 px favicon.
        if (size == 0) size = touch ? 180 : 32;
        found.append(Candidate{url, svg, size});
    }
    // QImage may not read SVG at all, so it goes last; then bigger is better.
    std::stable_sort(found.begin(), found.end(), [](const Candidate &a, const Candidate &b) {
        if (a.svg != b.svg) return !a.svg;
        return a.size > b.size;
    });

    QList<QUrl> urls;
    for (const Candidate &c : found)
        if (!urls.contains(c.url)) urls.append(c.url);
    if (pageUrl.isValid() && !pageUrl.host().isEmpty()) {
        QUrl root = pageUrl.adjusted(QUrl::RemovePath | QUrl::RemoveQuery | QUrl::RemoveFragment | QUrl::RemoveUserInfo);
        root.setPath(QStringLiteral("/favicon.ico"));
        if (!urls.contains(root)) urls.append(root);
    }
    return urls;
}

QImage faviconImage(const QByteArray &data)
{
    if (data.isEmpty()) return {};
    QBuffer buffer;
    buffer.setData(data);
    if (!buffer.open(QIODevice::ReadOnly)) return {};
    QImageReader reader(&buffer);
    reader.setDecideFormatFromContent(true);
    const QByteArray format = reader.format();
    QImage best;
    if (format == "svg" || format == "svgz") {
        // A vector: render it straight at the size we keep.
        QSize s = reader.size();
        if (s.isEmpty()) s = QSize(kSize, kSize);
        reader.setScaledSize(s.scaled(kSize, kSize, Qt::KeepAspectRatio));
        best = reader.read();
    } else if (reader.imageCount() > 1) {
        // An .ico holds several sizes; the largest scales down best.
        for (int i = 0; i < reader.imageCount(); ++i) {
            if (!reader.jumpToImage(i)) break;
            QImage frame = reader.read();
            if (frame.isNull()) continue;
            if (best.isNull() || qint64(frame.width()) * frame.height() > qint64(best.width()) * best.height()) best = frame;
        }
    } else {
        best = reader.read();
    }
    if (best.isNull() || best.width() <= 0 || best.height() <= 0) return {};

    QImage out(kSize, kSize, QImage::Format_ARGB32_Premultiplied);
    out.fill(Qt::transparent);
    const QImage scaled = best.size() == QSize(kSize, kSize)
                              ? best
                              : best.scaled(kSize, kSize, Qt::KeepAspectRatio, Qt::SmoothTransformation);
    QPainter p(&out);
    p.drawImage((kSize - scaled.width()) / 2, (kSize - scaled.height()) / 2, scaled);
    p.end();
    return out;
}

QString faviconFileName(const QString &host)
{
    const QString h = normalizedHost(host);
    if (h.isEmpty()) return {};
    // Punycode the name part so "räksmörgås.se" gets an ASCII file name; the
    // port, if any, stays as it is.
    QString name;
    if (!h.startsWith(QLatin1Char('['))) {
        const QString bare = bareHost(h);
        const QString ace = QString::fromLatin1(QUrl::toAce(bare));
        name = (ace.isEmpty() ? bare : ace) + h.mid(bare.size());
    } else {
        name = h;
    }
    QString out;
    for (QChar c : name.toLower()) {
        if ((c >= QLatin1Char('a') && c <= QLatin1Char('z')) || (c >= QLatin1Char('0') && c <= QLatin1Char('9'))
            || c == QLatin1Char('.') || c == QLatin1Char('-'))
            out += c;
        else if (c == QLatin1Char(':'))
            out += QLatin1Char('_');
    }
    while (out.startsWith(QLatin1Char('.'))) out.remove(0, 1);
    if (out.size() > 200) out.truncate(200);
    if (out.isEmpty() || out == QLatin1String("failed")) return {};
    return out;
}

// One host's fetch: the pages to try, then the icons the page named.
struct Favicons::Job
{
    QString host;          // normalized: lower case, no "www."
    QString name;          // the cache file name
    QList<QUrl> pages;
    QList<QUrl> icons;
    QUrl lastPage;         // for /favicon.ico when no page answered at all
};

Favicons::Favicons(const QString &dir, QObject *parent) : QObject(parent), m_dir(dir)
{
    // One small directory listing up front, so iconFor() never touches the
    // disk while the results list asks for every row.
    const QStringList files = QDir(m_dir).entryList({QStringLiteral("*.png")}, QDir::Files);
    for (const QString &f : files) m_have.insert(f.chopped(4));

    QFile f(QDir(m_dir).filePath(QStringLiteral("failed.json")));
    if (f.open(QIODevice::ReadOnly)) {
        const QJsonObject o = QJsonDocument::fromJson(f.readAll()).object();
        for (auto it = o.begin(); it != o.end(); ++it) {
            const QDateTime when = QDateTime::fromString(it.value().toString(), Qt::ISODate);
            if (when.isValid()) m_failed.insert(it.key(), when);
        }
    }
}

QString Favicons::pathOf(const QString &name) const
{
    return QDir(m_dir).filePath(name + QStringLiteral(".png"));
}

bool Favicons::has(const QString &host) const
{
    const QString name = faviconFileName(host);
    return !name.isEmpty() && m_have.contains(name);
}

QString Favicons::iconFor(const QString &host) const
{
    const QString name = faviconFileName(host);
    if (name.isEmpty() || !m_have.contains(name)) return kGlobe;
    return QUrl::fromLocalFile(pathOf(name)).toString();
}

void Favicons::fetch(const QString &host)
{
    const QString name = faviconFileName(host);
    if (name.isEmpty() || m_have.contains(name) || m_inFlight.contains(name)) return;
    const auto failed = m_failed.constFind(name);
    if (failed != m_failed.constEnd()) {
        const qint64 since = failed->secsTo(QDateTime::currentDateTimeUtc());
        if (since >= 0 && since < kFailedSecs) return;
    }
    if (!m_net) m_net = new QNetworkAccessManager(this);

    auto job = std::make_shared<Job>();
    job->host = normalizedHost(host);
    job->name = name;
    if (isLocal(job->host)) {
        job->pages << QUrl(QStringLiteral("http://") + job->host + QLatin1Char('/'));
    } else {
        job->pages << QUrl(QStringLiteral("https://") + job->host + QLatin1Char('/'));
        // Some sites answer only on www.
        job->pages << QUrl(QStringLiteral("https://www.") + job->host + QLatin1Char('/'));
    }
    m_inFlight.insert(name);
    nextPage(job);
}

void Favicons::get(const QUrl &url, qint64 cap, Done done)
{
    QNetworkRequest request(url);
    request.setTransferTimeout(kTimeoutMs);
    // Redirects are followed, but never from https down to http.
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    request.setMaximumRedirectsAllowed(kMaxRedirects);
    request.setHeader(QNetworkRequest::UserAgentHeader, kUserAgent);
    QNetworkReply *reply = m_net->get(request);

    // The body is read as it comes so a huge one can be cut off early
    // instead of being held in full.
    auto body = std::make_shared<QByteArray>();
    auto over = std::make_shared<bool>(false);
    connect(reply, &QNetworkReply::readyRead, this, [reply, body, over, cap] {
        if (*over) return;
        body->append(reply->read(cap + 1 - body->size()));
        if (body->size() > cap) {
            *over = true;
            body->truncate(cap);
            reply->abort();   // emits finished
        }
    });
    connect(reply, &QNetworkReply::finished, this, [reply, body, over, cap, done = std::move(done)] {
        if (!*over) body->append(reply->read(cap - body->size()));
        reply->deleteLater();
        done(reply, *body, *over);
    });
}

void Favicons::nextPage(const std::shared_ptr<Job> &job)
{
    if (job->pages.isEmpty()) {
        // No page answered; the classic location may still.
        job->icons = faviconCandidates({}, job->lastPage);
        nextIcon(job);
        return;
    }
    const QUrl url = job->pages.takeFirst();
    if (!job->lastPage.isValid()) job->lastPage = url;
    get(url, kHtmlCap, [this, job](QNetworkReply *reply, const QByteArray &body, bool) {
        // Any HTTP answer, even an error page, is the site speaking: use its
        // links (an error page may still have some) and its origin. No answer
        // at all (no such host, refused, timed out) means try the next page.
        if (!reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).isValid()) {
            nextPage(job);
            return;
        }
        job->icons = faviconCandidates(body, reply->url());
        nextIcon(job);
    });
}

void Favicons::nextIcon(const std::shared_ptr<Job> &job)
{
    if (job->icons.isEmpty()) {
        fail(job);
        return;
    }
    const QUrl url = job->icons.takeFirst();
    get(url, kIconCap, [this, job](QNetworkReply *reply, const QByteArray &body, bool overCap) {
        if (!overCap && reply->error() == QNetworkReply::NoError) {
            const QImage image = faviconImage(body);
            if (!image.isNull()) {
                succeed(job, image);
                return;
            }
        }
        nextIcon(job);
    });
}

void Favicons::succeed(const std::shared_ptr<Job> &job, const QImage &image)
{
    m_inFlight.remove(job->name);
    // QSaveFile writes a temporary and renames it, so a reader never sees half a PNG.
    QDir().mkpath(m_dir);
    QSaveFile f(pathOf(job->name));
    if (!f.open(QIODevice::WriteOnly) || !image.save(&f, "PNG") || !f.commit()) {
        fail(job);
        return;
    }
    m_have.insert(job->name);
    if (m_failed.remove(job->name)) saveFailed();
    emit ready(job->host);
}

void Favicons::fail(const std::shared_ptr<Job> &job)
{
    m_inFlight.remove(job->name);
    m_failed.insert(job->name, QDateTime::currentDateTimeUtc());
    saveFailed();
}

void Favicons::saveFailed()
{
    // Only failures within the last day matter; older ones are dropped here.
    const QDateTime now = QDateTime::currentDateTimeUtc();
    QJsonObject o;
    for (auto it = m_failed.begin(); it != m_failed.end();) {
        if (it.value().secsTo(now) >= kFailedSecs) {
            it = m_failed.erase(it);
            continue;
        }
        o.insert(it.key(), it.value().toString(Qt::ISODate));
        ++it;
    }
    QDir().mkpath(m_dir);
    QSaveFile f(QDir(m_dir).filePath(QStringLiteral("failed.json")));
    if (f.open(QIODevice::WriteOnly)) {
        f.write(QJsonDocument(o).toJson(QJsonDocument::Indented));
        f.commit();
    }
}
