#include "PageTitles.h"

#include <QHash>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QRegularExpression>
#include <QStringDecoder>
#include <QUrl>

#include <memory>

namespace {

constexpr int kTimeoutMs = 6000;            // without a byte for this long, give up
constexpr int kMaxRedirects = 5;
constexpr qint64 kHtmlCap = 512 * 1024;     // the <title> is in the <head>, near the top
constexpr int kMaxTitle = 200;
const QByteArray kUserAgent = QByteArrayLiteral("Mozilla/5.0 (Windows NT 10.0; Win64; x64) Pocket/0.1 (page title)");

// &amp; &lt; &#39; &#x2014; ... The named ones a title is likely to hold;
// an unknown one stays as it is.
QString decodeEntities(const QString &s)
{
    static const QHash<QString, QString> named = {
        { QStringLiteral("amp"), QStringLiteral("&") },
        { QStringLiteral("lt"), QStringLiteral("<") },
        { QStringLiteral("gt"), QStringLiteral(">") },
        { QStringLiteral("quot"), QStringLiteral("\"") },
        { QStringLiteral("apos"), QStringLiteral("'") },
        { QStringLiteral("nbsp"), QStringLiteral(" ") },
        { QStringLiteral("middot"), QString(QChar(0x00B7)) },
        { QStringLiteral("ndash"), QString(QChar(0x2013)) },
        { QStringLiteral("mdash"), QString(QChar(0x2014)) },
        { QStringLiteral("hellip"), QString(QChar(0x2026)) },
        { QStringLiteral("raquo"), QString(QChar(0x00BB)) },
        { QStringLiteral("laquo"), QString(QChar(0x00AB)) },
        { QStringLiteral("bull"), QString(QChar(0x2022)) },
        { QStringLiteral("copy"), QString(QChar(0x00A9)) },
        { QStringLiteral("reg"), QString(QChar(0x00AE)) },
        { QStringLiteral("trade"), QString(QChar(0x2122)) },
        { QStringLiteral("lsquo"), QString(QChar(0x2018)) },
        { QStringLiteral("rsquo"), QString(QChar(0x2019)) },
        { QStringLiteral("ldquo"), QString(QChar(0x201C)) },
        { QStringLiteral("rdquo"), QString(QChar(0x201D)) },
    };
    static const QRegularExpression ref(QStringLiteral("&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{2,8});"));
    QString out;
    qsizetype last = 0;
    auto it = ref.globalMatch(s);
    while (it.hasNext()) {
        const QRegularExpressionMatch m = it.next();
        out += QStringView(s).mid(last, m.capturedStart() - last);
        last = m.capturedEnd();
        const QString body = m.captured(1);
        if (body.startsWith(u'#')) {
            bool ok = false;
            const bool hex = body.size() > 1 && body.at(1).toLower() == u'x';
            const uint cp = hex ? body.mid(2).toUInt(&ok, 16) : body.mid(1).toUInt(&ok, 10);
            if (ok && cp > 0 && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF)) {
                const char32_t c = cp;
                out += QString::fromUcs4(&c, 1);
            } else {
                out += m.captured(0);
            }
        } else {
            const auto f = named.constFind(body.toLower());
            out += f != named.constEnd() ? *f : m.captured(0);
        }
    }
    out += QStringView(s).mid(last);
    return out;
}

QStringDecoder decoderFor(const QByteArray &html, const QByteArray &contentType)
{
    static const QRegularExpression charset(QStringLiteral("charset\\s*=\\s*[\"']?([A-Za-z0-9_.:-]+)"),
                                            QRegularExpression::CaseInsensitiveOption);
    const QRegularExpressionMatch m = charset.match(QString::fromLatin1(contentType));
    if (m.hasMatch()) {
        QStringDecoder d(m.captured(1).toLatin1().constData());
        if (d.isValid()) return d;
    }
    QStringDecoder d = QStringDecoder::decoderForHtml(html);
    if (d.isValid()) return d;
    return QStringDecoder(QStringDecoder::Utf8);
}

} // namespace

QString pageTitle(const QByteArray &html, const QByteArray &contentType)
{
    QStringDecoder decoder = decoderFor(html, contentType);
    const QString text = decoder.decode(html);
    static const QRegularExpression title(QStringLiteral("<title(?:\\s[^>]*)?>(.*?)</title\\s*>"),
                                          QRegularExpression::CaseInsensitiveOption
                                              | QRegularExpression::DotMatchesEverythingOption);
    const QRegularExpressionMatch m = title.match(text);
    if (!m.hasMatch()) return {};
    QString t = decodeEntities(m.captured(1)).simplified();
    if (t.size() > kMaxTitle) t = t.left(kMaxTitle - 1).trimmed() + QChar(0x2026);
    return t;
}

PageTitles::PageTitles(QObject *parent) : QObject(parent) {}

void PageTitles::fetch(const QString &url)
{
    const QUrl u(url);
    if (!u.isValid() || (u.scheme() != u"http" && u.scheme() != u"https")) {
        emit done(url, QString(), true);
        return;
    }
    if (m_inFlight.contains(url)) return;
    m_inFlight.insert(url);
    if (!m_net) m_net = new QNetworkAccessManager(this);

    QNetworkRequest request(u);
    request.setTransferTimeout(kTimeoutMs);
    // Redirects are followed, but never from https down to http.
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);
    request.setMaximumRedirectsAllowed(kMaxRedirects);
    request.setHeader(QNetworkRequest::UserAgentHeader, kUserAgent);
    QNetworkReply *reply = m_net->get(request);

    // The body is read as it comes so a huge page is cut off early.
    auto body = std::make_shared<QByteArray>();
    auto over = std::make_shared<bool>(false);
    connect(reply, &QNetworkReply::readyRead, this, [reply, body, over] {
        if (*over) return;
        body->append(reply->read(kHtmlCap + 1 - body->size()));
        if (body->size() > kHtmlCap) {
            *over = true;
            body->truncate(kHtmlCap);
            reply->abort();   // emits finished
        }
    });
    connect(reply, &QNetworkReply::finished, this, [this, reply, body, over, url] {
        if (!*over) body->append(reply->read(kHtmlCap - body->size()));
        reply->deleteLater();
        m_inFlight.remove(url);
        const QVariant status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute);
        if (!status.isValid()) {
            emit done(url, QString(), false);
            return;
        }
        const int code = status.toInt();
        const QByteArray type = reply->header(QNetworkRequest::ContentTypeHeader).toByteArray();
        // A body cut off at the cap still has its <head>.
        const bool html = type.isEmpty() || type.contains("html");
        const QString t = code >= 200 && code < 300 && html ? pageTitle(*body, type) : QString();
        emit done(url, t, true);
    });
}
