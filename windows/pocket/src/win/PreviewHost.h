#pragma once

#include <QObject>
#include <QPointer>
#include <QRect>
#include <QString>
#include <QWindow>
#include <memory>
#include <windows.h>

class OverlayWindow;
class QTimer;
struct PreviewWorker;

// A file's registered preview handler (IPreviewHandler), the same ones
// Explorer's preview pane uses, drawn over a rectangle of Pocket's window.
//
// The handler draws into a borderless top-level window (an OverlayWindow)
// kept over the pane's rect: a child window would never show inside
// Pocket's layered window. That window belongs to the handler's thread and
// is deliberately not owned by Pocket's window, because a cross-thread owner
// would attach the two threads' input queues; it is raised over Pocket's
// window instead, and hides while Pocket's window fades.
//
// Handlers are created out of process where they allow it (prevhost.exe,
// the surrogate Explorer uses), so one that crashes takes down only that
// process. The handler is driven from a thread of its own with an STA
// message loop, which also owns the host window: one that hangs freezes
// that thread, never Pocket's UI. A load that takes longer than the timeout
// reports failed(), so the pane can fall back to the thumbnail; a thread
// that stays stuck is abandoned and the next show starts a fresh one.
class PreviewHost : public QObject
{
    Q_OBJECT
public:
    explicit PreviewHost(QWindow *owner, QObject *parent = nullptr);
    ~PreviewHost() override;

    // Whether the file's type has a registered preview handler.
    static bool hasHandler(const QString &path);
    // The handler's CLSID ("{...}"), empty when there is none.
    static QString handlerClsid(const QString &path);

    // Loads the file's handler over rectInOwner (physical pixels, in the
    // owner's client area). ready() or failed() follows, always
    // asynchronously. Showing the same file again only moves it.
    void show(const QString &path, const QRect &rectInOwner);
    // Unloads the handler and hides the window.
    void hide();

    void setTimeout(int ms) { m_timeoutMs = ms; }
    int timeout() const { return m_timeoutMs; }
    // The file being shown or loading; empty when hidden.
    QString path() const { return m_path; }
    bool isReady() const { return m_state == Ready; }
    HWND hostWindow() const;

signals:
    void ready();
    void failed();

private:
    friend struct PreviewWorker;
    enum State { Idle, Loading, Ready, Failed };

    void startWorker();
    void stopWorker(bool wait);
    void finished(int gen, bool ok);
    void timedOut();

    QPointer<QWindow> m_owner;
    HWND m_o = nullptr;
    std::shared_ptr<PreviewWorker> m_worker;
    OverlayWindow *m_overlay = nullptr;
    QTimer *m_timer = nullptr;
    int m_timeoutMs = 1500;
    int m_gen = 0;
    State m_state = Idle;
    QString m_path;
};
