#pragma once

#include <QJsonArray>
#include <QJsonObject>
#include <QRegularExpression>
#include <QString>
#include <QStringList>
#include <optional>

// What the update check decides, apart from asking GitHub (Updates.h), so
// tests/tst_updates.cpp can run it on made-up answers.
//
// The releases share one tag stream with the Mac, and not every tag has a
// Windows build (0.1.5 was macOS only), so "the latest release" is the wrong
// question: the newest release that carries a Setup exe is the answer.
// Drafts and tags with a suffix (v0.2.0-beta, #12) are never offered.
// GitHub's prerelease flag is not looked at: every release up to 0.1.5 was
// published with it set.
namespace UpdateCheck {

// a < b: -1, equal: 0, a > b: 1. "v0.2.0" and "0.2.0" are the same; a
// missing part counts as 0 ("0.2" == "0.2.0"). A suffix ("0.2.0-beta")
// comes before the plain version.
inline int compare(QString a, QString b)
{
    auto split = [](QString v, QString *suffix) {
        if (v.startsWith(QLatin1Char('v')) || v.startsWith(QLatin1Char('V'))) v.remove(0, 1);
        const int dash = v.indexOf(QLatin1Char('-'));
        if (dash >= 0) { *suffix = v.mid(dash + 1); v.truncate(dash); }
        QList<int> parts;
        for (const QString &p : v.split(QLatin1Char('.'))) parts << p.toInt();
        while (parts.size() < 3) parts << 0;
        return parts;
    };
    QString sa, sb;
    const QList<int> pa = split(a.trimmed(), &sa), pb = split(b.trimmed(), &sb);
    for (int i = 0; i < std::max(pa.size(), pb.size()); ++i) {
        const int x = i < pa.size() ? pa[i] : 0, y = i < pb.size() ? pb[i] : 0;
        if (x != y) return x < y ? -1 : 1;
    }
    if (sa.isEmpty() != sb.isEmpty()) return sa.isEmpty() ? 1 : -1;
    const int c = sa.compare(sb);
    return c < 0 ? -1 : c > 0 ? 1 : 0;
}

struct Release {
    QString version;   // the tag without its "v"
    QString url;       // the release's page
};

// The Windows installer as a release carries it: OwlhTuck-Setup.exe, or
// OwlhTuck-Setup-<version>.exe.
inline bool isSetupExe(const QString &name)
{
    static const QRegularExpression re(QStringLiteral("^OwlhTuck-Setup(-[^\\\\/]+)?\\.exe$"),
                                       QRegularExpression::CaseInsensitiveOption);
    return re.match(name).hasMatch();
}

// From GitHub's GET /repos/{owner}/{repo}/releases: the newest published
// release with a Setup exe, by version, not by date or order.
inline std::optional<Release> newestWindows(const QJsonArray &releases)
{
    std::optional<Release> best;
    for (const QJsonValue &v : releases) {
        const QJsonObject r = v.toObject();
        if (r.value(QLatin1String("draft")).toBool()) continue;
        QString tag = r.value(QLatin1String("tag_name")).toString();
        if (tag.isEmpty() || tag.contains(QLatin1Char('-'))) continue;
        bool setup = false;
        for (const QJsonValue &a : r.value(QLatin1String("assets")).toArray())
            setup = setup || isSetupExe(a.toObject().value(QLatin1String("name")).toString());
        if (!setup) continue;
        if (tag.startsWith(QLatin1Char('v')) || tag.startsWith(QLatin1Char('V'))) tag.remove(0, 1);
        if (best && compare(tag, best->version) <= 0) continue;
        best = Release{ tag, r.value(QLatin1String("html_url")).toString() };
    }
    return best;
}

} // namespace UpdateCheck
