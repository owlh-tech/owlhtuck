#pragma once

#include <QFileSystemWatcher>
#include <QHash>
#include <QObject>
#include <QSet>
#include <QVariant>

// State files under %LOCALAPPDATA%\tuck-win, JSON, written atomically
// (temp file + MoveFileExW with MOVEFILE_REPLACE_EXISTING). A file that
// fails to parse is kept next to it as <name>.bad before anything overwrites
// it. Files can be watched: an edit from outside (the settings file opened
// from the tray) is reported; our own writes are not.
class Store : public QObject
{
    Q_OBJECT
public:
    explicit Store(QObject *parent = nullptr);

    QString dir() const { return m_dir; }
    QString path(const QString &name) const;
    // The parsed JSON, or an invalid QVariant when missing or unreadable.
    QVariant read(const QString &name);
    bool write(const QString &name, const QVariant &value);
    void remove(const QString &name);
    void watch(const QString &name);

signals:
    void changed(const QString &name);

private:
    void onChanged();

    QString m_dir;
    QHash<QString, QByteArray> m_last;   // what we last read or wrote, per name
    QSet<QString> m_watched;
    QFileSystemWatcher m_watcher;
};
