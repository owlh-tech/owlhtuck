# Pocket

A powerful menu for Windows 11. One search box that understands what you
type, a start page you can use without typing, and a preview pane built in.
It runs on its own, and wintuck can host it so it opens from the Windows logo
on wintuck's top rail.

The aim is that it feels like a menu, not a launcher. People are wary of an
empty launcher box but comfortable with the Start menu, so Pocket opens on a
page with things to click, and the search box is focused so typing works
straight away.

The clickable mockup this spec came from is `docs/mockup.html` (also at
https://claude.ai/artifact/E1gbrVP1WMNUEVsFGCpRbB). It shows the intended
look and behaviour with example data. Where the mockup and this spec
disagree, this spec wins.

## Decisions so far

| Topic | Decision |
| --- | --- |
| Position | Centered on the primary monitor. Anchoring under the rail's Windows logo may come later. |
| Hotkey | Ctrl+Shift+Space, configurable. Alt+Space stays with PowerToys Command Palette until the user switches over; then the setting changes to Alt+Space. |
| Win key | Not taken over. |
| Calculator | Math, unit conversion and currency conversion. |
| Files | Recent files, pinned folders and path browsing. No full-disk search. |
| Recent files | Windows' own recent list plus Pocket's own history, with things opened through Pocket ranked higher. |
| Settings and system | Windows Settings pages and system commands are searchable. |
| Look | wintuck's design language (see Look and feel). |
| Running | Standalone app with its own tray icon, autostart and settings. wintuck can also host it in its own process. |
| Start page | A starting point to tune once it runs, not a fixed layout. |

## Stack

The same as wintuck, so the two link together:

- C++20, Qt 6.10.3 for MSVC (Qt Quick / QML), CMake and Ninja, MSVC Build
  Tools 2022. Qt is installed with `aqtinstall` into `C:\Qt` (see wintuck's
  README).
- A `build.cmd` like wintuck's: runs `vcvars64`, CMake, Ninja, and
  `windeployqt` the first time. Release by default, `build.cmd Debug` for
  debug.
- Win32 and COM directly for everything Windows does (shell items, DWM,
  preview handlers, hooks). No .NET, no WinUI.

wintuck makes two process-wide choices that Pocket must work under, because
when hosted it runs in wintuck's process:

1. **Physical pixels.** `QT_ENABLE_HIGHDPI_SCALING=0`. Every size in QML is a
   logical size passed through a `px()` helper that scales by the monitor's
   DPI / 96.
2. **Software rendering.** `QQuickWindow::setGraphicsApi(Software)`. Overlays
   are transparent layered windows. A native "surface" window sits right
   behind each one and draws the material (acrylic with transparency
   effects on, solid `#202020` with them off) with Windows 11's own rounded
   corners and shadow. See wintuck's `src/Surface.h/.cpp`.

The standalone app makes the same choices in its own `main()`.

## Project layout

```
pocket/
  CMakeLists.txt        library target `pocket` + exe target `pocket-app`
  build.cmd
  SPEC.md
  docs/mockup.html
  src/
    core/               no Qt Quick, no UI: sources, matching, ranking, history
    win/                Win32/COM wrappers (shell items, launch, DWM, preview handlers)
    ui/                 the QML-facing objects and the window
    app/main.cpp        standalone entry: single instance, tray, autostart
  qml/                  QML module `Pocket`
  tests/                unit tests for core (matching, ranking, calculator, units, paths)
```

- `pocket` is a static library with a QML module (`qt_add_qml_module`, URI
  `Pocket`). It knows nothing about wintuck.
- `pocket-app` is the standalone executable: `pocket.exe`.
- Pocket lives in wintuck's `pocket/` folder; wintuck calls `add_subdirectory`. The
  dependency only goes one way: wintuck knows about Pocket, never the other
  way round.

### Code shared with wintuck

Pocket needs things wintuck already has: the native surface (`Surface`), app
icons (`AppIcons`), window enumeration (`Windows`) and the theme tokens
(`Theme.qml`). Pocket keeps **its own copies** of the parts it needs, adapted
to its use. Don't try to share one library between the two yet; that can come
later once both are stable. Copy from
`C:\Users\oliwer.weber\Documents\Coding\wintuck` when you need them.

## The window

- One frameless, always-on-top tool window with a native surface behind it,
  like wintuck's panels. Corner radius 8 (the surface's own).
