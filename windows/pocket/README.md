# Pocket

A menu for Windows 11: one search box that understands what you type, a
start page you can use without typing, and a preview pane. It runs on its
own with a tray icon, or inside wintuck, opening from the Windows logo on
the rail. What it does and why is in `SPEC.md`; how the code is cut up is
in `docs/architecture.md`.

## Build

Needs the MSVC Build Tools (2022) and Qt 6.10.3 for MSVC, installed with
`aqtinstall` into `C:\Qt` (as for wintuck):

```
pip install aqtinstall
python -m aqt install-qt windows desktop 6.10.3 win64_msvc2022_64 -O C:\Qt
```

Then `build.cmd` (Release; `build.cmd Debug` for a debug build;
`build.cmd test` also runs the unit tests). It runs `vcvars64`, CMake and
Ninja from the Build Tools, and `windeployqt` the first time. The result is
`build\pocket.exe`.

## Run

`build\pocket.exe` starts one instance and lives in the tray: **Open
Pocket**, **Settings file**, **Start with Windows**, **Quit**. A left click
on the tray icon opens and closes it.

A second start hands its command to the running one:

| Command | |
| --- | --- |
| `pocket.exe` | open |
| `pocket.exe toggle` / `show` / `hide` | open or close |
| `pocket.exe search <text>` | open with `<text>` in the box |
| `pocket.exe quit` | quit |

`POCKET_PASSIVE=1` makes it open without taking the focus (for screenshots
while you keep typing elsewhere); it then closes only by command.

Pocket is dark or light as Windows mode is (Settings > Personalization >
Colors > Choose your mode: the taskbar's and Start's setting, not the
apps'), with the accent shade Fluent uses in that mode. It reads the mode at
every open and repaints in place when Windows changes it; the tray icon is
white on a dark taskbar and black on a light one. `pocket-bench` takes
`POCKET_BENCH_LIGHT=1` (or `0`) to draw light (or dark) whatever Windows is
set to.

## Keys

| Key | |
| --- | --- |
| Ctrl+Shift+Space | open or close (setting `hotkey`) |
| Up / Down | move; on the start page's grid, by row |
| Left / Right | on the grid, by tile; Right at the end of the text opens the actions |
| Enter | the default action |
| Tab | the actions; on a folder while browsing, go into it |
| Shift+Tab | the actions, always (also on a folder while browsing) |
| F2 | on a pinned tile, rename it (Enter saves, Esc cancels, empty goes back to its own name) |
| `\` | on a selected folder, browse it |
| Backspace after `\` | up one folder |
| Esc | leave the actions, else clear the box, else close |
| Ctrl+C with nothing selected in the box | copy the top hit's result or path |

## What you can type

- An app, a window, a file you opened, a Settings page (`bluetooth`,
  `night light`), a system command (`lock`, `restart`).
- A sum: `12*1.25 + 4`, `sqrt(2)`, `2^10`, `20% of 340`, `1,5*2`.
- A conversion: `5 km in miles`, `72 f in c`, `5 km`, `100 usd in sek`,
  `100 usd` (to the home currency). Rates come from the ECB once a day and
  are cached for offline use.
- A path: `C:\`, `~\Doc`, `\\server\share\`. Folders first; Tab or `\` goes
  in, Backspace after `\` goes up.
- A web address: `github.com`, `https://x.y/z`, `localhost:3000`. Pin it
  from its actions and it gets the site's icon.
- `e ` and a name: the emoji picker. Enter copies the emoji.
- `:` and a filter: Windows' clipboard history (the Win+V list). Enter makes
  the entry the clipboard's content again.

## Settings and state

`%APPDATA%\pocket\settings.json`, read at start and whenever it changes:

| Key | Default | |
| --- | --- | --- |
| `hotkey` | `"ctrl+shift+space"` | e.g. `"alt+space"` once PowerToys' Command Palette lets go of it |
| `homeCurrency` | `"SEK"` | what `100 usd` converts to |
| `webSearch` | `"https://www.google.com/search?q=%s"` | the web fallback |
| `recentCount` | `5` | rows in Recent (0 to 20) |
| `autostart` | `false` | start with Windows |

State lives in `%LOCALAPPDATA%\pocket\`: `pins.json`, `history.json`
(what was opened, for ranking and Recent), `rates.json`, `favicons\` (site
icons), `clips\` (pictures from the clipboard history, while they are in
it) and `pocket.log`.

Recent merges Windows' own recent list with Pocket's history. If Windows'
"Show recently opened items" is off, only what you open through Pocket shows.

## In wintuck

Pocket lives in wintuck's `pocket/` folder, and wintuck links the `pocket`
library; `add_subdirectory` builds the library only. With wintuck's setting
`startButton: "pocket"`, the rail's Windows logo opens Pocket in wintuck's
own process. If a standalone `pocket.exe` is already running, wintuck
forwards to it instead, so two never run at once.

## Tests

`build.cmd test` builds and runs every suite: core (settings, hotkeys,
actions), ranking, calc, paths, apps, system and preview.
`build\preview-spike.exe` is a manual tool that shows a window thumbnail and
a preview handler over a window set up like Pocket's.
