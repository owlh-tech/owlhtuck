#include "Updates.h"
#include "UpdateCheck.h"

#include <QJsonDocument>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QUrl>

namespace {
// Public, so no token. Enough to reach back past a run of macOS-only tags.
const char *const kReleases = "https://api.github.com/repos/owlh-tech/owlhtuck/releases?per_page=50";
}

Updates::Updates(QString current, QObject *parent)
    : QObject(parent), m_current(std::move(current))
{
}

void Updates::check()
{
    if (m_reply) return;   // one at a time; a second press waits for the first
    if (!m_net) m_net = new QNetworkAccessManager(this);
    QNetworkRequest req{ QUrl(QString::fromLatin1(kReleases)) };
    req.setRawHeader("Accept", "application/vnd.github+json");
    req.setRawHeader("X-GitHub-Api-Version", "2022-11-28");
    req.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("OwlhTuck/") + m_current);
    req.setTransferTimeout(15000);
    set(QStringLiteral("checking"));
    m_reply = m_net->get(req);
    QNetworkReply *r = m_reply;
    connect(r, &QNetworkReply::finished, this, [this, r] { finished(r); });
}

void Updates::finished(QNetworkReply *reply)
{
    reply->deleteLater();
    m_reply = nullptr;
    if (reply->error() != QNetworkReply::NoError) {
        qInfo().noquote() << "[updates] could not check:" << reply->errorString();
        const int http = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
        set(QStringLiteral("failed"), {}, {},
            http ? QStringLiteral("GitHub answered %1").arg(http) : QStringLiteral("No connection to GitHub"));
        return;
    }
    QJsonParseError pe{};
    const QJsonDocument doc = QJsonDocument::fromJson(reply->readAll(), &pe);
    if (pe.error != QJsonParseError::NoError || !doc.isArray()) {
        qInfo() << "[updates] could not read GitHub's answer";
        set(QStringLiteral("failed"), {}, {}, QStringLiteral("GitHub's answer could not be read"));
        return;
    }
    const auto newest = UpdateCheck::newestWindows(doc.array());
    if (!newest) {
        qInfo() << "[updates] no release with a Windows installer";
        set(QStringLiteral("failed"), {}, {}, QStringLiteral("No release with a Windows installer"));
        return;
    }
    const bool newer = UpdateCheck::compare(newest->version, m_current) > 0;
    qInfo().noquote() << "[updates] running" << m_current << "newest for Windows" << newest->version;
    set(newer ? QStringLiteral("newer") : QStringLiteral("current"), newest->version, newest->url);
}

void Updates::set(const QString &state, const QString &latest, const QString &url, const QString &error)
{
    m_state = state;
    m_latest = latest;
    m_url = url;
    m_error = error;
    emit changed();
}
