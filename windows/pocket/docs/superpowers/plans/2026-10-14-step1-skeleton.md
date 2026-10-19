# Pocket step 1: Skeleton Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A `pocket.exe` that lives in the tray, opens a centered 880 x 560 Fluent-dark window on Ctrl+Shift+Space with a focused search box, and closes the way SPEC.md says.

**Architecture:** A static library `pocket` (C++ core, Win32 wrappers, the `Pocket` QObject and a QML module `Pocket`) and a thin exe `pocket-app` that adds single instance, tray and autostart. Pocket's own window is a frameless transparent QML `Window` with a native `Surface` (copied from wintuck) behind it. Core logic that needs no UI (settings, hotkey parsing) lives in `src/core` and has Qt Test unit tests.

**Tech Stack:** C++20, Qt 6.10.3 MSVC (Core, Gui, Widgets, Qml, Quick, Test), CMake + Ninja, MSVC Build Tools 2022, Win32/DWM.

**Spec:** `SPEC.md` (sections "Stack", "Project layout", "The window", "Look and feel", "Standalone and hosted", "Settings and state", "First version" step 1).

## Global Constraints

- `QT_ENABLE_HIGHDPI_SCALING=0`; every QML size goes through `px()` (monitor DPI / 96).
- `QQuickWindow::setGraphicsApi(QSGRendererInterface::Software)`.
- Pocket never includes a wintuck header. Copied code is adapted, not shared.
- No emoji. Glyphs are Segoe Fluent Icons code points.
- Dark only. Tokens from wintuck's `Theme.qml` plus the table in SPEC.md "Look and feel".
- Settings `%APPDATA%\pocket\settings.json`; state and log in `%LOCALAPPDATA%\pocket\`.
- Window ~880 x 560 logical px, top edge at ~18% of the primary work area height, horizontally centered.
- Open: 150 ms fade + 8 px slide down, ease-out; close is the reverse; no motion when Windows animations are off (or the host's `motion` is off).

## Review Focus

1. **Hotkey already taken** (PowerToys, another app): registration fails. Expect a log line naming the hotkey and the app still running from the tray, not a crash or silent nothing. Test: `parseHotkey` rejects garbage so a bad setting never registers a half-hotkey; the failure path logs.
2. **Malformed or missing settings.json** (hand-edited, half-written while watched): expect defaults for any missing or wrong-typed key, never a crash. Test in `tst_settings`.
3. **Second `pocket.exe` start with no running instance but a command** (`pocket.exe toggle` at login before the first is up): expect it to start normally rather than exit silently. Covered in `main.cpp` (a command with nothing to receive it starts Pocket and runs the command).
4. **Focus stolen during the open animation** (a window grabs focus right as Pocket shows): expect Pocket to close only after it had been active, not flicker shut on show. Covered by the `wasActive` guard in `PocketWindow.qml`.
5. **DPI other than 100%** (150% laptop): expect the window to be 880 x 560 *logical*, i.e. 1320 x 840 physical, centered. Covered by computing scale from the primary monitor's DPI at each open.

---

## File structure

```
CMakeLists.txt            pocket (static lib + QML module Pocket), pocket-app, pocket-tests
build.cmd                 vcvars64, CMake, Ninja, windeployqt first time; runs tests with `build.cmd test`
.gitignore
src/core/Settings.h/.cpp  settings.json: defaults, load, watch, write one key
src/core/Hotkey.h/.cpp    parse "ctrl+shift+space" into a neutral struct
src/win/Surface.h/.cpp    native material window (copied from wintuck, class renamed)
src/win/Desktop.h/.cpp    primary work area + DPI, accent colour, transparency, animations on, take focus
src/win/HotkeyWin.h/.cpp  RegisterHotKey on a message-only window
src/win/Autostart.h/.cpp  HKCU Run key
src/ui/Pocket.h/.cpp      the public object: toggle/show/hide, setHotkey, QML-facing properties
src/app/main.cpp          single instance + forwarding, log, tray, autostart
src/app/pocket.manifest   PerMonitorV2, as wintuck's
qml/Theme.qml             singleton tokens
qml/PocketWindow.qml      the window: search box, body (start/search placeholder + preview pane), footer
qml/KeyCap.qml            small key hint
tests/tst_core.cpp        Settings + Hotkey tests
```

### Interfaces

```cpp
// src/core/Hotkey.h
struct HotkeySpec { bool ctrl=false, shift=false, alt=false, win=false; QString key; }; // key: "space", "a".."z", "0".."9", "f1".."f24", "enter", "tab", "esc"...
std::optional<HotkeySpec> parseHotkey(const QString &spec);   // case and spaces ignored; needs >=1 modifier and exactly one key

// src/core/Settings.h
class Settings : public QObject {           // Q_OBJECT
public:
    explicit Settings(const QString &path, QObject *parent = nullptr);   // loads now, watches the file
    QString hotkey() const;        // "ctrl+shift+space"
    QString homeCurrency() const;  // "SEK"
    QString webSearch() const;     // "https://www.google.com/search?q=%s"
    int recentCount() const;       // 5
    bool autostart() const;        // false
    QString path() const;
    void setValue(const QString &key, const QJsonValue &v);  // writes the file, keeps other keys
signals:
    void changed();
};

