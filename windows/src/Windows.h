#pragma once

#include <QHash>
#include <QMap>
#include <QSet>
#include <QString>
#include <QVariant>
#include <functional>
#include <utility>
#include <windows.h>

class SideThread;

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

    // The shell's Apps folder can take seconds to name an app the first
    // time it is asked. With these, names are looked up on `side`, waited
    // for only a moment: a name that takes longer is empty in that
    // snapshot, and `named` is called once it is here (`later` runs a
    // function on this object's own thread). Without, they are looked up
    // in place.
    using Later = std::function<void(std::function<void()>)>;
    void setLookups(SideThread *side, Later later, std::function<void()> named);

    // { clients: [...], monitors: [...], active: hwnd | "" }. A client:
    //   { addr, cls, exe, app, appId, procAppId, title, at: [x, y], size: [w, h],
    //     normal: { x, y, w, h }, maximized, minimized, fullscreen,
    //     monitor, cloaked, eligible, resizable, dialog, topmost, stashed,
    //     order }
    // `dialog`: a dialog or settings-style window (dialogLike), which the
    // service never stashes on its own and never gives a stage; neither one
    // that is `topmost` (always on top: a picture-in-picture, a mini player).
    // `appId` is the AppUserModelID the window names, if any (a packaged
    // app's frame, an installed web app); `procAppId` its process's, if it
    // is packaged (Windows Terminal, new Teams). `order` is the z-order, 0 on top. `normal` is the restored rect (the
    // one a maximized or minimized window comes back to).
    QVariantMap snapshot(const QSet<HWND> &stashes);
    // Peek: resting on a window's taskbar thumbnail shows that window alone
    // and turns every other one to glass. Off: the windows snapshot() lists
    // are kept out of that (DWMWA_EXCLUDED_FROM_PEEK, which Windows takes
    // from us for another app's window; DWMWA_DISALLOW_PEEK it accepts and
    // ignores), so resting there changes nothing; on: they get it back.
    void setPeek(bool on);

    // [{ id, name, key, label, x, y, w, h, work: {x, y, w, h},
    //    base: {x, y, w, h}, dpi, primary }]. `base` is the work area without
    // our own gutters. `id` (and `name`) is the GDI device name
    // (`\\.\DISPLAY1`), which can change when monitors come and go; `key`
    // stays the same for the same monitor (its device path), and `label` is
    // its name for people ("DELL U3419W", or "Display N").
    QVariantList monitors() const;
    // A monitor changed: `key` and `label` are looked up again.
    void forgetMonitorNames() { m_names.clear(); }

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

    // A dialog or a settings-style window, as far as its styles tell: it has
    // a title bar (WS_CAPTION) and is no tool window and not always on top
    // (a picture-in-picture, a mini player). With an owner (realOwner) it
    // is one only if it is of the dialog class (#32770: message boxes,
    // property sheets, file dialogs) or modal (its owner is disabled while
    // it is up): an app's palettes and floating document windows are owned
    // too, and are the app's to place. Without one, if it has no maximize
    // button: the old control panels and the settings windows apps build
    // themselves, whether or not their frame can be dragged. Menus,
    // tooltips and popups have no title bar; an app whose main window is a
    // dialog gives it a maximize button, and then it is a window like any
    // other.
    static bool dialogLike(HWND h);
    // The window that owns `h`, if it is one that can be seen: visible and
    // with a size. A hidden one (the application window Delphi programs own
    // every form with) is no owner to go by.
    static HWND realOwner(HWND h);
    // What the service needs to centre a dialog (StashService's Dialogs):
    // { exe, x, y, w, h (visible bounds), monitor, movable }, or empty when
    // the window is gone, hidden, minimized or maximized. `movable`: not
    // hung, and not elevated above us (Windows refuses those moves).
    QVariantMap dialog(HWND h);
    // Move only: the window's visible bounds get their top left corner at
    // (x, y), its size is not touched and nothing is activated or restacked.
    // Posted, so a busy app can't hold us up.
    static void moveOnly(HWND h, int x, int y);

    // Our gutters' AppBars, by monitor id: (left, right). So each monitor's
    // `base` can add its own back.
    void setAppBarRects(const QMap<QString, std::pair<RECT, RECT>> &bars) { m_bars = bars; }
    // The monitor with that GDI device name, or null.
    static HMONITOR monitorById(const QString &id);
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
    // The window rect for visible bounds: plus the window's frame margins.
    RECT outer(HWND h, const RECT &visible);

private:
    // aumid: the AppUserModelID of a packaged app's process (Windows Terminal).
    struct Proc { QString exe, app, aumid; bool elevated = false; };
    QString appName(const QString &aumid);
    Proc procOf(DWORD pid);
    RECT margins(HWND h);
    RECT normalRect(HWND h, const WINDOWPLACEMENT &wp);
    void setNormal(HWND h, const RECT &visible, UINT showCmd);

    bool m_selfElevated = false;
    QHash<DWORD, Proc> m_procs;
    QHash<HWND, RECT> m_margins;        // last frame margins seen in the normal state
    QHash<HWND, QString> m_appIds;      // the AppUserModelIDs windows have named
    bool m_peek = true;
    QSet<HWND> m_noPeek;                // windows told to stay out of Peek (setPeek)
    QHash<QString, QString> m_appNames; // AppUserModelID -> the app's name in Start (empty: none)
    QSet<QString> m_naming;             // ... being looked up on m_side
    SideThread *m_side = nullptr;
    Later m_later;
    std::function<void()> m_named;
    QMap<QString, std::pair<RECT, RECT>> m_bars;
    // GDI device name -> { key, label }. Asked for every snapshot, and the
    // lookup goes through the display configuration, so it is kept until a
    // display changes (or a monitor turns up that it doesn't know).
    struct Names { QString key, label; };
    mutable QHash<QString, Names> m_names;
    void loadMonitorNames() const;
    QList<HWND> m_backdrops;
};
