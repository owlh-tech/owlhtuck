#pragma once

#include "BrandColor.h"

#include <QHash>
#include <QSet>
#include <QString>
#include <functional>
#include <windows.h>

// Stashes' window borders in their app's own colour (BrandColor, from the
// icon AppIcons finds), drawn by Windows 11 itself (DWMWA_BORDER_COLOR): a
// 1 px line that moves, peeks and tucks with the window for free.
//
// sync() is handed the stashes after every change (Backend::setTracking),
// whether the border is where the colour goes (the setting `stashColor`),
// and the user's own colours by program
// (`borderColors`: lowercase exe -> colour), which stand over the icon's. A
// window that stops being a stash, or every window when the setting goes
// off, gets Windows' own border back. So a border never outlives tuck, the
// windows coloured are kept in a file (`save`); the next start puts back
// whatever a crash left (restore).
//
// Some apps set their own border colour now and then: Windows Terminal does
// on every activation, over ours. reassert() sets every stash's colour again;
// Backend calls it every 10 ms for a moment after each change of the
// foreground window.
class StashBorders
{
public:
    using Save = std::function<void(const QStringList &hwnds)>;
    using Overrides = QHash<QString, QColor>;
    explicit StashBorders(Save save) : m_save(std::move(save)) {}

    void sync(const QSet<HWND> &stashes, bool on, const Overrides &overrides = {});
    void reassert();
    // The colour a window's stash has, on its border or its spine: the
    // user's own for its program, else its icon's.
    QColor colourFor(HWND h);
    // Every border back to Windows' own (quit).
    void clear() { sync({}, false, m_overrides); }
    // Windows' own border on each of these (the file a crash left behind).
    static void restore(const QStringList &hwnds);

private:
    Save m_save;
    QHash<HWND, COLORREF> m_coloured;
    Overrides m_overrides;
    QHash<QString, QColor> m_byApp;   // app key (AppUserModelID or exe path) -> colour from its icon
};
