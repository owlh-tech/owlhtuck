#include "Url.h"

#include <QCoreApplication>
#include <QHostAddress>
#include <QSet>
#include <QUrl>

namespace {

// Top-level domains that count without a scheme: every country code in use
// and the generic ones people actually type. Not all 1500 of IANA's list on
// purpose: "foo.bar" or "hello.world" is far more likely to be something
// else typed into a launcher than an address on .bar or .world, and a
// scheme ("https://hello.world") still opens anything.
const QSet<QString> &knownTlds()
{
    static const QSet<QString> tlds = [] {
        QSet<QString> s;
        const char *list[] = {
            // Country codes (IANA, delegated and in use).
            "ac", "ad", "ae", "af", "ag", "ai", "al", "am", "ao", "aq", "ar", "as", "at", "au", "aw", "ax", "az",
            "ba", "bb", "bd", "be", "bf", "bg", "bh", "bi", "bj", "bm", "bn", "bo", "bq", "br", "bs", "bt", "bw",
            "by", "bz", "ca", "cc", "cd", "cf", "cg", "ch", "ci", "ck", "cl", "cm", "cn", "co", "cr", "cu", "cv",
            "cw", "cx", "cy", "cz", "de", "dj", "dk", "dm", "do", "dz", "ec", "ee", "eg", "er", "es", "et", "eu",
            "fi", "fj", "fk", "fm", "fo", "fr", "ga", "gd", "ge", "gf", "gg", "gh", "gi", "gl", "gm", "gn", "gp",
            "gq", "gr", "gs", "gt", "gu", "gw", "gy", "hk", "hm", "hn", "hr", "ht", "hu", "id", "ie", "il", "im",
            "in", "io", "iq", "ir", "is", "it", "je", "jm", "jo", "jp", "ke", "kg", "kh", "ki", "km", "kn", "kp",
            "kr", "kw", "ky", "kz", "la", "lb", "lc", "li", "lk", "lr", "ls", "lt", "lu", "lv", "ly", "ma", "mc",
            "md", "me", "mg", "mh", "mk", "ml", "mm", "mn", "mo", "mp", "mq", "mr", "ms", "mt", "mu", "mv", "mw",
            "mx", "my", "mz", "na", "nc", "ne", "nf", "ng", "ni", "nl", "no", "np", "nr", "nu", "nz", "om", "pa",
            "pe", "pf", "pg", "ph", "pk", "pl", "pm", "pn", "pr", "ps", "pt", "pw", "py", "qa", "re", "ro", "rs",
            "ru", "rw", "sa", "sb", "sc", "sd", "se", "sg", "sh", "si", "sk", "sl", "sm", "sn", "so", "sr", "ss",
            "st", "su", "sv", "sx", "sy", "sz", "tc", "td", "tf", "tg", "th", "tj", "tk", "tl", "tm", "tn", "to",
            "tr", "tt", "tv", "tw", "tz", "ua", "ug", "uk", "us", "uy", "uz", "va", "vc", "ve", "vg", "vi", "vn",
            "vu", "wf", "ws", "ye", "yt", "za", "zm", "zw",
            // The original generic and sponsored ones.
            "com", "net", "org", "edu", "gov", "mil", "int", "info", "biz", "name", "pro", "mobi", "aero", "asia",
            "cat", "coop", "jobs", "museum", "post", "tel", "travel",
            // Newer generic ones in common use.
            "app", "dev", "page", "new", "xyz", "online", "site", "website", "tech", "store", "shop", "blog",
            "cloud", "club", "top", "live", "news", "art", "design", "space", "fun", "icu", "vip", "wiki", "email",
            "link", "studio", "agency", "digital", "media", "network", "systems", "solutions", "software",
            "company", "group", "global", "world", "today", "tools", "zone", "work", "team", "games", "guru",
            "ninja", "rocks", "social", "money", "finance", "health", "law", "academy", "education", "school",
            "photo", "photography", "pics", "video", "music", "film", "events", "consulting", "services",
            "support", "help", "host", "hosting", "codes", "run", "build", "chat", "inc", "ltd", "llc",
            "eco", "earth", "one", "plus", "zip", "mov", "nyc", "london", "berlin", "paris", "amsterdam",
            "stockholm", "tokyo",
        };
        for (const char *t : list) s.insert(QString::fromLatin1(t));
        return s;
    }();
    return tlds;
}

// Real top-level domains that are also file extensions people type into a
// launcher: "readme.md", "setup.py", "notes.zip", "lib.so". A bare
// name.tld on one of these may well be a file, so it is a weak address.
const QSet<QString> &fileLikeTlds()
{
    static const QSet<QString> tlds{
        QStringLiteral("md"),  QStringLiteral("py"), QStringLiteral("zip"), QStringLiteral("rs"),  QStringLiteral("sh"),
        QStringLiteral("pl"),  QStringLiteral("ps"), QStringLiteral("cc"),  QStringLiteral("ai"),  QStringLiteral("so"),
        QStringLiteral("mov"), QStringLiteral("pm"), QStringLiteral("ml"),  QStringLiteral("bz"),  QStringLiteral("tf"),
        QStringLiteral("mk"),  QStringLiteral("am"), QStringLiteral("ac"),  QStringLiteral("in"),  QStringLiteral("pro"),
        QStringLiteral("mo"),  QStringLiteral("cl"), QStringLiteral("gd"),
    };
    return tlds;
}

bool isAsciiLetters(const QString &s)
{
    for (QChar c : s)
        if (c < QLatin1Char('a') || c > QLatin1Char('z')) return false;
    return !s.isEmpty();
}

// One DNS label in its ASCII (punycode) form: letters, digits and '-', not
// at either end, 1 to 63 characters.
bool validLabel(const QString &label)
{
    if (label.isEmpty() || label.size() > 63) return false;
    if (label.startsWith(QLatin1Char('-')) || label.endsWith(QLatin1Char('-'))) return false;
    for (QChar c : label) {
        const bool ok = (c >= QLatin1Char('a') && c <= QLatin1Char('z')) || (c >= QLatin1Char('0') && c <= QLatin1Char('9'))
                        || c == QLatin1Char('-');
        if (!ok) return false;
    }
    return true;
}

// Four dotted decimal parts, each 0 to 255: "192.168.1.1". QHostAddress
// alone would also take "1.5" (as 1.0.0.5), which is a number here.
bool isIPv4(const QString &host)
{
    const QStringList parts = host.split(QLatin1Char('.'));
    if (parts.size() != 4) return false;
    for (const QString &p : parts) {
        if (p.isEmpty() || p.size() > 3) return false;
        bool ok = false;
        const int n = p.toInt(&ok);
        if (!ok || n < 0 || n > 255) return false;
        for (QChar c : p)
            if (!c.isDigit()) return false;
    }
    return true;
}

} // namespace

