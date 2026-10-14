#pragma once

#include "core/Item.h"

#include <QFileSystemWatcher>
#include <QList>
#include <QObject>
#include <QPointer>
#include <QThread>
#include <QTimer>

// Windows' own recent list: the .lnk files in %APPDATA%\Microsoft\Windows\Recent,
// newest first, resolved on a worker thread. Shortcuts are read, never
// Resolve()d (that can search the disk or wait on a network share). Targets
// on local drives that no longer exist are dropped; targets on UNC paths and
// mapped network drives are kept unchecked, since asking an offline server
// can hang.
//
// The folder is watched too, so the list follows what the user opens.
// Nothing is read until the first refresh().
class RecentFiles : public QObject
{
    Q_OBJECT

public:
    explicit RecentFiles(QObject *parent = nullptr);
    // Any folder of .lnk files instead of the user's Recent folder (tests).
    explicit RecentFiles(const QString &folder, QObject *parent = nullptr);
    ~RecentFiles() override;

    void refresh();                   // async; returns at once
    QList<Item> items() const;        // newest first, Folder/File items, at most 200;
                                      // data "when" (QDateTime, local): the shortcut's last-modified
                                      // time, which is when the target was last opened

signals:
    void changed();                   // on this object's thread, after a refresh that found something different

private:
    void finished(const QList<Item> &items);

    QString m_folder;
    QList<Item> m_items;
    bool m_loaded = false;
    bool m_again = false;             // a refresh came in while one was running
    QPointer<QThread> m_worker;
    QFileSystemWatcher m_watcher;
    QTimer m_settle;
};
