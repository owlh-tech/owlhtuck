#pragma once

#include <QByteArray>
#include <QObject>
#include <QSet>
#include <QString>

class QNetworkAccessManager;

// The <title> of a web page, for naming a pinned site: "Pull requests ·
// owlhtuck" rather than "github.com/oliwer/owlhtuck/pulls". Asked only when a
// site is pinned (and, once, for sites pinned before Pocket did this), never
// while typing.
//
// One GET of the page itself (redirects followed, never from https down to
// http, a few seconds' timeout, a capped body). Only a successful HTML answer
// gives a title; a page without one, an error page or something that is not
// HTML gives "". All on Qt's async network machinery: nothing blocks.
class PageTitles : public QObject
{
    Q_OBJECT
public:
    explicit PageTitles(QObject *parent = nullptr);

    // Async; does nothing while the same address is already being asked.
    void fetch(const QString &url);

signals:
    // answered: the site gave an HTTP answer (so asking again would give the
    // same); false when it could not be reached at all.
    void done(const QString &url, const QString &title, bool answered);

private:
    QNetworkAccessManager *m_net = nullptr;
    QSet<QString> m_inFlight;
};

// The pure part, exposed for tests: the page's title, its character
// references decoded and its white space collapsed, at most 200 characters.
// The text is decoded by the charset in contentType ("text/html;
// charset=...") or else the page's own <meta charset>, UTF-8 by default.
// "" when there is no title.
QString pageTitle(const QByteArray &html, const QByteArray &contentType = {});
