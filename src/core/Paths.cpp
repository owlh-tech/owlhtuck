#include "Paths.h"

#include <QCollator>
#include <QDir>
#include <QDirListing>
#include <QFileInfo>
#include <QUrl>
#include <algorithm>

namespace {

const QChar kSep = QLatin1Char('\\');

bool isSep(QChar c) { return c == QLatin1Char('\\') || c == QLatin1Char('/'); }

bool isDriveLetter(QChar c)
{
    return (c >= QLatin1Char('a') && c <= QLatin1Char('z')) || (c >= QLatin1Char('A') && c <= QLatin1Char('Z'));
}

// Home with native separators and no trailing '\'. A drive root as home would
// turn the whole drive into "~", so that counts as no home at all.
QString homeBase(const QString &home)
{
    QString h = QDir::toNativeSeparators(QDir::cleanPath(home));
    while (h.endsWith(kSep)) h.chop(1);
    return h.size() <= 2 ? QString() : h;
}

// The part of a native-separator path that ".." cannot climb out of, with
// its trailing '\': "C:\", "\\server\share\", or empty when it has none.
QString rootOf(const QString &p)
{
    if (p.size() >= 3 && isDriveLetter(p[0]) && p[1] == QLatin1Char(':') && p[2] == kSep) return p.left(3);
    if (p.startsWith(QStringLiteral("\\\\"))) {
        int s1 = p.indexOf(kSep, 2);
        if (s1 <= 2) return {};
        int s2 = p.indexOf(kSep, s1 + 1);
        if (s2 == s1 + 1) return {};
        return s2 < 0 ? p + kSep : p.left(s2 + 1);
    }
    return {};
}

} // namespace

std::optional<PathQuery> parsePathQuery(const QString &query, const QString &home)
{
    QString q = query;
    while (!q.isEmpty() && q.front().isSpace()) q.remove(0, 1);
    // A path pasted from Explorer's "Copy as path" comes in quotes.
    if (q.startsWith(QLatin1Char('"'))) {
        q.remove(0, 1);
        if (q.endsWith(QLatin1Char('"'))) q.chop(1);
    }
    q.replace(QLatin1Char('/'), kSep);

    QString root, rest;
    bool unc = false;
    if (q == QStringLiteral("~") || q.startsWith(QStringLiteral("~\\"))) {
        QString h = homeBase(home);
        if (h.isEmpty()) return std::nullopt;
        root = h + kSep;
        rest = q.mid(2);
    } else if (q.size() >= 2 && isDriveLetter(q[0]) && q[1] == QLatin1Char(':')) {
        // "C:" alone lists the root as if the '\' were already typed, so the
        // listing shows up one keystroke earlier. "C:foo" (relative to the
        // drive's current folder) means nothing here.
        if (q.size() > 2 && q[2] != kSep) return std::nullopt;
        root = QString(q[0].toUpper()) + QStringLiteral(":\\");
        rest = q.mid(3);
    } else if (q.startsWith(QStringLiteral("\\\\"))) {
        // Shares can't be listed without Win32 (NetShareEnum), so a server
        // alone is not a path; a share is the shallowest folder.
        int s1 = q.indexOf(kSep, 2);
        if (s1 <= 2) return std::nullopt;
        int s2 = q.indexOf(kSep, s1 + 1);
        QString share = s2 < 0 ? q.mid(s1 + 1) : q.mid(s1 + 1, s2 - s1 - 1);
        if (share.isEmpty()) return std::nullopt;
        root = q.left(s1 + 1) + share + kSep;
        rest = s2 < 0 ? QString() : q.mid(s2 + 1);
        unc = true;
    } else {
        return std::nullopt;
    }

    int cut = rest.lastIndexOf(kSep);
    QString filter = rest.mid(cut + 1);
    QStringList segs;
    if (cut >= 0) {
        for (const QString &s : rest.left(cut).split(kSep, Qt::SkipEmptyParts)) {
            if (s == QStringLiteral(".")) continue;
            if (s == QStringLiteral("..")) {
                if (!segs.isEmpty()) segs.removeLast();
                continue;
            }
            segs << s;
        }
    }
    QString folder = root + segs.join(kSep);
    if (!segs.isEmpty()) folder += kSep;
    if (!unc && !QFileInfo(folder).isDir()) return std::nullopt;
    return PathQuery{ folder, filter };
}

QString displayPath(const QString &absolute, const QString &home)
{
    const QString a = QDir::toNativeSeparators(absolute);
    const QString h = homeBase(home);
    if (!h.isEmpty() && a.startsWith(h, Qt::CaseInsensitive)) {
        if (a.size() == h.size()) return QStringLiteral("~");
        if (a[h.size()] == kSep) return QLatin1Char('~') + a.mid(h.size());
    }
    return a;
}

