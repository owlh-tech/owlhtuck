#include "Actions.h"

namespace {

Action a(const char *id, const char *label, const char *glyph)
{
    return { QString::fromLatin1(id), QString::fromLatin1(label), QString::fromLatin1(glyph) };
}

// Pin or Unpin, and on the start page the two moves that order the tiles.
void pinning(QList<Action> &list, const ActionContext &ctx)
{
    list << (ctx.pinned ? a("unpin", "Unpin", "E77A") : a("pin", "Pin", "E718"));
    if (ctx.pinned && ctx.onStartPage) list << a("moveLeft", "Move left", "E72B") << a("moveRight", "Move right", "E72A");
}

} // namespace

QList<Action> actionsFor(const Item &item, const ActionContext &ctx)
{
    QList<Action> list;
    switch (item.kind) {
    case ItemKind::App:
        list << a("open", "Open", "E8A7") << a("admin", "Run as administrator", "E7EF");
        // A packaged app's folder (WindowsApps) is locked: nothing to show.
        if (!item.data.value(QStringLiteral("packaged")).toBool()) list << a("location", "Open file location", "E838");
        pinning(list, ctx);
        list << a("uninstall", "Uninstall", "E74D");
        break;
    case ItemKind::Window:
        list << a("switch", "Switch to", "E8A7") << a("close", "Close window", "E711");
        if (ctx.hosted) list << a("stashLeft", "Stash left", "E76B") << a("stashRight", "Stash right", "E76C");
        break;
    case ItemKind::Folder:
        list << a("explorer", "Open in Explorer", "E838") << a("terminal", "Open in Terminal", "E756")
             << a("vscode", "Open in VS Code", "E943") << a("copyPath", "Copy path", "E8C8");
        pinning(list, ctx);
        break;
    case ItemKind::File:
        list << a("open", "Open", "E8A7") << a("openWith", "Open with…", "E7AC")
             << a("showInFolder", "Show in folder", "E838") << a("copyPath", "Copy path", "E8C8");
        pinning(list, ctx);
        break;
    case ItemKind::Setting:
        list << a("open", "Open", "E8A7");
        pinning(list, ctx);
        break;
    case ItemKind::System:
        list << a("run", "Run", "E768");
        pinning(list, ctx);
        break;
    case ItemKind::Calculation:
        list << a("copyResult", "Copy result", "E8C8") << a("copyExpression", "Copy expression", "E8C8");
        break;
    case ItemKind::Conversion:
        list << a("copyResult", "Copy result", "E8C8");
        break;
    case ItemKind::Web:
        list << a("search", "Search", "E721");
        break;
    case ItemKind::Url:
        list << a("open", "Open", "E8A7") << a("copyLink", "Copy link", "E71B");
        pinning(list, ctx);
        break;
    case ItemKind::Emoji:
        list << a("copyEmoji", "Copy", "E8C8");
        break;
    case ItemKind::Clip:
        list << a("copyClip", "Copy", "E8C8") << a("removeClip", "Remove from history", "E74D");
        break;
    }
    return list;
}
