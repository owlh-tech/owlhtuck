#pragma once

#include <QString>
#include <QVariantList>
#include <atomic>
#include <functional>
#include <thread>
#include <vector>
#include <windows.h>

// Unread counts from the taskbar (setting `badges`). Windows has no public
// API for another app's badge, but the taskbar's UI Automation tree shows
// what an app said about its overlay icon: each button
// (Taskbar.TaskListButtonAutomationPeer, under Shell_TrayWnd and every
// Shell_SecondaryTrayWnd) has the app's AppUserModelID in its AutomationId,
// the app and its window count in its Name, and the overlay's description
// in its HelpText ("1 objekt, status Tillgänglig" from Teams with one
// unread chat). BadgeText.h reads those.
//
// The buttons are read on a thread of this object's own, in the
// multithreaded apartment and with no windows, as UI Automation clients
// should be: never on the Qt thread, whose windows the taskbar may ask
// things of in turn, and never for long (the calls time out). Every 2 s
// while switched on; `changed` is called on that thread, only when what
// the buttons say has changed, with [{ appId, name, badge }] ("" for no
// badge), one per app. A taskbar that is restarting, or a read that fails,
// is skipped quietly and read again next time.
class TaskbarBadges
{
public:
    explicit TaskbarBadges(std::function<void(const QVariantList &)> changed);
    ~TaskbarBadges();
    TaskbarBadges(const TaskbarBadges &) = delete;
    TaskbarBadges &operator=(const TaskbarBadges &) = delete;

    // On: read now and every 2 s. Off: stop, and forget the last read, so
    // the next switch on reports afresh.
    void setOn(bool on);

    struct Button {
        QString appId, name, badge;
        bool operator==(const Button &) const = default;
    };

private:
    void loop();

    std::function<void(const QVariantList &)> m_changed;
    std::atomic<bool> m_on{ false }, m_stop{ false };
    std::atomic<bool> m_fresh{ false };    // switched on: report the next read even if unchanged
    HANDLE m_wake = nullptr;
    std::thread m_thread;
};