- Fixed size: about 880 x 560 logical px. The size never changes while it is
  open.
- Centered on the primary monitor's work area, a little above the middle
  (top edge at roughly 18% of the work area height).
- Opens with a short fade and an 8 px slide down (150 ms ease-out), closes
  with the reverse. No motion when wintuck's `motion` setting is off or
  Windows' animations are off.
- Opening:
  - focuses the search box with its old text selected, so typing replaces it
  - shows the start page if the box is empty.
- Closes on:
  - Esc with an empty box
  - the hotkey again
  - a click anywhere outside it
  - losing focus to another window
  - opening something.
- Taking focus: Windows restricts which processes may call
  `SetForegroundWindow`. The hotkey path makes this allowed (the process just
  received input). From wintuck's rail click, wintuck already has
  `Backend.allowFocus`; Pocket needs the same trick in standalone mode
  (`AllowSetForegroundWindow` / the input-attach approach wintuck uses).

### Layout rule

**The layout never changes while you move the selection.** Nothing appears,
disappears, grows or shrinks because a different row is selected. The only
layout change is between the start page (empty box) and the search view
(something typed).

```
+----------------------------------------------------------------+
| key hints: Up/Down move  Enter open  Tab actions  Esc clear    |
+----------------------------------------------------------------+
|                                                                |
|   start page   OR   results list   |   preview pane (fixed)    |
|                                                                |
+----------------------------------------------------------------+
| (search icon)  search box                     Ctrl Shift Space |
+----------------------------------------------------------------+
```

The search box sits at the bottom, with the pinned tiles right above it, so
the hand starts where the most-used things are.

## Start page

Shown when the search box is empty. The search box still has focus, so typing
switches to search. Arrow keys move through the page like a menu, in the order
things sit on screen (Recent, then All apps, then the pinned grid by row), and
Enter opens the selected item. It opens on the first pinned tile.

From top to bottom:

1. **Two columns:**
   - **Left: "This PC", a profile card.**
     - The Windows account picture, large and round.
     - The display name.
     - The machine name and Windows edition and version.
     - A divider, then a quiet list:
       - uptime
       - network (connection type and SSID)
       - memory (used of total, with a thin bar)
       - disk C: free space (thin bar)
       - battery (percent and charging state, thin bar; hidden on desktops)
     - A power button in the card's top-right corner opens a small menu:
       Lock, Sleep, Restart, Shut down, Sign out.
   - **Right: "Recent".** Five rows, each with only the name and when it was
     opened ("2 min ago", "yesterday", "Mon").
2. **Pinned**, right above the search box. A grid of tiles (icon + name),
   about 8 per row at full width, with an "All apps ›" button on the section header that opens an
   alphabetical list of every app. Any item can be pinned: apps, folders,
   files, URLs, Settings pages and system commands. Order is the user's own
   (drag to reorder, or Move left / Move right in the actions). A pinned
   folder opens inside Pocket: Enter or a click browses it in the box, and
   Open in Explorer is in its actions.

   Any tile can be renamed: **F2**, or Rename in its actions, turns its name
   into a field in place (nothing else moves). Enter saves, Esc gives up, and
   an empty name goes back to the item's own; Reset name in the actions does
   that too. The name is the user's, kept apart from the item, so an app
   that renames itself or a refreshed pin never loses it. A renamed pin shows
   its name in search as well, and still matches by its own name. A pinned
   site is named by its page's title (looked up once, when it is pinned),
   not its address; the address still finds it.

The start page has no preview pane. It was tuned in the mockup to feel calm:
no tags or paths on rows, no stats bars outside the card, generous spacing.
Keep it that way.

Data sources:

- **Account picture:** `SHGetUserPicturePathEx` (shell32 ordinal 810), or the
  newest file in `%APPDATA%\Microsoft\Windows\AccountPictures`. Fall back to
  initials on an accent gradient.
- **Display name:** `GetUserNameExW(NameDisplay)`. Fall back to the user
  name.
