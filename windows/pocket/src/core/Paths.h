#pragma once

#include "core/Item.h"

#include <QList>
#include <QString>
#include <QStringList>
#include <optional>

// Path browsing: typing a path lists that folder, filtered by whatever
// follows the last separator. Pure Qt (QDir / QFileInfo / QDirListing), no
// Win32, so it is unit tested on its own.

// folder: absolute, native separators, always ending in '\' ("C:\", "C:\Users\",
// "\\server\share\dir\"). filter: the text after the last separator, maybe empty.
struct PathQuery
{
    QString folder;
    QString filter;
};

// Accepted forms, with '\' or '/' as the separator anywhere:
//   C:\  C:\Users\o  C:  (a drive letter alone means its root)
//   ~  ~\  ~\Doc     (the home folder)
//   \\server\share  \\server\share\dir\x
// Leading spaces and surrounding double quotes (a pasted "C:\Program Files\")
// are ignored. "." and ".." segments before the filter are resolved.
// Returns nullopt for anything else ("hello", "c++", "1/2", "/", "C:foo",
// "\\server" without a share) and for a local folder part that does not
// exist, so the box falls back to a normal search. A UNC folder is not
// checked: an offline server would block the keystroke for seconds.
std::optional<PathQuery> parsePathQuery(const QString &query, const QString &home);

// "~\Documents" for a path under home (compared case-insensitively), "~" for
// home itself, else the path with native separators. A trailing '\' is kept.
QString displayPath(const QString &absolute, const QString &home);

// What Backspace right after a trailing separator turns the query into: the
// same string up one level, keeping the user's own form ("~\Documents\" ->
// "~\", "C:/Users/" -> "C:/"). Roots stay where they are: "C:\", "~\" and
// "\\server\share\". Without a trailing separator the filter is dropped
// ("C:\Users\me" -> "C:\Users\"). Anything that is not a path comes back as is.
QString parentQuery(const QString &query);

// The folder's entries matching q.filter (case-insensitive): folders first,
// then files; within each, names starting with the filter, then names
// containing it, then by name in natural order ("file2" before "file10").
// Hidden entries and "." / ".." are left out. At most `limit` items.
QList<Item> listFolder(const PathQuery &q, const QString &home, int limit = 200);

// ["~", "Documents", "Coding"]; ["C:", "Users"]; ["\\server\share", "dir"].
QStringList breadcrumb(const QString &folder, const QString &home);

// The Item for a file or folder, as listFolder and Recent make them:
// key "path:<absolute>", title the name, subtitle displayPath of the folder
// it is in, icon "image://pocket-fileicon/<absolute, percent-encoded>", target the
// absolute path (native separators, no trailing '\' except for a drive root).
Item pathItem(const QString &absolute, bool isFolder, const QString &home);
