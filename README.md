<p align="center">
  <img src="macos/assets/AppIcon.png" width="112" alt="OwlhTuck icon">
</p>

<h1 align="center">OwlhTuck</h1>

<p align="center">
  <b>One window on stage. The rest wait at the edges.</b><br>
  A desktop layer for macOS and Windows that parks your other windows in the screen's side gutters,
  live and mostly off screen. Rest the pointer on one and it slides in.
</p>

<p align="center"><a href="https://owlh-tech.github.io/owlhtuck/"><b>Try it in your browser</b></a></p>

<p align="center">
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-Swift%20%2B%20AppKit-141414?logo=apple&logoColor=white">
  <img alt="Windows 11" src="https://img.shields.io/badge/Windows%2011-Qt%20%2F%20QML-141414?logo=windows11&logoColor=white">
  <img alt="Status" src="https://img.shields.io/badge/status-early%20but%20used%20daily-f7983a">
</p>

<p align="center">
  <img src="docs/assets/demo.svg" width="860" alt="A stashed window slides in when the pointer rests on it, and tucks away when the pointer goes back to the stage">
</p>

## Why

Desktops still treat every window the same: pile them up, then dig. Most of the time you work
in one window and glance at a few others: a chat, notes, a player, a mail list. OwlhTuck gives
those glances a place. The middle of the screen is the **stage**, where you work. The strips at
the sides are **gutters**, where the other windows hang, still live, with just enough showing
to recognise them. You never hunt for them, and they never cover your work unless you ask.

Inspired by Scott Jenson's talk *"Are we really going to use the same Desktop UX forever?"*
(KDE Akademy 2026) and by Stash Mode in tuck, a Hyprland setup where this behaviour was
refined over many iterations before being ported here.

## How it works

<p align="center">
  <img src="docs/assets/anatomy.svg" width="860" alt="The stage in the middle, a gutter on each side holding stashed windows, a hairline around the stage, and a stash peeking in">
</p>

- **Stash** a window and it moves into a gutter, mostly off screen. It keeps running.
- **Peek:** rest the pointer on a stash and it slides fully into view, in front.
- **Tuck:** put the pointer back on the stage and it slides back.
- **Hold:** click inside a peeking stash and it stays out while you work in it, so you can drag
  a file out of it across the stage.
- **Swap:** trade a stash with the window on the stage in one move.

The pointer decides everything. Keyboard focus never moves a window, so a stash never pops
out because an app grabbed focus. Every rule like that has a reason, written next to it in
the [spec](docs/SPEC.md).

## Platforms

| | Status | Built with | Differs from the spec |
| --- | --- | --- | --- |
| [macOS](macos/) | 0.1.4 test release, in daily use | Swift, AppKit, Accessibility API | [docs/MACOS.md](docs/MACOS.md) |
| [Windows](windows/) | 0.1.4 test release, in daily use, Windows 11 | C++, Qt 6 / QML | [docs/WINDOWS.md](docs/WINDOWS.md) |
| [Linux](linux/) | Planned | | [docs/LINUX.md](docs/LINUX.md) |

All platforms follow one shared behaviour spec, [docs/SPEC.md](docs/SPEC.md). Where a platform
can't do what the spec says, it does the closest thing and its deviation file says why.

### Highlights

- **Drag to stash.** Drag a window by its title bar to a screen edge and it lands in the gutter.
  Drag a stash onto the stage and it takes the stage.
- **Shake to clear.** Shake a window while dragging it and every other window is stashed.
- **Remembers you.** Resize a stash once and that app's stashes keep the size. Quit and restart,
  and the stashes come back where they were.
- **Several screens,** each with its own stage and gutters. Turn it off per screen.
- **Unread badges.** A stash shows its app's unread count, so a waiting chat is visible at the edge.
- **On Windows,** an optional rail across the top of the stage with open windows, network, sound,
  battery, tray and clock, and Pocket, a small launcher behind the rail's logo. Three-finger
  swipes on a Precision Touchpad stash and take out windows.
- **Settings with a live preview** of your gutters on both platforms.

## Keys

| Action | macOS | Windows |
| --- | --- | --- |
| Stash the focused window left / right | `⌘⌥H` / `⌘⌥L` | `Win+Alt+H` / `Win+Alt+L` |
| Take a stash out (it fills the stage), or leave the focused window alone on the stage | `⌘⌥Return` | `Win+Alt+Return` |
| Stash every other window | `⌘⌥M` or shake | `Win+Alt+Space` or shake |
| Swap a stash with the stage window | `⌘⌥J` or `⌘⌥`+click | `Win+Alt+J` or `Win+Alt`+click |
| Put everything back | `⌘⌥U` | `Win+Alt+U` |
| With tiling on: trade tiles with a neighbour | `⌘⌥⇧H/J/K/L` | `Win+Alt+Shift+H/J/K/L` |

## Get it

Installers are collected under [Releases](https://github.com/owlh-tech/owlhtuck/releases). They are early
test versions. The Mac one is not notarized yet: the first time, macOS blocks it and you choose "Open Anyway"
under System Settings > Privacy & Security. The Windows one is not signed yet: when Windows
warns, choose "More info", then "Run anyway".

Or build from source:

**macOS** (needs Xcode command line tools):

```sh
cd macos
swift build -c release
.build/release/OwlhTuck
```

It asks for Accessibility permission the first time and lives in the menu bar.
`scripts/make-app.sh` installs it as an app that starts at login. See [macos/README.md](macos/README.md).

**Windows** (needs MSVC Build Tools 2022 and Qt 6.5+):

```bat
cd windows
build.cmd
build\tuck-win.exe
```

It lives in the tray. See [windows/README.md](windows/README.md).

## Repository layout

```
docs/      SPEC.md, the shared behaviour spec, and one deviation file per platform
macos/     Swift package: StashCore (pure logic, unit tested) and StashApp (AppKit shell)
windows/   Qt/QML app, plus Pocket, a small Windows 11 menu
linux/     placeholder for the Linux port
```

## Contributing

Issues and ideas are welcome. If you change how something behaves, change the spec or the
platform's deviation file too, and say why. That habit is what keeps the platforms alike.

## License

© 2026 Lucas Halvarsson & Oliwer Weber. Released under the [MIT License](LICENSE): use it,
change it and share it, as long as the copyright notice comes along.

The Windows app ships Qt under the LGPL-3.0; the installer lists it and the rest in
`THIRD-PARTY-NOTICES.txt` (see `windows/README.md`).
