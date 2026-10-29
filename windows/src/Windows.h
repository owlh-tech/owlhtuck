#pragma once

#include <QHash>
#include <QSet>
#include <QString>
#include <QVariant>
#include <windows.h>

// Win32 windows: enumeration, eligibility, rects and batched moves. Nothing
// here decides anything; StashService asks and this answers or obeys.
//
// RECTS. Everything that leaves this file is in VISIBLE bounds
// (DWMWA_EXTENDED_FRAME_BOUNDS), in physical pixels. Windows 11 windows carry
// an invisible resize frame of ~7 px; it is added back only at the moment a
// window is moved, so callers never see it.
class Windows
{
public:
    Windows();

    // { clients: [...], monitors: [...], active: hwnd | "" }. A client:
    //   { addr, cls, exe, app, appId, title, at: [x, y], size: [w, h],
    //     normal: { x, y, w, h }, maximized, minimized, fullscreen,
    //     monitor, cloaked, eligible, resizable, stashed, order }
    // `appId` is the AppUserModelID the window names, if any (a packaged
    // app's frame, an installed web app). `order` is the z-order, 0 on top. `normal` is the restored rect (the
    // one a maximized or minimized window comes back to).
    QVariantMap snapshot(const QSet<HWND> &stashes);

    // [{ id, name, x, y, w, h, work: {x, y, w, h}, base: {x, y, w, h}, dpi,
    //    primary }]. `base` is the work area without our own AppBars.
    QVariantList monitors() const;

    // One batch. Each op is a map with `hwnd` and any of:
    //   show: true        restore from minimized/maximized first, no activation
    //   x, y, w, h        move (visible bounds); a minimized or maximized
    //                     window gets it as its restored rect instead
    //   keep: "min"|"max"|"hidden"
    //                     the user (or the app) just put the window in that
    //                     state, which may not have landed yet: x/y/w/h only
    //                     become its restored rect, and the state stands
    //   maximize: true    maximize afterwards (activates: only on the way out)
    //   z: "top"|"bottom" restack without activating
    //   async: true       post the move instead of waiting for the app (an
    //                     animation frame)
    // Hung windows are moved asynchronously and never shown or maximized.
    void apply(const QVariantList &ops);

    bool focus(HWND h);

    // Our AppBars, so `base` can add their space back.
    void setAppBarRects(const RECT &left, const RECT &right) { m_barL = left; m_barR = right; }
    // Our bottom-layer overlays, pushed back down after every restack.
    void setBackdrops(const QList<HWND> &hs) { m_backdrops = hs; }

    static QString hex(HWND h);
    static HWND fromHex(const QString &s);
    static bool visibleRect(HWND h, RECT &out);
    static bool isShellWindow(HWND h);
    // The top-level window under a point that can be seen there. Unlike
    // WindowFromPoint, it looks through windows that are there for hit
    // testing only: cloaked, or layered at alpha 0 (Outlook keeps one of
    // WebView2's, 364 x 684, over the right edge of the screen).
    static HWND rootAt(POINT p);
    // Explorer's taskbar: the first Shell_TrayWnd that isn't our own (Tray.h).
    static HWND explorerTray();
    static bool ownProcess(HWND h);
    // A press and release of an unassigned key (VK 0xE8): makes us the
    // process that sent the last input, and breaks up a Win key press so its
    // release doesn't open Start.
    static void sendUnassignedKey();
    // One animation frame: a window in the normal state to a new place
    // (visible bounds), posted so a slow app can't hold us up. Returns the
    // window rect posted (empty when nothing was), to tell when it landed.
    RECT step(HWND h, const RECT &visible);

private:
    struct Proc { QString exe, app; bool elevated = false; };
    Proc procOf(DWORD pid);
    RECT margins(HWND h);
    RECT normalRect(HWND h, const WINDOWPLACEMENT &wp);
    void setNormal(HWND h, const RECT &visible, UINT showCmd);
    RECT outer(HWND h, const RECT &visible);

    bool m_selfElevated = false;
    QHash<DWORD, Proc> m_procs;
    QHash<HWND, RECT> m_margins;        // last frame margins seen in the normal state
    QHash<HWND, QString> m_appIds;      // the AppUserModelIDs windows have named
    RECT m_barL{}, m_barR{};
    QList<HWND> m_backdrops;
};
