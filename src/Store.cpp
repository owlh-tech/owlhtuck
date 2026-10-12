#include "Store.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <io.h>
#include <windows.h>

Store::Store(QObject *parent) : QObject(parent)
{
    m_dir = QDir::fromNativeSeparators(qEnvironmentVariable("LOCALAPPDATA")) + "/tuck-win";
    QDir().mkpath(m_dir);
    // The file itself catches edits in place; the directory catches an editor
    // that saves by replacing the file (which drops the file watch).
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, &Store::onChanged);
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, &Store::onChanged);
}

QString Store::path(const QString &name) const { return m_dir + "/" + name; }

QVariant Store::read(const QString &name)
{
    QFile f(path(name));
    if (!f.open(QIODevice::ReadOnly)) return {};
    QByteArray bytes = f.readAll();
    f.close();
    m_last.insert(name, bytes);
    QJsonParseError err{};
    QJsonDocument doc = QJsonDocument::fromJson(bytes, &err);
    if (err.error != QJsonParseError::NoError) {
        QFile::remove(path(name + ".bad"));
        QFile::copy(path(name), path(name + ".bad"));
        qWarning("[store] %s does not parse (%s); kept as %s.bad", qPrintable(name),
                 qPrintable(err.errorString()), qPrintable(name));
        return {};
    }
    return doc.toVariant();
}

bool Store::write(const QString &name, const QVariant &value)
{
    QJsonDocument doc = QJsonDocument::fromVariant(value);
    if (doc.isNull()) { qWarning("[store] %s: not a JSON object or array", qPrintable(name)); return false; }
    QByteArray bytes = doc.toJson(QJsonDocument::Indented);
    if (m_last.value(name) == bytes) return true;
    QString tmp = path(name + ".tmp");
    QFile f(tmp);
    if (!f.open(QIODevice::WriteOnly | QIODevice::Truncate)) return false;
    bool whole = f.write(bytes) == bytes.size() && f.flush();
    FlushFileBuffers(HANDLE(_get_osfhandle(f.handle())));
    f.close();
    // A short write (a full disk) never replaces the good file, and only a
    // write that landed counts as what the file now holds.
    if (!whole || !MoveFileExW(reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(tmp).utf16()),
                               reinterpret_cast<LPCWSTR>(QDir::toNativeSeparators(path(name)).utf16()),
                               MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
        QFile::remove(tmp);
        qWarning("[store] could not write %s", qPrintable(name));
        return false;
    }
    m_last.insert(name, bytes);
    return true;
}

void Store::remove(const QString &name)
{
    QFile::remove(path(name));
    m_last.remove(name);
}

void Store::watch(const QString &name)
{
    m_watched.insert(name);
    if (!m_watcher.directories().contains(m_dir)) m_watcher.addPath(m_dir);
    if (QFile::exists(path(name))) m_watcher.addPath(path(name));
}

void Store::onChanged()
{
    for (const QString &name : std::as_const(m_watched)) {
        if (!m_watcher.files().contains(path(name)) && QFile::exists(path(name))) m_watcher.addPath(path(name));
        QFile f(path(name));
        if (!f.open(QIODevice::ReadOnly)) continue;
        QByteArray bytes = f.readAll();
        if (bytes.isEmpty() || bytes == m_last.value(name)) continue;
        emit changed(name);
    }
}
