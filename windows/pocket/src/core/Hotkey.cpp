#include "Hotkey.h"

#include <QStringList>

namespace {

// Named keys besides letters, digits and F1..F24.
const QStringList &namedKeys()
{
    static const QStringList keys = {
        QStringLiteral("space"), QStringLiteral("enter"), QStringLiteral("tab"), QStringLiteral("esc"),
        QStringLiteral("backspace"), QStringLiteral("insert"), QStringLiteral("delete"), QStringLiteral("home"),
        QStringLiteral("end"), QStringLiteral("pageup"), QStringLiteral("pagedown"), QStringLiteral("up"),
        QStringLiteral("down"), QStringLiteral("left"), QStringLiteral("right"), QStringLiteral("pause"),
    };
    return keys;
}

bool isKey(const QString &k)
{
    if (k.size() == 1) return k[0].isDigit() || (k[0] >= u'a' && k[0] <= u'z');
    if (k.size() >= 2 && k[0] == u'f') {
        bool ok = false;
        int n = k.mid(1).toInt(&ok);
        if (ok) return n >= 1 && n <= 24;
    }
    return namedKeys().contains(k);
}

} // namespace

std::optional<HotkeySpec> parseHotkey(const QString &spec)
{
    HotkeySpec h;
    const QStringList parts = spec.toLower().split(u'+');
    for (QString p : parts) {
        p = p.trimmed();
        if (p.isEmpty()) return std::nullopt;
        if (p == u"ctrl" || p == u"control") { h.ctrl = true; continue; }
        if (p == u"shift") { h.shift = true; continue; }
        if (p == u"alt") { h.alt = true; continue; }
        if (p == u"win") { h.win = true; continue; }
        if (p == u"escape") p = QStringLiteral("esc");
        if (p == u"return") p = QStringLiteral("enter");
        if (!h.key.isEmpty() || !isKey(p)) return std::nullopt;
        h.key = p;
    }
    if (h.key.isEmpty() || !(h.ctrl || h.shift || h.alt || h.win)) return std::nullopt;
    return h;
}

QString hotkeyText(const HotkeySpec &h)
{
    QStringList parts;
    if (h.win) parts << QStringLiteral("Win");
    if (h.ctrl) parts << QStringLiteral("Ctrl");
    if (h.alt) parts << QStringLiteral("Alt");
    if (h.shift) parts << QStringLiteral("Shift");
    QString k = h.key;
    if (k.size() == 1 || k[0] == u'f' && k.size() <= 3) k = k.toUpper();
    else if (k == u"pageup") k = QStringLiteral("PgUp");
    else if (k == u"pagedown") k = QStringLiteral("PgDn");
    else k[0] = k[0].toUpper();
    parts << k;
    return parts.join(u' ');
}