QString parentQuery(const QString &query)
{
    if (query.isEmpty()) return query;
    QString body = query;
    const bool trailing = isSep(body.back());
    if (trailing) body.chop(1);

    // Where it can't go higher. Without the home folder's real path, "~\"
    // is a root as well: going above it would mean swapping the user's "~"
    // for a path they never typed.
    QString norm = body;
    norm.replace(QLatin1Char('/'), kSep);
    const bool drive = norm.size() == 2 && isDriveLetter(norm[0]) && norm[1] == QLatin1Char(':');
    const bool share = norm.startsWith(QStringLiteral("\\\\")) && norm.indexOf(kSep, 2) > 2
                       && norm.indexOf(kSep, norm.indexOf(kSep, 2) + 1) < 0;
    if (drive || share || norm == QStringLiteral("~")) return query;

    // Only path-looking queries are trimmed; "a\b" or "1/2" is left alone.
    if (rootOf(norm).isEmpty() && !norm.startsWith(QStringLiteral("~\\"))) return query;
    const int i = norm.lastIndexOf(kSep);
    return trailing ? body.left(i + 1) : query.left(i + 1);
}

namespace {

struct Entry
{
    QString name;
    bool dir;
    int rank;   // 0 starts with the filter, 1 contains it
};

} // namespace

QList<Item> listFolder(const PathQuery &q, const QString &home, int limit)
{
    QList<Entry> found;
    const QString &f = q.filter;
    // QDirListing walks FindFirstFile/FindNextFile and keeps the attributes it
    // returns, so isDir and the hidden check cost nothing per entry.
    for (const auto &e : QDirListing(q.folder, QDirListing::IteratorFlag::Default)) {
        QString name = e.fileName();
        int rank = 0;
        if (!f.isEmpty()) {
            int at = name.indexOf(f, 0, Qt::CaseInsensitive);
            if (at < 0) continue;
            rank = at == 0 ? 0 : 1;
        }
        // Qt follows a .lnk like a symlink, which would call a shortcut to a
        // folder a folder (and read every shortcut to find out). It is a file
        // to open: Tab into it would browse a path that isn't there.
        const bool lnk = name.endsWith(QStringLiteral(".lnk"), Qt::CaseInsensitive);
        const bool dir = !lnk && e.isDir();
        found.append({ std::move(name), dir, rank });
    }

    // Explorer's order: case-insensitive, digits as numbers.
    QCollator collator;
    collator.setCaseSensitivity(Qt::CaseInsensitive);
    collator.setNumericMode(true);
    auto less = [&](const Entry &a, const Entry &b) {
        if (a.dir != b.dir) return a.dir;
        if (a.rank != b.rank) return a.rank < b.rank;
        int c = collator.compare(a.name, b.name);
        return c != 0 ? c < 0 : a.name < b.name;
    };
    const qsizetype n = std::min<qsizetype>(qMax(0, limit), found.size());
    std::partial_sort(found.begin(), found.begin() + n, found.end(), less);

    QList<Item> out;
    out.reserve(n);
    for (qsizetype i = 0; i < n; ++i) out.append(pathItem(q.folder + found[i].name, found[i].dir, home));
    return out;
}

QStringList breadcrumb(const QString &folder, const QString &home)
{
    QString d = displayPath(folder, home);
    QStringList out;
    if (d.startsWith(QStringLiteral("\\\\"))) {
        QString root = rootOf(d);
        if (root.isEmpty()) return { d };
        out << root.chopped(1);
        d = d.mid(root.size());
    }
    out << d.split(kSep, Qt::SkipEmptyParts);
    return out;
}

Item pathItem(const QString &absolute, bool isFolder, const QString &home)
{
    QString path = QDir::toNativeSeparators(absolute);
    // A trailing '\' on anything but a drive root would give the same folder
    // two keys.
    while (path.size() > 3 && path.endsWith(kSep)) path.chop(1);
    const int cut = path.lastIndexOf(kSep);
    QString name = path.mid(cut + 1);
    QString parent = path.left(cut + 1);
    if (name.isEmpty() || path.size() <= 3) {   // "C:\" itself
        name = path;
        while (name.endsWith(kSep)) name.chop(1);
        parent.clear();
    }
    if (!parent.isEmpty() && parent != rootOf(parent)) parent.chop(1);   // "C:\Users", but "C:\"

    Item it;
    it.kind = isFolder ? ItemKind::Folder : ItemKind::File;
    it.key = QStringLiteral("path:") + path;
    it.title = name;
    it.subtitle = parent.isEmpty() ? QString() : displayPath(parent, home);
    it.icon = QStringLiteral("image://pocket-fileicon/") + QString::fromLatin1(QUrl::toPercentEncoding(path));
    it.target = path;
    return it;
}
