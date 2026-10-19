#pragma once

#include <QFileSystemWatcher>
#include <QJsonObject>
#include <QObject>
#include <QTimer>

// settings.json (%APPDATA%\pocket\settings.json for the app). Read at start
// and again whenever the file changes. A missing file, broken JSON or a value
// of the wrong type falls back to the default for that key; nothing here
// ever fails.
class Settings : public QObject
{
    Q_OBJECT

public:
    explicit Settings(const QString &path, QObject *parent = nullptr);

    QString path() const { return m_path; }
    QString hotkey() const;         // "ctrl+shift+space"
    QString homeCurrency() const;   // "SEK": three letters, upper case
    QString webSearch() const;      // a URL template with %s
    int recentCount() const;        // 5, kept within 0..20
    bool autostart() const;         // false

    // Writes one key, keeping everything else in the file as it was.
    void setValue(const QString &key, const QJsonValue &value);

signals:
    void changed();

private:
    void load();
    void watch();

    QString m_path;
    QJsonObject m_o;
    QFileSystemWatcher m_watcher;
    QTimer m_settle;
};
