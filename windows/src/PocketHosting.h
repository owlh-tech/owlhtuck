#pragma once

#include "ui/Pocket.h"

#include <QString>
#include <functional>
#include <memory>
#include <windows.h>

class QQmlEngine;

// Pocket (in pocket/, a Windows 11 menu) inside tuck-win, behind the
// rail's Start button when `startButton` is "pocket".
//
// It exists only while it is wanted: it is made when the setting turns to
// "pocket" and destroyed when it turns away, because Pocket registers its
// hotkey as it is made and should hold it only then. Two Pockets never run
// at once: while a standalone pocket.exe runs, none is made here and the
// button hands `toggle` to that one instead. A standalone that starts while
// ours runs takes over at the next click (ours goes, the click goes to it).
//
// Pocket gets an engine of its own rather than tuck-win's: both register an
// image provider named "appicon", an engine keeps the first provider under a
// name and turns the next one away, and a Pocket made a second time would
// find its own old ones still there.
//
// What Pocket asks of its host (put a window on the stage, stash it) is the
// stash service's to decide, so it only goes out through the callbacks.
class PocketHosting : public PocketHost
{
public:
    struct Events {
        std::function<void(HWND)> show;
        std::function<void(HWND, bool left)> stash;
        // A monitor by its stable key (Windows::monitors' `key`); null when
        // none connected has it.
        std::function<HMONITOR(const QString &key)> monitorByKey;
        // Pocket's engine, as it is made: its texts follow the language
        // (Translations::follow).
        std::function<void(QQmlEngine *)> engineMade;
    };

    explicit PocketHosting(Events ev);
    ~PocketHosting() override;

    // From the settings: whether the Start button is Pocket's, the motion
    // switch, which Pocket follows as well as Windows' own, and whether stash
    // mode is on (Pocket offers Stash left / right only then).
    void setWanted(bool on, bool motion, bool stashing);
    // Where ours opens (`pocketScreen`): "cursor" (the monitor under the
    // pointer; the Start button's own monitor when it was clicked),
    // "primary", or a monitor's stable key (the primary while that one is
    // not connected).
    void setScreen(const QString &screen) { m_screen = screen; }
    // The Start button. Holds the user's click, so whichever Pocket opens
    // may take the focus. Ours opens on `monitor` (that rail's) or where
    // `screen` says (monitorFor); a standalone opens where it always does.
    void toggle(HMONITOR monitor = nullptr);

    void showWindow(HWND h) override;
    void stashWindow(HWND h, bool left) override;
    bool canStash() const override { return m_stashing; }
    HMONITOR monitorFor(HMONITOR asked) override;

private:
    bool ensure();
    void drop();

    Events m_ev;
    bool m_wanted = false;
    bool m_motion = true;
    bool m_stashing = false;
    QString m_screen = QStringLiteral("cursor");
    // Declared in this order so the Pocket goes before its engine.
    std::unique_ptr<QQmlEngine> m_engine;
    std::unique_ptr<Pocket> m_pocket;
};
