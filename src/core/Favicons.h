#pragma once

#include <QHash>
#include <QObject>
#include <QSet>
#include <QString>

class QNetworkAccessManager;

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
    // The implementation adds what it needs.
    QString m_dir;
    QNetworkAccessManager *m_net = nullptr;
};
