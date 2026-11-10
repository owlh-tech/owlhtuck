# Pocket architecture and work split

SPEC.md says what Pocket does. This file says how the code is cut up, so
several people (or agents) can build areas at the same time and the pieces
fit. Every area produces `Item`s (`src/core/Item.h`) or works on them.

## Flow

```
keystroke -> Search (ui) -> every source, at once:
   in-memory lists (apps, windows, recent, pins, settings pages, system)
       -> Matcher scores each Item against the query
   parsers (calculator, units, currency, path) -> zero or more Items directly
   web fallback -> one Item
-> Ranker: match score + History boosts + pin boost -> top hit + sections
-> ResultsModel (ui) -> QML
Enter / actions -> Launcher (win) -> History.record(...)
```

Anything slow (enumerating apps, resolving .lnk files, icons, the currency
feed, thumbnails, preview handlers) runs on a worker thread and hands its
result back to the UI thread with a queued signal. Matching and ranking run
on the UI thread over in-memory lists and must stay well under a frame.

## Ownership

Each area owns its own files and its own block in `CMakeLists.txt` (marked
with a comment). Nobody edits another area's files, `qml/`, `src/ui/` or
`src/app/` except the integrator (the UI owner), who wires everything in.

| Area | Owns | Test exe |
| --- | --- | --- |
| ranking | `src/core/Matcher.*`, `History.*`, `Pins.*`, `Ranker.*` | `tests/tst_ranking.cpp` |
| calc | `src/core/Calc.*`, `Units.*`, `Currency.*`, `RatesFeed.*` | `tests/tst_calc.cpp` |
| paths | `src/core/Paths.*`, `FilePeek.*`, `src/win/RecentFiles.*` | `tests/tst_paths.cpp` |
| apps | `src/win/Apps.*`, `AppIcons.*`, `Launcher.*` | `tests/tst_apps.cpp` |
| system | `src/win/SystemInfo.*`, `Windows.*`, `Power.*`, `SettingsPages.*`, `src/win/settings-pages.json` | `tests/tst_system.cpp` |
| preview | `src/win/Thumbs.*`, `DwmThumb.*`, `PreviewHost.*` | `tests/tst_preview.cpp` |
| url | `src/core/Url.*`, `Favicons.*`, the Url lines in `Ranker.cpp` | `tests/tst_url.cpp` |
| emoji | `src/core/Emoji.*`, `src/core/emoji.json`, `tools/emoji/*` | `tests/tst_emoji.cpp` |
| clipboard | `src/win/ClipboardHistory.*` | `tests/tst_clipboard.cpp` |
| ui (integrator) | `src/ui/*`, `qml/*`, `src/app/*` | |

## Contracts

These are the interfaces areas promise each other. An area may add more,
but must provide these names and types.

### ranking

```cpp
// Matcher.h
struct Match {
    int tier = 0;                     // 0 no match; 6 title starts with query, 5 a word starts with it,
                                      // 4 initials, 3 title contains, 2 keyword, 1 fuzzy (letters in order)
    double score = 0;                 // tier plus finer tie-breaks (shorter titles, earlier positions), comparable across items
    QList<QPair<int,int>> spans;      // matched [start, length) ranges in the title, for highlighting
};
Match matchItem(const QString &query, const Item &item);   // case-insensitive

// History.h: history.json, capped, oldest trimmed. Stores a snapshot of each item
// (kind, key, title, subtitle, icon, target) so Recent can show it without its source.
class History : public QObject {
    explicit History(const QString &path, QObject *parent = nullptr);
    void record(const Item &item, const QString &query, const QDateTime &when = QDateTime::currentDateTime());
    double frecency(const QString &key, const QDateTime &now) const;     // 0 when never opened
    double queryBoost(const QString &query, const QString &key) const;   // the same item chosen for this query (or a prefix of it) before
    int count(const QString &key) const;
    QDateTime last(const QString &key) const;
    QList<QPair<Item, QDateTime>> recent(int n, std::function<bool(const Item &)> filter = {}) const;  // newest first, one per key
signals: void changed();
};

// Pins.h: pins.json. The user's order, and a name of the user's own per pin.
class Pins : public QObject {
    explicit Pins(const QString &path, QObject *parent = nullptr);
    QList<Item> items() const;
    bool contains(const QString &key) const;
    void pin(const Item &item);          // appends
    void unpin(const QString &key);
    void move(const QString &key, int to);
    QString name(const QString &key) const;                     // the user's own name, "" for none
    void rename(const QString &key, const QString &name);       // "" goes back to the item's own title
    void setPageTitle(const QString &key, const QString &title); // a pinned site's <title>
    Item shown(Item item) const;         // with the user's name (a site: its page title) as its title
    Item plain(Item item) const;         // its own title back, for history
signals: void changed();
};

// PageTitles.h: a web page's <title>, fetched once when a site is pinned.
class PageTitles : public QObject {
    void fetch(const QString &url);
signals: void done(const QString &url, const QString &title, bool answered);
};

// Ranker.h
struct Ranked { Item item; Match match; double score; };
struct Results {
    std::optional<Ranked> top;            // the top hit, also removed from its section
    QList<QPair<QString, QList<Ranked>>> sections;   // fixed order, empty ones left out, max 4 rows each:
                                          // "Apps", "Windows", "Folders and files", "Settings and system", "Web"
};
Results rank(const QString &query, const QList<Item> &candidates, const QList<Item> &parsed,
             const History &history, const Pins &pins, const QDateTime &now = QDateTime::currentDateTime());
// candidates: items to match. parsed: items from the parsers (calc, conversion, path listing, web)
// that already match by construction; a Calculation/Conversion among them is always the top hit.
```

