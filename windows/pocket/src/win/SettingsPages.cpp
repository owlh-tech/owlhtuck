#include "SettingsPages.h"

#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

namespace {

// The gear, for a page the list gives no glyph.
const QString kDefaultGlyph = QStringLiteral("E713");

QList<Item> loadPages()
{
    QList<Item> out;
    QFile f(QStringLiteral(":/pocket/settings-pages.json"));
    if (!f.open(QIODevice::ReadOnly)) return out;
    const QJsonArray pages = QJsonDocument::fromJson(f.readAll()).array();
    for (const QJsonValue &v : pages) {
        const QJsonObject o = v.toObject();
        const QString uri = o.value(QLatin1String("uri")).toString();
        const QString title = o.value(QLatin1String("title")).toString();
        if (!uri.startsWith(QLatin1String("ms-settings:")) || title.isEmpty()) continue;
        Item it;
        it.kind = ItemKind::Setting;
        it.key = QStringLiteral("setting:") + uri;
        it.title = title;
        const QString path = o.value(QLatin1String("path")).toString();
        it.subtitle = path.isEmpty() ? QStringLiteral("Settings") : QStringLiteral("Settings > ") + path;
        for (const QJsonValue &k : o.value(QLatin1String("keywords")).toArray()) it.keywords.append(k.toString());
        const QString glyph = o.value(QLatin1String("glyph")).toString();
        it.icon = QStringLiteral("glyph:") + (glyph.isEmpty() ? kDefaultGlyph : glyph);
        it.target = uri;
        out.append(it);
    }
    return out;
}

Item command(const QString &name, const QString &title, const QString &glyph, bool confirm, const QStringList &keywords)
{
    Item it;
    it.kind = ItemKind::System;
    it.key = QStringLiteral("system:") + name;
    it.title = title;
    it.subtitle = QStringLiteral("System");
    it.keywords = keywords;
    it.icon = QStringLiteral("glyph:") + glyph;
    it.target = name;
    it.data.insert(QStringLiteral("confirm"), confirm);
    return it;
}

} // namespace

QList<Item> settingsPages()
{
    static const QList<Item> pages = loadPages();
    return pages;
}

QList<Item> systemCommands()
{
    return {
        command(QStringLiteral("lock"), QStringLiteral("Lock"), QStringLiteral("E72E"), false,
                { QStringLiteral("lock screen"), QStringLiteral("lock computer"), QStringLiteral("away") }),
        command(QStringLiteral("sleep"), QStringLiteral("Sleep"), QStringLiteral("E708"), false,
                { QStringLiteral("suspend"), QStringLiteral("standby"), QStringLiteral("hibernate") }),
        command(QStringLiteral("restart"), QStringLiteral("Restart"), QStringLiteral("E777"), true,
                { QStringLiteral("reboot"), QStringLiteral("reset"), QStringLiteral("power") }),
        command(QStringLiteral("shutdown"), QStringLiteral("Shut down"), QStringLiteral("E7E8"), true,
                { QStringLiteral("shutdown"), QStringLiteral("power off"), QStringLiteral("turn off"), QStringLiteral("power") }),
        command(QStringLiteral("signout"), QStringLiteral("Sign out"), QStringLiteral("F3B1"), true,
                { QStringLiteral("log off"), QStringLiteral("logoff"), QStringLiteral("log out"), QStringLiteral("sign off") }),
        command(QStringLiteral("emptybin"), QStringLiteral("Empty Recycle Bin"), QStringLiteral("E74D"), true,
                { QStringLiteral("trash"), QStringLiteral("recycle bin"), QStringLiteral("delete"), QStringLiteral("empty trash") }),
    };
}
