#pragma once

#include "BrandColor.h"
#include "SideThread.h"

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
//
// Reading an app's icon asks the shell and the app's own window, which can
// take long (the Apps folder the first time, a program slow to answer). With
// setLookups it is read on a side thread and waited for only a moment: a
// colour that takes longer is none for now (colourFor's is invalid, the
// border stays Windows' own), and when it is here the borders are set and
// `coloured` is called.
class StashBorders
{
public:
    using Save = std::function<void(const QStringList &hwnds)>;
    using Overrides = QHash<QString, QColor>;
    using Later = std::function<void(std::function<void()>)>;
    explicit StashBorders(Save save) : m_save(std::move(save)) {}
    // `later` runs a function on this object's own thread.
    void setLookups(SideThread *side, Later later, std::function<void()> coloured);

    void sync(const QSet<HWND> &stashes, bool on, const Overrides &overrides = {});
    void reassert();
    // The colour a window's stash has, on its border or its spine: the
    // user's own for its program, else its icon's. Invalid while the icon
    // is still being read.
    QColor colourFor(HWND h);
    // Every border back to Windows' own (quit).
    void clear() { sync({}, false, m_overrides); }
    // Windows' own border on each of these (the file a crash left behind).
    static void restore(const QStringList &hwnds);

private:
    Save m_save;
    QHash<HWND, COLORREF> m_coloured;
    Overrides m_overrides;
    // App key (AppUserModelID or exe path) -> colour from its icon; a
    // window whose app has no key goes by its own handle.
    QHash<QString, QColor> m_byApp;
    QSet<QString> m_reading;          // ... being read on m_side
    QSet<HWND> m_stashes;             // as sync last had them, for a colour that comes late
    bool m_on = false;
    SideThread *m_side = nullptr;
    Later m_later;
    std::function<void()> m_colouredLate;
};
