#include "SettingsPages.h"

#include <QCoreApplication>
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

// The title in the current language. The English one stays a keyword, so
// "restart" still finds Restart whatever the language.
Item command(const QString &name, const char *title, const QString &glyph, bool confirm, const QStringList &keywords)
{
    Item it;
    it.kind = ItemKind::System;
    it.key = QStringLiteral("system:") + name;
    it.title = QCoreApplication::translate("Pocket", title);
    it.subtitle = QCoreApplication::translate("Pocket", "System");
    it.keywords = keywords;
    if (it.title != QLatin1String(title)) it.keywords.append(QString::fromLatin1(title));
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
        command(QStringLiteral("lock"), QT_TRANSLATE_NOOP("Pocket", "Lock"), QStringLiteral("E72E"), false,
                { QStringLiteral("lock screen"), QStringLiteral("lock computer"), QStringLiteral("away") }),
        command(QStringLiteral("sleep"), QT_TRANSLATE_NOOP("Pocket", "Sleep"), QStringLiteral("E708"), false,
                { QStringLiteral("suspend"), QStringLiteral("standby"), QStringLiteral("hibernate") }),
        command(QStringLiteral("restart"), QT_TRANSLATE_NOOP("Pocket", "Restart"), QStringLiteral("E777"), true,
                { QStringLiteral("reboot"), QStringLiteral("reset"), QStringLiteral("power") }),
        command(QStringLiteral("shutdown"), QT_TRANSLATE_NOOP("Pocket", "Shut down"), QStringLiteral("E7E8"), true,
                { QStringLiteral("shutdown"), QStringLiteral("power off"), QStringLiteral("turn off"), QStringLiteral("power") }),
        command(QStringLiteral("signout"), QT_TRANSLATE_NOOP("Pocket", "Sign out"), QStringLiteral("F3B1"), true,
                { QStringLiteral("log off"), QStringLiteral("logoff"), QStringLiteral("log out"), QStringLiteral("sign off") }),
        command(QStringLiteral("emptybin"), QT_TRANSLATE_NOOP("Pocket", "Empty Recycle Bin"), QStringLiteral("E74D"), true,
                { QStringLiteral("trash"), QStringLiteral("recycle bin"), QStringLiteral("delete"), QStringLiteral("empty trash") }),
    };
}
