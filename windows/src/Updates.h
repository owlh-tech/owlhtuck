#pragma once

#include <QObject>
#include <QPointer>
#include <QString>

class QNetworkAccessManager;
class QNetworkReply;

// Check for updates (About, at the top of General in the settings):
// asks GitHub for the releases, only when check() is called, which only
// its button does. Nothing
// is sent otherwise, not at start and not on a timer. What the answer means
// is UpdateCheck.h's.
//
// state: "idle" (not asked), "checking", "current" (no newer Windows
// release), "newer" (latest and url say which), "failed" (error says why).
class Updates : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString state READ state NOTIFY changed)
    Q_PROPERTY(QString latest READ latest NOTIFY changed)
    Q_PROPERTY(QString url READ url NOTIFY changed)
    Q_PROPERTY(QString error READ error NOTIFY changed)

public:
    explicit Updates(QString current, QObject *parent = nullptr);

    QString state() const { return m_state; }
    QString latest() const { return m_latest; }
    QString url() const { return m_url; }
    QString error() const { return m_error; }

    Q_INVOKABLE void check();

signals:
    void changed();

private:
    void finished(QNetworkReply *reply);
    void set(const QString &state, const QString &latest = {}, const QString &url = {}, const QString &error = {});

    QString m_current;
    QString m_state = QStringLiteral("idle");
    QString m_latest, m_url, m_error;
    QNetworkAccessManager *m_net = nullptr;
    QPointer<QNetworkReply> m_reply;
};
