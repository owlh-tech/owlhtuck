#include "Actions.h"

#include <QCoreApplication>
#include <QFileInfo>

namespace {

// The label is marked where it is written and translated here: the list is
// built each time the actions open, so it follows a change of language.
Action a(const char *id, const char *label, const char *glyph)
{
    return { QString::fromLatin1(id), QCoreApplication::translate("Pocket", label), QString::fromLatin1(glyph) };
}

// Pin or Unpin, and on the start page Rename (Reset name once renamed) and
// the two moves that order the tiles.
void pinning(QList<Action> &list, const ActionContext &ctx)
{
    list << (ctx.pinned ? a("unpin", QT_TRANSLATE_NOOP("Pocket", "Unpin"), "E77A") : a("pin", QT_TRANSLATE_NOOP("Pocket", "Pin"), "E718"));
    if (!ctx.pinned || !ctx.onStartPage) return;
    list << a("rename", QT_TRANSLATE_NOOP("Pocket", "Rename"), "E8AC");
    if (ctx.renamed) list << a("resetName", QT_TRANSLATE_NOOP("Pocket", "Reset name"), "E7A7");
    list << a("moveLeft", QT_TRANSLATE_NOOP("Pocket", "Move left"), "E72B") << a("moveRight", QT_TRANSLATE_NOOP("Pocket", "Move right"), "E72A");
}

} // namespace

bool isWallpaperImage(const QString &path)
{
    // What Windows takes for both the desktop and the lock screen. Icons and
    // SVGs are images too, but not pictures to put behind anything.
    static const QStringList exts = { QStringLiteral("jpg"), QStringLiteral("jpeg"), QStringLiteral("jfif"),
                                      QStringLiteral("png"), QStringLiteral("bmp"), QStringLiteral("gif"),
                                      QStringLiteral("tif"), QStringLiteral("tiff") };
    return exts.contains(QFileInfo(path).suffix(), Qt::CaseInsensitive);
}

QList<Action> actionsFor(const Item &item, const ActionContext &ctx)
{
    QList<Action> list;
    switch (item.kind) {
    case ItemKind::App:
        list << a("open", QT_TRANSLATE_NOOP("Pocket", "Open"), "E8A7") << a("admin", QT_TRANSLATE_NOOP("Pocket", "Run as administrator"), "E7EF");
        // A packaged app's folder (WindowsApps) is locked: nothing to show.
        if (!item.data.value(QStringLiteral("packaged")).toBool()) list << a("location", QT_TRANSLATE_NOOP("Pocket", "Open file location"), "E838");
        pinning(list, ctx);
        list << a("uninstall", QT_TRANSLATE_NOOP("Pocket", "Uninstall"), "E74D");
        break;
    case ItemKind::Window:
        list << a("switch", QT_TRANSLATE_NOOP("Pocket", "Switch to"), "E8A7") << a("close", QT_TRANSLATE_NOOP("Pocket", "Close window"), "E711");
        if (ctx.hosted) list << a("stashLeft", QT_TRANSLATE_NOOP("Pocket", "Stash left"), "E76B") << a("stashRight", QT_TRANSLATE_NOOP("Pocket", "Stash right"), "E76C");
        break;
    case ItemKind::Folder:
        list << a("explorer", QT_TRANSLATE_NOOP("Pocket", "Open in Explorer"), "E838") << a("terminal", QT_TRANSLATE_NOOP("Pocket", "Open in Terminal"), "E756")
             << a("vscode", QT_TRANSLATE_NOOP("Pocket", "Open in VS Code"), "E943") << a("copyPath", QT_TRANSLATE_NOOP("Pocket", "Copy path"), "E8C8");
        pinning(list, ctx);
        break;
    case ItemKind::File:
        list << a("open", QT_TRANSLATE_NOOP("Pocket", "Open"), "E8A7") << a("openWith", QT_TRANSLATE_NOOP("Pocket", "Open with…"), "E7AC")
             << a("showInFolder", QT_TRANSLATE_NOOP("Pocket", "Show in folder"), "E838") << a("copyPath", QT_TRANSLATE_NOOP("Pocket", "Copy path"), "E8C8");
        if (isWallpaperImage(item.target))
            list << a("wallpaper", QT_TRANSLATE_NOOP("Pocket", "Set as desktop wallpaper"), "E771") << a("lockScreen", QT_TRANSLATE_NOOP("Pocket", "Set as lock screen"), "E72E");
        pinning(list, ctx);
        break;
    case ItemKind::Setting:
        list << a("open", QT_TRANSLATE_NOOP("Pocket", "Open"), "E8A7");
        pinning(list, ctx);
        break;
    case ItemKind::System:
        list << a("run", QT_TRANSLATE_NOOP("Pocket", "Run"), "E768");
        pinning(list, ctx);
        break;
    case ItemKind::Calculation:
        list << a("copyResult", QT_TRANSLATE_NOOP("Pocket", "Copy result"), "E8C8") << a("copyExpression", QT_TRANSLATE_NOOP("Pocket", "Copy expression"), "E8C8");
        break;
    case ItemKind::Conversion:
        list << a("copyResult", QT_TRANSLATE_NOOP("Pocket", "Copy result"), "E8C8");
        break;
    case ItemKind::Web:
        list << a("search", QT_TRANSLATE_NOOP("Pocket", "Search"), "E721");
        break;
    case ItemKind::Url:
        list << a("open", QT_TRANSLATE_NOOP("Pocket", "Open"), "E8A7") << a("copyLink", QT_TRANSLATE_NOOP("Pocket", "Copy link"), "E71B");
        pinning(list, ctx);
        break;
    case ItemKind::Emoji:
        list << a("copyEmoji", QT_TRANSLATE_NOOP("Pocket", "Copy"), "E8C8");
        break;
    case ItemKind::Clip:
        list << a("copyClip", QT_TRANSLATE_NOOP("Pocket", "Copy"), "E8C8") << a("removeClip", QT_TRANSLATE_NOOP("Pocket", "Remove from history"), "E74D");
        break;
    }
    return list;
}