Section of a kind: App -> Apps; Window -> Windows; Folder, File -> Folders and
files; Setting, System -> Settings and system; Web -> Web. Calculation and
Conversion only ever appear as the top hit.

### calc

```cpp
// Calc.h: recursive descent. Never eval.
struct CalcResult { double value; QString text; };     // text: what Enter copies ("15.5", no thousands separators)
std::optional<CalcResult> calculate(const QString &query);
// Accepts + - * / ^ % parentheses, unary minus, "x" between numbers as *, "," as decimal point,
// "20% of 340", functions sqrt sin cos tan log ln abs round floor ceil, constants pi e.
// Returns nullopt for anything that is not clearly arithmetic (a lone number, "e", "pi" alone,
// words) so typing an app name never shows a calculation.

// Units.h
struct Converted { double value; QString unit; QString text; QString detail; };
std::optional<Converted> convertUnits(const QString &query);   // "5 km in miles", "5 km to mi", "72 f in c", "5 km" (sensible default)

// Currency.h
struct Rates { QDate date; QHash<QString, double> perEur; };   // EUR -> 1.0 implied
std::optional<Rates> parseEcbXml(const QByteArray &xml);
std::optional<Converted> convertCurrency(const QString &query, const Rates &rates, const QString &home);
// "100 usd in sek", "100 usd" -> home, "100 sek" when sek is home -> EUR

// RatesFeed.h: fetch once a day, cache rates.json in the state dir, usable offline.
class RatesFeed : public QObject {
    explicit RatesFeed(const QString &cachePath, QObject *parent = nullptr);
    const Rates &rates() const;    // empty until loaded
    void refreshIfStale();         // network on Qt's own async machinery; never blocks
signals: void changed();
};

// Producing Items (the integrator calls these per keystroke):
std::optional<Item> calcItem(const QString &query);                                   // Calc.h
std::optional<Item> conversionItem(const QString &query, const Rates &, const QString &home); // Units or currency, Units.h
```

### paths

```cpp
// Paths.h: pure parsing and listing, no Win32 needed (QDir/QFileInfo).
struct PathQuery { QString folder; QString filter; };   // folder absolute, native separators, trailing '\'
std::optional<PathQuery> parsePathQuery(const QString &query, const QString &home);  // C:\, ~\, ~, \\server\share\, / forms
QString displayPath(const QString &absolute, const QString &home);   // "~\..." under home
QString parentQuery(const QString &query);    // Backspace after a trailing '\': up one level, as a query string
QList<Item> listFolder(const PathQuery &q, const QString &home, int limit = 200);  // folders first, then files; names starting with the filter first
QStringList breadcrumb(const QString &folder, const QString &home);   // ["~", "Documents", "Coding"]

// FilePeek.h: what the preview pane shows for a file, read off the UI thread.
struct Peek { enum Type { None, Image, Text, Markdown, Folder, Other } type; QString text; QSize imageSize;
              qint64 size; QDateTime modified; QStringList children; int childCount; };
Peek peekFile(const QString &path, int maxTextBytes = 16 * 1024);

// RecentFiles.h (win): %APPDATA%\Microsoft\Windows\Recent\*.lnk, resolved on a worker thread.
class RecentFiles : public QObject {
    explicit RecentFiles(QObject *parent = nullptr);
    void refresh();                   // async
    QList<Item> items() const;        // newest first, Folder/File items, missing targets dropped
signals: void changed();
};
```

### apps