- **Machine name and version:** `GetComputerNameExW`. The display version
  and build come from
  `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion`.
- **Stats:**
  - uptime: `GetTickCount64`
  - memory: `GlobalMemoryStatusEx`
  - disk: `GetDiskFreeSpaceExW`
  - battery: `GetSystemPowerStatus`
  - network: the WLAN API wintuck already uses.

  Refresh these every few seconds while the page is open, never while it is
  closed.

## Search

There are no modes, with two exceptions the user asked for by name: `e `
(an `e` and a space) at the start of the box opens the emoji picker, and
`:` at the start opens the clipboard history (see "Emoji and clipboard").
Otherwise every query goes to every source at once, and the shape of the
query decides what wins.

### Sources

| Source | Matches | Notes |
| --- | --- | --- |
| Calculator | queries that are arithmetic: `12*1.25 + 4`, `sqrt(2)`, `2^10`, `20% of 340`, `(3+4)*2` | Own parser (recursive descent). Never `eval` a string. Accept `,` as decimal point, `x` between numbers as multiply. |
| Units | `5 km in miles`, `5 km to mi`, `72 f in c`, and `5 km` alone (converts to a sensible default) | Length, mass, temperature, volume, area, speed, data size, time. |
| Currency | `100 usd in sek`, `100 usd` alone (converts to the home currency), `100 sek` alone (converts to EUR) | Rates from the ECB daily feed (`https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml`), fetched once a day, cached on disk, used offline. Show the rate date in the preview pane. Home currency setting, default SEK. |
| Paths | anything starting with `C:\`, `~\`, `~`, `\\server\` or `/` forms of those | Becomes inline browsing (see below). |
| Apps | names, plus words from the app's description | Everything in `shell:AppsFolder`: classic shortcuts and packaged (Store/MSIX) apps alike. |
| Windows | titles of open top-level windows, and their app names | The same filter as wintuck's rail (visible, not tool windows, not cloaked). |
| Pins | everything pinned | Pinned folders also match by their path, renamed pins by their own name, pinned sites by their address. |
| Recent | files and folders | Windows' list in `%APPDATA%\Microsoft\Windows\Recent` (`.lnk` files, resolved) merged with Pocket's own history. |
| Settings | Windows Settings pages | A bundled list of `ms-settings:` URIs with names and keywords (`bluetooth`, `display`, `night light`, ...). |
| System | Lock, Sleep, Restart, Shut down, Sign out, Empty Recycle Bin | Restart, Shut down, Sign out and Empty Recycle Bin ask first, inside Pocket. Lock runs at once. |
| Web addresses | `github.com`, `https://x.y/z`, `www.svt.se`, `localhost:3000` | "Open github.com" in the default browser. The top hit when the query is unmistakably an address; a bare `name.md` or `setup.py`, which may be a file, goes in the Web section instead. Pinning one fetches the site's icon (from the site itself, cached on disk); opening one does too. Pinning one also reads the page's title once, to name its tile. Nothing is fetched while typing. |
| Web | always last | "Search the web for ..." in the default browser. |

### Results view

1. **Top hit.** One item, larger.
   - For a calculation or conversion, it shows the answer in big digits, live
     as you type, and Enter copies the plain number.
   - Otherwise it is the best match overall.
2. **Sections in a fixed order:** Apps, Windows, Folders and files, Settings
   and system, Web. At most 4 rows each (later: "show more" per section).
   Empty sections are left out. The order never changes, so the eye learns
   where things are.
3. The matched part of each title is highlighted in the accent color.

### Matching and ranking

- **Match score** per item, case-insensitive. From best to worst:
  1. the title starts with the query
  2. a word in the title starts with it
  3. initials match (`vsc` for Visual Studio Code)
  4. the title contains the query
  5. a keyword matches
  6. the query's letters appear in order (fuzzy).
- **Usage boost:** how often and how recently the item was opened through
  Pocket (frecency), plus a strong boost for the same item chosen for the same
  query before. If you typed `te` and picked Terminal three times, `te` means
  Terminal.
- **Pins** get a small boost.
- **Top hit:**
  - a calculation or conversion always wins when the query parses as one
  - otherwise the best combined score wins, as long as it is clearly ahead
  - if nothing is clearly ahead, the best app wins.
