#pragma once

#include <QAbstractListModel>
#include <QImage>
#include <QQuickImageProvider>
#include <QTimer>
#include <atomic>
#include <windows.h>

// The notification area, for the rail: every app's tray icon, the way
// Explorer's taskbar gets them.
//
// An app hands its icon to whatever window has the class Shell_TrayWnd
// (Shell_NotifyIcon finds it by class and sends it WM_COPYDATA). While this
// is active, tuck-win has a hidden one of its own, above Explorer's so it is
// the one found, and tells every app the taskbar was created again
// (TaskbarCreated), so they all hand their icons over afresh. Everything it
// receives also goes on to Explorer's own tray, unchanged: Explorer keeps
// the same icons (and the AppBars, whose messages travel the same way), and
// when tuck-win stops, or dies, the next message simply finds Explorer's
// window again with nothing missing.
//
// A click on an icon here goes to the app as its callback message, in the
// form its NOTIFYICON_VERSION asks for, as Explorer would send it.
class Tray : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(bool active READ active WRITE setActive NOTIFY activeChanged)
    Q_PROPERTY(int count READ count NOTIFY countChanged)

public:
    enum Role { KeyRole = Qt::UserRole + 1, TipRole, SerialRole, ShownRole };

    explicit Tray(QObject *parent = nullptr);
    ~Tray() override;

    bool active() const { return m_h != nullptr; }
    void setActive(bool on);
    int count() const { return m_count; }        // the icons shown (not hidden by their app)

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    // button: "left" | "double" | "right"; at the pointer, as Explorer does.
    Q_INVOKABLE void click(const QString &key, const QString &button);
    // Icons whose window is gone (an app that died without removing its own).
    Q_INVOKABLE void prune();

    // The icon as the app sent it, for the image provider (Qt thread only).
    QImage image(const QString &key) const;

    // Before an AppBar call of ours: Explorer only takes a bar's place (into
    // the work area) while its own tray is the one found, a moment after the
    // call, so ours stands aside for a second, then every app is asked for
    // its icons again (whatever they sent meanwhile went to Explorer alone).
    // Also called from the AppBars' thread: it moves our window from
    // there, which the Qt thread answers (it does while it waits for that
    // thread, SideThread.h).
    static void stepAside();

signals:
    void activeChanged();
    void countChanged();

private:
    struct Icon {
        QString key;
        HWND hwnd = nullptr;
        UINT id = 0;
        GUID guid{};
        bool hasGuid = false;
        UINT callback = 0;
        UINT version = 0;
        bool hidden = false;
        QString tip;
        QImage image;
        int serial = 0;
    };

    static LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp);
    LRESULT onCopyData(HWND from, const COPYDATASTRUCT *cd);
    LRESULT relay(UINT msg, WPARAM wp, LPARAM lp);
    bool notify(const void *data, size_t size);
    int find(HWND hwnd, UINT id, const GUID *guid) const;
    void remove(int row);
    void clear();
    void countMaybeChanged();
    void claim();

    std::atomic<HWND> m_h{ nullptr };   // stepAside reads it from another thread
    QList<Icon> m_icons;
    QTimer m_guard;                  // keeps our window the one apps find
    HWND m_explorer = nullptr;       // Explorer's taskbar when every app was last asked
    std::atomic<ULONGLONG> m_asideUntil{ 0 };   // standing aside for an AppBar call (stepAside)
    int m_count = 0;
    UINT m_taskbarCreated = 0;
    static Tray *s_self;
};

// "image://trayicon/<key>/<serial>": an icon of Tray's.
class TrayIcons : public QQuickImageProvider
{
public:
    explicit TrayIcons(Tray *tray) : QQuickImageProvider(QQuickImageProvider::Image), m_tray(tray) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override;

private:
    Tray *m_tray;
};
