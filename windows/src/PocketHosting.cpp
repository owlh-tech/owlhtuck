#include "PocketHosting.h"

#include "win/Instance.h"

#include <QDebug>
#include <QQmlEngine>

PocketHosting::PocketHosting(Events ev) : m_ev(std::move(ev)) {}

PocketHosting::~PocketHosting()
{
    drop();
}

void PocketHosting::setWanted(bool on, bool motion, bool stashing)
{
    m_wanted = on;
    m_motion = motion;
    m_stashing = stashing;
    if (!on) {
        drop();
        return;
    }
    if (m_pocket) m_pocket->setMotion(motion);
    else ensure();
}

void PocketHosting::toggle(HMONITOR monitor)
{
    if (!m_wanted) return;
    if (Instance::standaloneRunning()) {
        drop();
        Instance::send(QStringLiteral("toggle"));
        return;
    }
    if (ensure()) m_pocket->toggleOn(monitor);
}

// Made here, unless a standalone pocket.exe already runs (then it stays off
// and the button goes to that one).
bool PocketHosting::ensure()
{
    if (m_pocket) return true;
    if (!m_wanted || Instance::standaloneRunning()) return false;
    m_engine = std::make_unique<QQmlEngine>();
    if (m_ev.engineMade) m_ev.engineMade(m_engine.get());
    m_pocket = std::make_unique<Pocket>(m_engine.get(), this);
    m_pocket->setMotion(m_motion);
    qInfo() << "pocket: hosted";
    return true;
}

// Its hotkey and its windows go with it.
void PocketHosting::drop()
{
    if (!m_pocket) return;
    m_pocket.reset();
    m_engine.reset();
    qInfo() << "pocket: no longer hosted";
}

// The Start button and the hotkey both come here; only "cursor" listens to
// what was asked (a click on a rail is on that rail's monitor anyway).
HMONITOR PocketHosting::monitorFor(HMONITOR asked)
{
    if (m_screen == u"primary") return nullptr;
    if (m_screen == u"cursor" || m_screen.isEmpty()) {
        if (asked) return asked;
        POINT p{};
        return GetCursorPos(&p) ? MonitorFromPoint(p, MONITOR_DEFAULTTONEAREST) : nullptr;
    }
    return m_ev.monitorByKey ? m_ev.monitorByKey(m_screen) : nullptr;
}

void PocketHosting::showWindow(HWND h)
{
    if (m_ev.show) m_ev.show(h);
}

void PocketHosting::stashWindow(HWND h, bool left)
{
    if (m_ev.stash) m_ev.stash(h, left);
}