- Results must update within one frame of a keystroke for normal queries.
  The app index, windows list, recent list and settings list live in memory.
  Anything slow (resolving `.lnk` files, icons, the currency feed) happens on
  worker threads and fills in when ready.

### Path browsing

- Typing a path lists that folder's contents, filtered by whatever follows
  the last `\`.
  - Folders come first, then files.
  - Names starting with the filter rank first.
- A breadcrumb above the list shows where you are.
- **Tab** or **`\`** on a selected folder goes into it (rewrites the box to
  that path with a trailing `\`).
- **Backspace** right after a trailing `\` goes up one level.
- **`\` in a normal search,** with a folder selected, switches into browsing
  that folder. Typing `wint`, then `\` with the wintuck folder selected,
  browses it.
- Paths under the user's home folder are shown as `~\...`.
- **Enter** opens the item. A folder opens in Explorer. A file opens with its
  default app.

### Emoji and clipboard

The two explicit commands, for things a launcher can't guess from a name:

- **`e ` and a name** shows every emoji as a grid, the best matches first,
  searched by name and CLDR keywords (`e heart`, `e thumbs`, `e party`).
  With nothing after `e `, the ones used most from Pocket come first. The
  arrows move by cell and row; Enter copies the emoji and closes Pocket.
  Base emoji only, no skin-tone variants. The data is Unicode's
  `emoji-test.txt` with CLDR's English names, bundled
  (`tools/emoji/gen.py`).
- **`:` and a filter** shows Windows' own clipboard history (the Win+V
  list), newest first, narrowed to entries whose text contains the filter.
  The preview pane shows the whole text or the picture. Enter makes the
  entry the clipboard's content again and closes Pocket; Remove from history
  is in its actions. When clipboard history is off in Windows, the one row
  says so and opens the Settings page that turns it on.

## Preview pane

The right side of the search view, about 42% of the width, **always there
while searching** (see Layout rule). It follows the selection.

| Selected | Shows |
| --- | --- |
| Image | The image, fitted. Name, folder, dimensions, size. |
| Text and code | The first part of the file in a monospace face. Name, folder, size, modified. |
| Markdown | Rendered (`QTextDocument::setMarkdown` is enough). |
| Folder | Its contents as a short list, item count. "Tab or \ goes into it" while browsing, "\ goes into it" otherwise. |
| Other files | The file's registered Windows preview handler (`IPreviewHandler`), the same ones Explorer's preview pane uses: Office documents, PDFs and so on. If there is none, the shell's large thumbnail (`IShellItemImageFactory`) and details. |
| Open window | A live thumbnail of the window (`DwmRegisterThumbnail`), app name. |
| App | Large icon, name, how often and when it was last opened. |
| Settings page | Icon, name, which page it opens. |
| System command | Icon, name, whether it asks first. |
| Calculation or conversion | The result, exactly what Enter copies, and for currency the rate and its date. |
| Web address | The site's icon, the address, what Enter opens. |
| Emoji | The emoji, large, its name and group. |
| Clipboard entry | The copied text (wrapped) or picture, when it was copied, its size. |
| Web | Browser and search engine. |
| Nothing | "Nothing selected", in the same place. |

Two technical risks to prototype early:

1. **Preview handlers in a layered window.** A preview handler needs a real
   HWND to draw into, and child windows don't show inside a layered window
   updated with `UpdateLayeredWindow`. Plan: host the handler in a small
   borderless top-level window owned by Pocket's window, kept exactly over
   the pane's rectangle, shown only while such a file is selected. Load
   handlers off the UI thread where possible; some are slow. Time out and
   fall back to the thumbnail if one takes too long or crashes.
2. **DWM thumbnails.** `DwmRegisterThumbnail` needs a top-level destination
   window and draws through DWM, so it has the same layering question. The
   same owned-window approach should work (the native surface window is a
   candidate).

## Actions

**Tab** (or **Shift+Tab**, or Right arrow at the end of the text) on any item
opens its action list in place of the results. While browsing a folder, Tab on
a folder goes into it instead, so Shift+Tab (or Right) is the way to its
actions there. Up and Down move, Enter runs, and Esc, Tab or Left goes back.

| Item | Actions |
| --- | --- |
| App | Open, Run as administrator, Open file location, Pin / Unpin, Uninstall (opens Settings) |
| Window | Switch to, Close window, Stash left / Stash right (only when hosted by wintuck) |
| Folder | Open in Explorer, Open in Terminal, Open in VS Code, Copy path, Pin / Unpin |
| File | Open, Open with…, Show in folder, Copy path, Pin / Unpin; on a picture (JPEG, PNG, BMP, GIF, TIFF) also Set as desktop wallpaper, Set as lock screen |
| Settings page | Open, Pin |
| System command | Run, Pin |
| Calculation | Copy result, Copy expression |
| Conversion | Copy result |
| Web address | Open, Copy link, Pin / Unpin |
| Pinned tile (start page) | also Rename, Reset name (once renamed), Move left / Move right |
| Emoji | Copy |
| Clipboard entry | Copy (makes it the clipboard's content), Remove from history |
| Web | Search |

The default action (what Enter does without Tab) is always the first one.

## Keys

| Key | Does |
| --- | --- |
| Ctrl+Shift+Space | Open or close (setting `hotkey`) |
| Up / Down | Move the selection. On the start page's grid, they move by row. |
| Left / Right | On the start page's grid, move by tile. In the box, move the cursor. |
| Enter | Run the default action |
| Tab | Actions; on a folder while browsing, go into it |
| Shift+Tab | Actions, always (also on a folder while browsing) |
| `\` | On a selected folder, browse it |
| Backspace after `\` | Up one folder |
| Esc | Leave the actions, else clear the box, else close |
| Ctrl+C with nothing selected in the box | Copy the top hit's result or path |

## Opening things

- **Apps.** Classic and packaged apps alike go through their shell item
  (`shell:AppsFolder\<AppUserModelID>`), so packaged apps launch properly.
  Run as administrator uses the `runas` verb.
- **Files and folders:** `ShellExecuteExW` with the default verb.
- **Windows:** restore if minimized, then bring to the front. When hosted,
  ask wintuck to put it on the stage instead, so stashed windows come out
  properly.
- **Settings:** `ms-settings:` URIs.
- **System:**
  - Lock: `LockWorkStation`
  - Sleep: `SetSuspendState`
  - Restart, Shut down, Sign out: `ExitWindowsEx`, with the shutdown
    privilege
  - Empty Recycle Bin: `SHEmptyRecycleBinW`.
- Every launch is recorded in the history (the item, the query that found it,
  and the time) for ranking and for Recent.

## Look and feel

wintuck's design language, which is Windows 11's own dark Fluent palette on
tuck's shapes. Copy wintuck's `qml/Theme.qml` as the starting point. The
values that matter:

| Token | Value |
| --- | --- |
| Surface | native acrylic, or `#202020` solid with transparency off |
| Text | `#ffffff`, secondary `rgba(255,255,255,0.786)`, tertiary `rgba(255,255,255,0.544)` |
| Hover / selected fill | `rgba(255,255,255,0.0605)` |
| Pressed fill | `rgba(255,255,255,0.0419)` |
| Divider | `rgba(255,255,255,0.0837)` |
| Border | `rgba(255,255,255,0.16)` |
| Accent | the Windows accent color (mockup uses Fluent's dark-theme `#60cdff`) |
| Radius | surface 8, controls 4 |
| Fonts | Segoe UI Variable Text (body), Segoe UI Variable Display (search box, headings), Segoe Fluent Icons (glyphs), Cascadia Mono (numbers in the card) |
| Motion | fast 150 ms, slow 320 ms, long 450 ms |

- **Selection** looks like Fluent's lists: the hover fill plus a 3 x 16 px
  accent pill on the left edge of the row. On grid tiles the pill sits along
  the bottom.
- **Icons:** app icons at the sizes apps draw them at (see wintuck's rail
  `iconSize`: snap to 16/20/24/32/48... so pixels land on pixels).
- Dark and light, following Windows mode (the taskbar's and Start's
  setting); the table gives the dark values, `qml/Theme.qml` holds both
  (Fluent's WinUI 3 theme resources; light solid `#f9f9f9`, accent
  AccentDark1 with white text on accent fills).
- No emoji anywhere in Pocket's own interface. Use Segoe Fluent Icons
  glyphs. (The emoji picker shows emoji because they are its content.)

## Standalone and hosted

**Standalone** (`pocket.exe`):

- Single instance, like wintuck (a named mutex; a second start forwards its
  arguments: `pocket.exe toggle`, `pocket.exe show`, `pocket.exe quit`).
- Tray icon with: Open Pocket, Settings file, Start with Windows (on/off),
  Quit.
- Registers its own hotkey.
- Autostart through the `Run` registry key, off by default.

**Hosted by wintuck:**

- wintuck creates Pocket in its own process from the library. Pocket shows
  no tray icon of its own.
- wintuck's setting `startButton` gets a third value, `"pocket"`. With it,
  the rail's Windows logo calls Pocket's `toggle()` instead of opening
  Command Palette.
- Pocket still owns its hotkey (one place for that logic). wintuck passes the
  setting through.
- If a standalone `pocket.exe` is already running, the hosted Pocket stays
  off and the rail button forwards `toggle` to it instead. Two Pockets never
  run at once.
- Hosted extras that only make sense with wintuck (stash actions on windows,
  "put on the stage") go through a small host interface that wintuck
  implements:

```cpp
// What a host can do for Pocket. Standalone: no host, these actions are hidden.
struct PocketHost {
    virtual ~PocketHost() = default;
    virtual void showWindow(HWND) = 0;          // bring to the stage
    virtual void stashWindow(HWND, bool left) = 0;
};

class Pocket : public QObject {
    Q_OBJECT
public:
    explicit Pocket(QQmlEngine *engine, PocketHost *host = nullptr);
    Q_INVOKABLE void toggle();
    Q_INVOKABLE void show();
    Q_INVOKABLE void hide();
    void setHotkey(const QString &spec);        // "ctrl+shift+space"
};
```

The exact shape can change. The rule doesn't: Pocket never includes a
wintuck header.

## Settings and state

- Settings: `%APPDATA%\pocket\settings.json`, read at start and watched for
  changes, like wintuck's.
  - `hotkey` (default `"ctrl+shift+space"`)
  - `homeCurrency` (`"SEK"`)
  - `webSearch` (URL template, default the browser's default engine via
    `https://www.google.com/search?q=%s` until something better is found)
  - `recentCount` (5)
  - `autostart` (false)
- State: `%LOCALAPPDATA%\pocket\`
  - `pins.json` (each pin's item, and its `name` when the user gave it one)
  - `history.json` (launches, for ranking and Recent; capped, oldest trimmed)
  - `rates.json` (currency cache)
  - `pocket.log`

## First version

Build in this order. Each step should run and be usable before the next.

1. **Skeleton.**
   - CMake library + app, `build.cmd`.
   - The window with the native surface and the theme.
   - Hotkey, open and close behavior, focus handling, tray.
2. **Apps.** Index `shell:AppsFolder` with icons; matching and ranking;
   launch; history file.
3. **Start page.** Pins (pin and unpin from actions), the profile card,
   Recent from Windows plus history, All apps list.
4. **Calculator and conversions.** Parser, units, currency with the ECB
   cache. Unit tests.
5. **Files.** Recent files in search, path browsing with its keys, pinned
   folders.
6. **Windows, Settings, System.** Open windows as results, the Settings list,
   system commands with confirmations, web fallback.
7. **Preview pane.** Fixed pane with built-in renderers (image, text,
   markdown, folder, details for non-files), then DWM thumbnails, then
   preview handlers (the risky parts, see Preview pane).
8. **Actions.** Per-kind action lists.
9. **wintuck hosting.** `add_subdirectory`, `startButton: "pocket"`, the host
   interface, the "already running standalone" check.

## Later

- Anchoring under the rail's Windows logo as an option.
- Taking over the Win key.
- Full-disk file search through the Everything SDK.
- "Show more" per result section.
- Syntax highlighting in text previews.
- A light theme.
- Sharing code with wintuck instead of copies.
