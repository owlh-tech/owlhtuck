#pragma once

#include <QDateTime>
#include <QHash>
#include <QImage>
#include <QList>
#include <QObject>
#include <QSet>
#include <QString>
#include <QUrl>

#include <functional>
#include <memory>

class QNetworkAccessManager;
class QNetworkReply;

// Site icons for Url items, fetched from the site itself and cached as PNG
// files (one per host) in a folder in the state dir. Fetched only when asked
// (Pocket asks when a URL is pinned or opened), never while typing, so
// typing an address sends nothing anywhere.
//
// How: GET https://<host>/ (redirects followed, a few seconds' timeout, a
// capped body), take the best <link rel="icon" | "shortcut icon" |
// "apple-touch-icon"> (largest declared size, PNG/ICO over SVG), resolve it
// against the final URL and fetch it; failing that, /favicon.ico. Decoded
// with QImage, scaled to 64 x 64 (keeping aspect, centered), saved as
// <host>.png. A failure is remembered for a day so a dead site is not asked
// again on every open. All on Qt's async network machinery: nothing blocks.
//
// Hosts are what a Url item's data "host" holds ("github.com",
// "localhost:3000"); a leading "www." and letter case make no difference.
// Local hosts (localhost, IP addresses) are asked over http, the rest over
// https. ready() carries the host in that normalized form (lower case, no
// "www.").
class Favicons : public QObject
{
    Q_OBJECT
public:
    explicit Favicons(const QString &dir, QObject *parent = nullptr);

    // "file:///.../<host>.png" when cached, else "glyph:E774" (a globe).
    QString iconFor(const QString &host) const;
    bool has(const QString &host) const;
    // Async; does nothing when cached, already in flight, or failed within the last day.
    void fetch(const QString &host);

signals:
    void ready(const QString &host);

private:
    struct Job;
    using Done = std::function<void(QNetworkReply *reply, const QByteArray &body, bool overCap)>;
    void get(const QUrl &url, qint64 cap, Done done);
    void nextPage(const std::shared_ptr<Job> &job);
    void nextIcon(const std::shared_ptr<Job> &job);
    void succeed(const std::shared_ptr<Job> &job, const QImage &image);
    void fail(const std::shared_ptr<Job> &job);
    QString pathOf(const QString &name) const;
    void saveFailed();

    QString m_dir;
    QNetworkAccessManager *m_net = nullptr;
    QSet<QString> m_have;                  // file names (no ".png") cached on disk
    QSet<QString> m_inFlight;
    QHash<QString, QDateTime> m_failed;    // file name -> when it last failed
};

// The pure parts, exposed for tests.

// The icons a page links to, best first, resolved against the page's final
// URL (or its <base href>), followed by /favicon.ico at the page's origin.
// Best: PNG and ICO before SVG, then the largest declared size.
QList<QUrl> faviconCandidates(const QByteArray &html, const QUrl &pageUrl);

// An icon file (PNG, ICO with its largest frame, anything QImage reads)
// fitted into 64 x 64, centered on transparency. Null when it does not decode.
QImage faviconImage(const QByteArray &data);

// The cache file name for a host, without ".png": lower case, punycode, no
// "www.", only [a-z0-9.-_] (a port's ':' becomes '_'). Empty when unusable.
QString faviconFileName(const QString &host);
