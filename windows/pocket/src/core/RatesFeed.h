#pragma once

#include "core/Currency.h"

#include <QDateTime>
#include <QObject>
#include <QPointer>
#include <QUrl>

class QNetworkAccessManager;
class QNetworkReply;

// The ECB's daily rates, cached in rates.json so conversions work offline and
// from the first keystroke. The cache is read in the constructor (it is
// small, and needed before the first query); fetching uses Qt's async
// network machinery and never blocks.
class RatesFeed : public QObject
{
    Q_OBJECT

public:
    explicit RatesFeed(const QString &cachePath, QObject *parent = nullptr);

    const Rates &rates() const { return m_rates; }   // empty until loaded

    // Fetches when the ECB should have newer rates than the cache holds and
    // nothing was tried in the last hour (see ratesStale). Call it whenever
    // Pocket opens; it is cheap when there is nothing to do.
    void refreshIfStale(const QDateTime &now = QDateTime::currentDateTime());

    bool busy() const { return !m_reply.isNull(); }      // a fetch is in flight
    void setSource(const QUrl &url) { m_source = url; }  // tests point it at a file:// fixture

signals:
    void changed();

private:
    void finished();

    QString m_path;
    Rates m_rates;
    QUrl m_source;
    QDateTime m_lastAttempt;
    QNetworkAccessManager *m_net = nullptr;
    QPointer<QNetworkReply> m_reply;
};

// rates.json: {"date": "2026-10-13", "source": "ECB", "rates": {"USD": 1.1, ...}}
QByteArray ratesToJson(const Rates &rates);
std::optional<Rates> ratesFromJson(const QByteArray &json);

// The date of the newest rates the ECB has published by `now`: today on a
// working day from 16:00 Frankfurt time, else the working day before. ECB
// holidays are not known here; on those the hourly throttle keeps the
// retries cheap.
QDate latestEcbDate(const QDateTime &now);

// Whether to fetch: nothing cached, or the cache is older than
// latestEcbDate(now); either way not again within an hour of the last
// attempt, failed or not.
bool ratesStale(const Rates &cached, const QDateTime &lastAttempt, const QDateTime &now);
