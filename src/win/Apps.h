#pragma once

#include "core/Item.h"

#include <QList>
#include <QObject>
#include <QSet>
#include <QStringList>

class QFileSystemWatcher;
class QThread;
class QTimer;

// Everything in shell:AppsFolder, the list the Start menu's "All" page shows:
// classic shortcuts and packaged (Store/MSIX) apps alike. Enumerated on a
// worker thread; the list is swapped in on the UI thread and changed() says
// so.
//
// Left out, because they clutter an app search without being apps:
// uninstallers ("Uninstall X", unins000.exe, msiexec), shortcuts to web pages
// (http/https targets and .url files) and to documents (help files, manuals,
// readmes and release notes: .chm .htm .html .pdf .txt .rtf .md .xps). A
// shortcut to a folder stays: it is something the user put in the Start menu
// to get to.
//
// Items: kind App, key "app:<parsing name>", title the display name, target
// the parsing name (an AppUserModelID for packaged apps and most classic
// ones, else a known-folder path such as "{6D809377-...}\VideoLAN\VLC\vlc.exe"),
// icon "image://pocket-appicon/<parsing name, percent-encoded>". keywords hold the
// description where the shell has one and the program's file name ("taskmgr"
// for Task Manager, whatever the display language). data: "packaged" (bool),
// and for classic shortcuts "path" (the target's file system path, when it
// has one).
//
// Refreshes on its own when a Start menu Programs folder (the user's or
// everyone's) changes, or a package is added or removed, debounced.
class Apps : public QObject
{
    Q_OBJECT

public:
    explicit Apps(QObject *parent = nullptr);
    ~Apps() override;

    void refresh();                   // async
    QList<Item> items() const { return m_items; }
    bool loaded() const { return m_loaded; }

    // The enumeration itself, blocking, on whatever thread calls it (COM is
    // set up for the call if the thread has none). What refresh() runs on its
    // worker; public for tests.
    static QList<Item> enumerate();

    // Whether a shortcut is clutter rather than an app (see above).
    static bool isClutter(const QString &title, const QString &target);

signals:
    void changed();

private:
    void start();
    void finished();
    void watch();
    void packagesMaybeChanged();

    QList<Item> m_items;
    bool m_loaded = false;
    QThread *m_worker = nullptr;
    bool m_again = false;
    QList<Item> m_result;             // written by the worker, read after it finishes
    QFileSystemWatcher *m_watcher = nullptr;
    QTimer *m_debounce = nullptr;
    QTimer *m_packagesDebounce = nullptr;
    QString m_packagesDir;
    QSet<QString> m_packages;
};
