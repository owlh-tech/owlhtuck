#pragma once

#include "core/Item.h"

#include <QList>
#include <QString>

// What Tab offers on an item (SPEC "Actions"). The first is always the
// default: what Enter does without Tab.
struct Action
{
    QString id;      // open admin location pin unpin uninstall switch close stashLeft stashRight
                     // explorer terminal vscode copyPath openWith showInFolder run copyResult
                     // copyExpression search moveLeft moveRight copyLink copyEmoji
                     // copyClip removeClip wallpaper lockScreen rename resetName
    QString label;
    QString glyph;   // Segoe Fluent Icons code point, hex
};

struct ActionContext
{
    bool pinned = false;     // the item is pinned
    bool hosted = false;     // a host (wintuck) can stash windows
    bool onStartPage = false; // a pinned tile: it can be moved and renamed
    bool renamed = false;     // the pin has a name of the user's own
};

QList<Action> actionsFor(const Item &item, const ActionContext &ctx);

// A picture Windows can put on the desktop and the lock screen (by its
// extension): such a file also gets "Set as desktop wallpaper" and "Set as
// lock screen".
bool isWallpaperImage(const QString &path);