// src/ui/Pocket.h (per SPEC "Standalone and hosted")
struct PocketHost { virtual ~PocketHost() = default; virtual void showWindow(HWND) = 0; virtual void stashWindow(HWND, bool left) = 0; };
class Pocket : public QObject {
    Q_PROPERTY(bool open READ isOpen NOTIFY openChanged)
    Q_PROPERTY(qreal scale ...)  Q_PROPERTY(QRect area ...)          // primary work area, physical px
    Q_PROPERTY(QColor accent ...) Q_PROPERTY(bool transparency ...) Q_PROPERTY(bool motion ...)
    Q_PROPERTY(QString hotkeyText ...)                               // "Ctrl Shift Space"
public:
    explicit Pocket(QQmlEngine *engine, PocketHost *host = nullptr);
    Q_INVOKABLE void toggle(); Q_INVOKABLE void show(); Q_INVOKABLE void hide();
    void setHotkey(const QString &spec);
    void setMotion(bool on);       // the host's own motion switch
    Settings *settings() const;
    Q_INVOKABLE void takeFocus(QObject *window);   // QML calls after showing
};
```

## Tasks

### Task 1: Build skeleton and core tests

- [ ] Write `tests/tst_core.cpp` with the cases below; `CMakeLists.txt` with the three targets; `build.cmd` (`build.cmd test` runs ctest after building).
- [ ] Run `build.cmd test`; expect link failures for the missing core functions.
- [ ] Implement `Hotkey` and `Settings`.
- [ ] Run `build.cmd test`; expect all pass.

```cpp
void parsesDefault() { auto h = parseHotkey("ctrl+shift+space"); QVERIFY(h); QVERIFY(h->ctrl && h->shift && !h->alt && !h->win); QCOMPARE(h->key, "space"); }
void ignoresCaseAndSpaces() { auto h = parseHotkey(" Alt + Space "); QVERIFY(h && h->alt); QCOMPARE(h->key, "space"); }
void rejectsGarbage() { QVERIFY(!parseHotkey("")); QVERIFY(!parseHotkey("space")); QVERIFY(!parseHotkey("ctrl+")); QVERIFY(!parseHotkey("ctrl+a+b")); QVERIFY(!parseHotkey("ctrl+banana")); }
void settingsDefaultsWhenMissing() { Settings s(dir + "/none.json"); QCOMPARE(s.hotkey(), "ctrl+shift+space"); QCOMPARE(s.homeCurrency(), "SEK"); QCOMPARE(s.recentCount(), 5); QVERIFY(!s.autostart()); }
void settingsDefaultsWhenMalformed() { write("{ not json"); Settings s(path); QCOMPARE(s.hotkey(), "ctrl+shift+space"); }
void settingsWrongTypesFallBack() { write(R"({"recentCount":"many","autostart":"yes","hotkey":3})"); ... defaults }
void settingsReadsValues() { write(R"({"hotkey":"alt+space","homeCurrency":"eur","recentCount":8})"); ... "alt+space", "EUR", 8 }
void setValueKeepsOtherKeys() { write(R"({"hotkey":"alt+space","custom":1})"); s.setValue("autostart", true); reread file: custom==1, autostart==true, hotkey kept }
```

### Task 2: Window, surface, theme, hotkey, focus

- [ ] Copy `Surface` from wintuck into `src/win`, rename the window class to `PocketSurface`.
- [ ] `Desktop`: `primaryWorkArea()`, `primaryScale()` (`GetDpiForMonitor`/96), `accentColor()` (`HKCU\...\Explorer\Accent\AccentPalette` entry 1, fallback `#60cdff`), `transparencyOn()`, `animationsOn()` (`SPI_GETCLIENTAREAANIMATION`), `takeFocus(HWND)` (restore, `SetForegroundWindow`, else the unassigned-key trick from wintuck's `Windows::focus`).
- [ ] `HotkeyWin`: message-only window, `RegisterHotKey(MOD_NOREPEAT|...)`, emits `pressed`; logs a warning when registration fails.
- [ ] `Pocket` + `PocketWindow.qml` + `Theme.qml`: window per "The window"; search box (Display 20 px, search glyph U+E721, hotkey keycaps on the right); body that is an empty start area with the box empty and a results area + fixed 42 % preview pane ("Nothing selected") with text; footer key hints. Esc clears, else closes. Closes on deactivation once it has been active. Open/close motion.
- [ ] Verify by building, starting `build\pocket.exe`, pressing the hotkey, and screenshotting.

### Task 3: Standalone app

- [ ] `main.cpp`: mutex `Local\pocket-single-instance`; `PocketHost` message window class receives `WM_COPYDATA` commands `toggle|show|hide|quit`; a second start forwards (calling `AllowSetForegroundWindow` on the first's pid) and exits; a command with nothing running starts Pocket and runs it.
- [ ] Tray (`QSystemTrayIcon`): Open Pocket, Settings file, Start with Windows (checkable), Quit. Autostart follows the `autostart` setting; the tray item writes the setting.
- [ ] Log to `%LOCALAPPDATA%\pocket\pocket.log`.
- [ ] Verify: `pocket.exe toggle` from a second shell opens it; `pocket.exe quit` quits.

Commits happen only when the user asks (the project is not a git repository yet).
