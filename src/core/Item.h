#pragma once

#include <QDateTime>
#include <QString>
#include <QStringList>
#include <QVariantMap>

// One thing Pocket can show and open: an app, a window, a file, a Settings
// page, a sum... Every source produces these; matching, ranking, history,
// pins, the results list and the preview pane all speak this one type.
enum class ItemKind {
    App,
    Window,
    Folder,
    File,
    Setting,       // a Windows Settings page (ms-settings:)
    System,        // Lock, Sleep, Restart, Shut down, Sign out, Empty Recycle Bin
    Calculation,   // arithmetic
    Conversion,    // units and currency
    Web,           // "Search the web for ..."
};

struct Item
{
    ItemKind kind = ItemKind::App;

    // Stable identity, for history, pins and "same item for the same query":
    //   app:<AppUserModelID or parsing name>   path:<absolute path, native separators>
    //   window:<HWND as hex>                    setting:<ms-settings: URI>
    //   system:<lock|sleep|restart|shutdown|signout|emptybin>
    //   calc:<expression>  convert:<query>      web:
    QString key;

    QString title;          // what the row shows and what matching runs on
    QString subtitle;       // a path, an app name, which page ... (quiet, second line)
    QStringList keywords;   // extra words that match (an app's description, a page's synonyms)

    // What the row draws: "image://pocket-appicon/<id>", "image://pocket-thumb/<path>", or
    // "glyph:<hex code point>" for a Segoe Fluent Icons glyph.
    QString icon;

    // What opening uses: the AppUserModelID / parsing name, the path, the
    // HWND (hex), the URI, the system command name, the number to copy.
    QString target;

    // Kind-specific extras. Known keys:
    //   Calculation: "value" (double), "expression" (QString), "text" (QString, what Enter copies)
    //   Conversion:  "value" (double), "unit" (QString), "text" (QString), "detail" (QString:
    //                e.g. "1 USD = 10.52 SEK"), "rateDate" (QDate, currency only)
    //   Window:      "app" (QString, the app's name), "pid" (int)
    //   System:      "confirm" (bool: asks first)
    //   App:         "packaged" (bool), "path" (QString, a classic shortcut's target)
    //   File/Folder: "when" (QDateTime, from Windows' Recent list)
    QVariantMap data;
};

// When something was opened, for Recent and for ranking.
struct Launch
{
    QString key;
    QString query;           // what was typed when it was chosen ("" from the start page)
    QDateTime when;
};