std::optional<Item> urlItem(const QString &query)
{
    const QString q = query.trimmed();
    if (q.isEmpty() || q.size() > 2048) return std::nullopt;
    // The emoji picker and clipboard history own these prefixes.
    if (q.startsWith(QLatin1Char(':')) || q.startsWith(QLatin1String("e "), Qt::CaseInsensitive)) return std::nullopt;
    for (QChar c : q)
        if (c.isSpace() || c == QLatin1Char('\\') || c.category() == QChar::Other_Control) return std::nullopt;

    // An explicit scheme: only the web ones. "mailto:", "file://" and the
    // like are out of scope, and "C:/x" is a path.
    QString scheme;
    QString rest = q;
    const qsizetype sep = q.indexOf(QLatin1String("://"));
    if (sep >= 0) {
        scheme = q.left(sep).toLower();
        if (scheme != QLatin1String("http") && scheme != QLatin1String("https")) return std::nullopt;
        rest = q.mid(sep + 3);
    }

    // Authority up to the first '/', '?' or '#'; the rest is kept as typed.
    qsizetype end = rest.size();
    for (QChar c : {QLatin1Char('/'), QLatin1Char('?'), QLatin1Char('#')}) {
        const qsizetype i = rest.indexOf(c);
        if (i >= 0 && i < end) end = i;
    }
    const QString authority = rest.left(end);
    QString tail = rest.mid(end);
    // A user name ("me@host") is almost always an e-mail address being typed.
    if (authority.isEmpty() || authority.contains(QLatin1Char('@'))) return std::nullopt;

    // Host and port. An IPv6 literal comes in brackets: "[::1]:8080".
    QString host;
    QString port;
    bool ipv6 = false;
    if (authority.startsWith(QLatin1Char('['))) {
        const qsizetype close = authority.indexOf(QLatin1Char(']'));
        if (close < 0) return std::nullopt;
        host = authority.mid(1, close - 1).toLower();
        QHostAddress addr;
        if (!addr.setAddress(host) || addr.protocol() != QAbstractSocket::IPv6Protocol) return std::nullopt;
        const QString after = authority.mid(close + 1);
        if (!after.isEmpty()) {
            if (!after.startsWith(QLatin1Char(':'))) return std::nullopt;
            port = after.mid(1);
            if (port.isEmpty()) return std::nullopt;
        }
        ipv6 = true;
    } else {
        const qsizetype colon = authority.indexOf(QLatin1Char(':'));
        host = (colon >= 0 ? authority.left(colon) : authority).toLower();
        if (colon >= 0) {
            port = authority.mid(colon + 1);
            if (port.isEmpty()) return std::nullopt;
        }
    }
    if (!port.isEmpty()) {
        bool ok = false;
        const int n = port.toInt(&ok);
        if (!ok || n < 1 || n > 65535 || port.size() > 5) return std::nullopt;
        for (QChar c : port)
            if (!c.isDigit()) return std::nullopt;
    }

    const bool localhost = host == QLatin1String("localhost");
    const bool ip = ipv6 || isIPv4(host);
    bool www = false;
    QString tld;
    QString shownHost = host;
    if (!localhost && !ip) {
        // Names go through punycode so "räksmörgås.se" is checked as ASCII.
        const QString ace = QString::fromLatin1(QUrl::toAce(host));
        if (ace.isEmpty() || ace.size() > 253) return std::nullopt;
        const QStringList labels = ace.split(QLatin1Char('.'));
        for (const QString &l : labels)
            if (!validLabel(l)) return std::nullopt;   // also "foo." and ".com"
        www = labels.size() >= 3 && labels.first() == QLatin1String("www");
        if (labels.size() < 2) {
            // A bare word is a name only with a scheme: "http://intranet".
            if (scheme.isEmpty()) return std::nullopt;
        } else {
            tld = labels.constLast();
            // "1.5", "3.14": a number, not a host.
            if (!isAsciiLetters(tld) && !tld.startsWith(QLatin1String("xn--")) && scheme.isEmpty()) return std::nullopt;
            // Without a scheme the ending has to be a real one ("e.g" is not),
            // except after "www.", which is unmistakable on its own.
            if (scheme.isEmpty() && !knownTlds().contains(tld) && !(www && tld.size() >= 2)) return std::nullopt;
        }
    }

    // Local servers rarely speak TLS; everything else gets https.
    if (scheme.isEmpty()) scheme = (localhost || ip) ? QStringLiteral("http") : QStringLiteral("https");

    QString authorityOut = ipv6 ? QLatin1Char('[') + shownHost + QLatin1Char(']') : shownHost;
    if (!port.isEmpty()) authorityOut += QLatin1Char(':') + port;
    // "github.com/" is the same address as "github.com".
    if (tail == QLatin1String("/")) tail.clear();
    const QString target = scheme + QLatin1String("://") + authorityOut + tail;
    if (!QUrl(target, QUrl::TolerantMode).isValid()) return std::nullopt;

    QString shown = authorityOut + tail;
    if (shown.endsWith(QLatin1Char('/'))) shown.chop(1);

    // The site's host for its icon: no "www." (the same site), but the port,
    // since two local servers on different ports are different sites.
    QString siteHost = ipv6 ? QLatin1Char('[') + host + QLatin1Char(']') : host;
    if (www) siteHost = siteHost.mid(4);
    if (!port.isEmpty()) siteHost += QLatin1Char(':') + port;

    const bool bare = sep < 0 && !www && port.isEmpty() && tail.isEmpty() && !localhost && !ip;
    const bool strong = !(bare && fileLikeTlds().contains(tld));

    Item item;
    item.kind = ItemKind::Url;
    item.key = QStringLiteral("url:") + target;
    item.title = shown;
    item.subtitle = QCoreApplication::translate("Pocket", "Open in browser");
    item.icon = QStringLiteral("glyph:E774");
    item.target = target;
    item.data.insert(QStringLiteral("host"), siteHost);
    item.data.insert(QStringLiteral("strong"), strong);
    return item;
}