```cpp
// Apps.h: everything in shell:AppsFolder (classic shortcuts and packaged apps), on a worker thread.
class Apps : public QObject {
    explicit Apps(QObject *parent = nullptr);
    void refresh();                   // async; also on its own when the Start menu folders change
    QList<Item> items() const;        // kind App, key "app:<parsing name>", target = parsing name,
                                      // icon "image://appicon/<parsing name, percent-encoded>", keywords from the description
signals: void changed();
};

// AppIcons.h: QQuickAsyncImageProvider for "image://appicon/<id>" and "image://fileicon/<path>",
// sizes snapped to 16/20/24/32/48/64/96/256 (copied and adapted from wintuck's AppIcons).

// Launcher.h: opening things. All return false on failure and never block the UI
// thread for long (ShellExecuteEx with SEE_MASK_ASYNCOK or a worker).
namespace Launcher {
bool openApp(const QString &parsingName, bool admin = false);   // shell:AppsFolder\<id>, "runas" for admin
bool openPath(const QString &path);                              // default verb
bool openWith(const QString &path);                              // the Open with dialog
bool showInFolder(const QString &path);                          // Explorer with the item selected
bool openAppLocation(const QString &parsingName);                // the shortcut's folder, or the package's
bool openUri(const QString &uri);                                // ms-settings:, https:
bool openInTerminal(const QString &folder);                      // wt -d, else cmd
bool openInVSCode(const QString &folder);                        // code, if installed
void copyText(const QString &text);
}
```

### system

```cpp
// SystemInfo.h: the start page's profile card.
struct Profile { QString displayName, userName, machine, edition, version; QString picturePath; };
Profile readProfile();                 // account picture via SHGetUserPicturePathEx (shell32 #810) or AccountPictures
struct Stats { qint64 uptimeMs; QString network; quint64 memUsed, memTotal; quint64 diskFree, diskTotal;
               int battery = -1; bool charging = false; };   // battery -1: no battery (desktop)
Stats readStats();                     // cheap enough to call every few seconds

// Windows.h: open top-level windows, wintuck's filter (visible, not tool windows, not cloaked).
QList<Item> openWindows();             // kind Window, key "window:<hwnd hex>", title, data.app, icon image://appicon/...
bool switchToWindow(HWND h);           // restore if minimized, bring to front
bool closeWindow(HWND h);              // WM_CLOSE

// SettingsPages.h: the bundled list (settings-pages.json as a resource).
QList<Item> settingsPages();           // kind Setting, key "setting:<uri>", keywords
QList<Item> systemCommands();          // kind System; data.confirm for restart, shutdown, signout, emptybin

// Power.h
bool runSystemCommand(const QString &name);   // lock sleep restart shutdown signout emptybin
```

### preview

```cpp
// Thumbs.h: QQuickAsyncImageProvider "image://thumb/<path>" via IShellItemImageFactory (large thumbnail).
// DwmThumb.h: a live DWM thumbnail of a window drawn into a rect of Pocket's window.
class DwmThumb : public QObject {
    explicit DwmThumb(QWindow *dest, QObject *parent = nullptr);
    void show(HWND source, const QRect &rectInDest);   // physical px; keeps aspect, fits
    void hide();
};
// PreviewHost.h: a registered preview handler (IPreviewHandler) for a file, in a borderless
// top-level window owned by Pocket's window, kept over the pane's rect. Handlers load off the
// UI thread where possible; a timeout falls back (failed signal) so the pane shows the thumbnail.
class PreviewHost : public QObject {
    explicit PreviewHost(QWindow *owner, QObject *parent = nullptr);
    static bool hasHandler(const QString &path);
    void show(const QString &path, const QRect &rectInOwner);
    void hide();
signals: void ready(); void failed();
};
```

### url, emoji, clipboard

The headers are the contracts: `src/core/Url.h`, `src/core/Favicons.h`,
`src/core/Emoji.h`, `src/win/ClipboardHistory.h`. The new kinds (Url, Emoji,
Clip), their keys, data and actions are in `Item.h` and `Actions.cpp`.

Ranking a Url: `urlItem` is a parsed item. A strong one is always the top
hit (like a calculation, unless a calculation or conversion took it); a weak
one ranks in the Web section above "Search the web", and is the top hit only
when nothing else matched. Emoji and Clip items never go through `rank`:
the integrator shows them in their own views, `e ` and `:` at the start of
the query.

## Rules for every area

- Match the existing code: C++20, Qt types, `QStringLiteral`, comments that say *why* in
  plain sentences (see `src/win/Surface.cpp`), no emoji.
- Core (`src/core`) never includes `<windows.h>` or Qt Quick.
- No blocking work on the UI thread: COM shell calls, file system walks and network go
  to a worker (QThread / QtConcurrent / std::thread with queued signals back).
- COM on a worker: `CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)` once per thread.
- Tests are Qt Test executables registered with `add_test`; `build.cmd test` builds and runs them all.
