#pragma once

#include <QAbstractNativeEventFilter>
#include <QObject>
#include <QPointer>
#include <QRect>
#include <QSize>
#include <QWindow>
#include <functional>
#include <windows.h>
#include <dwmapi.h>

class QTimer;

// A native window kept exactly over a rectangle of Pocket's window.
//
// Pocket's window is a transparent layered window that Qt fills with
// UpdateLayeredWindow (software renderer). Child HWNDs inside such a window
// never show, and DWM thumbnails need a top-level destination, so the
// preview pane's native parts live in a small borderless top-level window
// that Pocket's window usually owns. Being owned keeps it above Pocket's
// window in the z-order without any work; an unowned one is raised over it
// whenever Pocket's window moves in the z-order. It never takes activation,
// so Pocket's search box keeps the keyboard.
//
// The HWND may belong to another thread (PreviewHost runs its handlers on a
// thread of their own, so a slow handler cannot freeze the UI). This object
// lives on the UI thread and only moves and shows the window, with the
// asynchronous forms of SetWindowPos and ShowWindow, so a busy owner thread
// never blocks the UI either.
class OverlayWindow : public QObject, public QAbstractNativeEventFilter
{
    Q_OBJECT
public:
    // The native window, created on the calling thread, which owns it and
    // must destroy it (DestroyWindow). Painted Pocket's solid layer
    // (DrawMode::solid()) and never activated. onSize runs on the creating
    // thread whenever the client size changes.
    static HWND create(HWND owner, std::function<void(QSize)> onSize = {});
    static void destroy(HWND h);
    // Runs fn on the thread that created h, from its message loop. False
    // (and fn dropped) when h is gone.
    static bool post(HWND h, std::function<void()> fn);

    OverlayWindow(QWindow *owner, HWND overlay, QObject *parent = nullptr);
    ~OverlayWindow() override;

    HWND hwnd() const { return m_h; }
    // The rectangle in the owner's client area, in physical pixels.
    void setRect(const QRect &rectInOwner);
    QRect rect() const { return m_rect; }
    // Whether it should show. It actually shows only while the owner is
    // visible and fully opaque (not halfway through its open or close fade).
    void setWanted(bool on);
    bool wanted() const { return m_wanted; }

    bool nativeEventFilter(const QByteArray &type, void *message, qintptr *result) override;

private:
    void follow(bool raise = false);

    QPointer<QWindow> m_owner;
    HWND m_o = nullptr;
    HWND m_h = nullptr;
    QRect m_rect;
    bool m_wanted = false;
    bool m_shown = false;
    bool m_owned = false;
};

// A live DWM thumbnail of a window, drawn into a rectangle of Pocket's
// window.
//
// Measured with tools/preview-spike (Windows 11, Qt 6.10.3, software
// renderer): DWM draws a thumbnail registered straight into Qt's layered
// window (UpdateLayeredWindow) just as into any other window, on top of the
// window's own pixels. That is the default: it moves with the window's open
// motion, needs no window of its own, and its opacity follows the window's
// fades. Should registering into the window fail, or with
// setOverlayMode(true), the thumbnail goes into an OverlayWindow sized to
// the fitted thumbnail instead.
class DwmThumb : public QObject
{
    Q_OBJECT
public:
    explicit DwmThumb(QWindow *dest, QObject *parent = nullptr);
    ~DwmThumb() override;

    // rectInDest is in physical pixels, in the destination window's client
    // area. The source's client area is fitted inside it with its aspect
    // kept and centred; it is shrunk to fit but never enlarged.
    void show(HWND source, const QRect &rectInDest);
    void hide();

    // Takes effect at the next show of a new source.
    void setOverlayMode(bool on) { m_preferOverlay = on; }
    // Whether the thumbnail is registered straight into the destination
    // window (else into the overlay).
    bool isDirect() const { return m_thumb && !m_inOverlay; }

    bool isShown() const { return m_thumb != nullptr; }
    HWND source() const { return m_source; }
    HTHUMBNAIL thumbnail() const { return m_thumb; }
    // The overlay window, once one was needed; null before.
    HWND overlay() const;
    // Where the thumbnail is drawn, in the destination's client area.
    QRect fittedRect() const { return m_fitted; }

    // The fitted rectangle for a source of size src inside box.
    static QRect fit(const QSize &src, const QRect &box);

signals:
    // The source window went away while it was shown; the thumbnail is
    // already hidden.
    void sourceClosed();

private:
    void check();
    void place();
    bool registerInto(HWND target);

    QPointer<QWindow> m_dest;
    OverlayWindow *m_overlay = nullptr;
    QTimer *m_poll = nullptr;
    HWND m_source = nullptr;
    HTHUMBNAIL m_thumb = nullptr;
    bool m_inOverlay = false;
    bool m_preferOverlay = false;
    QRect m_box;
    QRect m_fitted;
    QSize m_sourceSize;
};
