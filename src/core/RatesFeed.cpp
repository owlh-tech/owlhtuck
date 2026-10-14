#include "RatesFeed.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QSaveFile>
#include <QTimeZone>

namespace {

const QString kEcbUrl = QStringLiteral("https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml");
constexpr qint64 kRetrySecs = 3600;
constexpr int kTimeoutMs = 30000;

} // namespace

RatesFeed::RatesFeed(const QString &cachePath, QObject *parent)
    : QObject(parent), m_path(cachePath), m_source(kEcbUrl)
{
    QFile f(m_path);
    if (f.open(QIODevice::ReadOnly)) {
        if (auto r = ratesFromJson(f.readAll())) m_rates = *r;
    }
}

void RatesFeed::refreshIfStale(const QDateTime &now)
{
    if (m_reply || !ratesStale(m_rates, m_lastAttempt, now)) return;
    m_lastAttempt = now;
    if (!m_net) m_net = new QNetworkAccessManager(this);
    QNetworkRequest request(m_source);
    request.setTransferTimeout(kTimeoutMs);
    m_reply = m_net->get(request);
    connect(m_reply, &QNetworkReply::finished, this, &RatesFeed::finished);
}

void RatesFeed::finished()
{
    QNetworkReply *reply = m_reply.data();
    m_reply.clear();
    if (!reply) return;
    reply->deleteLater();
    if (reply->error() != QNetworkReply::NoError) return;
    auto r = parseEcbXml(reply->readAll());
    // Keep what we have over an error page, and never step back to older
    // rates (a stale CDN copy).
    if (!r || (m_rates.date.isValid() && r->date < m_rates.date)) return;
    if (r->date == m_rates.date && r->perEur == m_rates.perEur) return;
    m_rates = *r;

    // QSaveFile writes a temporary and renames it, so a crash or a full disk
    // leaves the old cache rather than half a file.
    QDir().mkpath(QFileInfo(m_path).absolutePath());
    QSaveFile f(m_path);
    if (f.open(QIODevice::WriteOnly)) {
        f.write(ratesToJson(m_rates));
        f.commit();
    }
    emit changed();
}

QByteArray ratesToJson(const Rates &rates)
{
    QJsonObject perEur;
    for (auto it = rates.perEur.cbegin(); it != rates.perEur.cend(); ++it) perEur.insert(it.key(), it.value());
    QJsonObject o;
    o.insert(QStringLiteral("date"), rates.date.toString(Qt::ISODate));
    o.insert(QStringLiteral("source"), QStringLiteral("ECB"));
    o.insert(QStringLiteral("rates"), perEur);
    return QJsonDocument(o).toJson(QJsonDocument::Indented);
}

std::optional<Rates> ratesFromJson(const QByteArray &json)
{
    QJsonParseError err;
    QJsonDocument doc = QJsonDocument::fromJson(json, &err);
    if (err.error != QJsonParseError::NoError || !doc.isObject()) return std::nullopt;
    QJsonObject o = doc.object();
    Rates r;
    r.date = QDate::fromString(o.value(QStringLiteral("date")).toString(), Qt::ISODate);
    const QJsonObject perEur = o.value(QStringLiteral("rates")).toObject();
    for (auto it = perEur.begin(); it != perEur.end(); ++it) {
        double v = it.value().toDouble();
        if (it.value().isDouble() && v > 0) r.perEur.insert(it.key(), v);
    }
    if (!r.date.isValid() || r.perEur.isEmpty()) return std::nullopt;
    return r;
}

QDate latestEcbDate(const QDateTime &now)
{
    // The ECB publishes around 16:00 Frankfurt time on working days.
    QTimeZone frankfurt(QByteArrayLiteral("Europe/Berlin"));
    if (!frankfurt.isValid()) frankfurt = QTimeZone::fromSecondsAheadOfUtc(3600);
    QDateTime t = now.toTimeZone(frankfurt);
    auto working = [](const QDate &d) { return d.dayOfWeek() <= 5; };
    QDate d = t.date();
    if (!working(d) || t.time() < QTime(16, 0)) d = d.addDays(-1);
    while (!working(d)) d = d.addDays(-1);
    return d;
}

bool ratesStale(const Rates &cached, const QDateTime &lastAttempt, const QDateTime &now)
{
    if (lastAttempt.isValid()) {
        qint64 since = lastAttempt.secsTo(now);
        if (since >= 0 && since < kRetrySecs) return false;
    }
    if (!cached.date.isValid() || cached.perEur.isEmpty()) return true;
    return cached.date < latestEcbDate(now);
}
