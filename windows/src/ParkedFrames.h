#pragma once

#include <cstdint>
#include <unordered_map>
#include <vector>

// A packaged app (Settings, To Do: anything Windows shows in an
// ApplicationFrameWindow) is not given a new window when it starts. Windows
// keeps frames around, cloaked, and uncloaks one for the app; when the app is
// closed its frame is cloaked again and kept. Such a frame is PARKED: there,
// visible by its styles, cloaked, and on no virtual desktop. A frame that is
// cloaked because its desktop is not the one showing looks the same from the
// outside (DWMWA_CLOAKED says DWM_CLOAKED_SHELL for both, measured), but it
// still belongs to a desktop. Only the virtual desktop manager tells the two
// apart, and asking it is a COM call into Explorer: never from the hook
// thread (it pumps messages there, and the WinEvent hook re-enters). So the
// asking is done by a thread of its own (ParkedProbe), and what is decided
// here is only WHEN to ask and what the answers add up to: pure, and tested
// (tests/tst_parked.cpp).
namespace Parked {

enum class Verdict {
    Gone,      // no window any more, or not cloaked: nothing to ask
    Parked,    // cloaked, and on no virtual desktop
    Placed,    // cloaked, on a desktop that is not showing
    Unknown,   // the manager could not say (Explorer restarting, say)
};

// What one look at a frame says. `cloaked`: it is a window and DWM calls it
// cloaked. `hr`, `nullId`: what IVirtualDesktopManager::GetWindowDesktopId
// answered, and whether the desktop it named is GUID_NULL. A window the
// manager does not know is TYPE_E_ELEMENTNOTFOUND (measured on a parked
// frame); any other failure says nothing about the window.
inline Verdict verdict(bool cloaked, long hr, bool nullId)
{
    constexpr long ElementNotFound = long(0x8002802BL);
    if (!cloaked) return Verdict::Gone;
    if (hr >= 0) return nullId ? Verdict::Parked : Verdict::Placed;
    return hr == ElementNotFound ? Verdict::Parked : Verdict::Unknown;
}

// The frames waiting to be looked at, and when. A frame is asked about under
// the number of its cloaking (`gen`, counted by the hook thread: a frame
// uncloaked and cloaked again is another matter, and answers to the old one
// are dropped). It counts as parked once two looks in a row, half a second
// apart, both say so: a window on its way between desktops, or a closed app
// Windows has yet to take off its desktop, must not be caught half way.
// While it is on a desktop it is looked at a few more times, further and
// further apart (Windows takes a moment to take a closed app off its
// desktop), then left until it is asked about again.
class Queue
{
public:
    using Key = std::uintptr_t;
    struct Ask { Key h; unsigned gen; };

    static constexpr long long First = 250;     // ms from the asking to the first look
    static constexpr long long Confirm = 500;   // from a look that says parked to the one that confirms
    static constexpr long long Retry = 750;     // from a look that says no to the next, doubled each time
    static constexpr int Tries = 5;             // looks that say no before it is left alone

    // Asked again under the same number while it waits: nothing changes.
    void ask(Key h, unsigned gen, long long now)
    {
        const auto it = m_at.find(h);
        if (it != m_at.end() && it->second.gen == gen) return;
        m_at[h] = Entry{ gen, now + First, 0, 0 };
    }

    // When the next look is due, or -1 with nothing waiting.
    long long next() const
    {
        long long t = -1;
        for (const auto &e : m_at)
            if (t < 0 || e.second.due < t) t = e.second.due;
        return t;
    }

    // Those due now. They stay in the queue until settled.
    std::vector<Ask> due(long long now) const
    {
        std::vector<Ask> out;
        for (const auto &e : m_at)
            if (e.second.due <= now) out.push_back({ e.first, e.second.gen });
        return out;
    }

    // What a look said. True when the frame is to be reported as parked.
    bool settle(Key h, unsigned gen, Verdict v, long long now)
    {
        const auto it = m_at.find(h);
        if (it == m_at.end() || it->second.gen != gen) return false;
        Entry &e = it->second;
        switch (v) {
        case Verdict::Gone:
            m_at.erase(it);
            return false;
        case Verdict::Parked:
            if (++e.hits >= 2) { m_at.erase(it); return true; }
            e.due = now + Confirm;
            return false;
        default:
            e.hits = 0;
            if (++e.tries >= Tries) { m_at.erase(it); return false; }
            e.due = now + (Retry << (e.tries - 1));
            return false;
        }
    }

    bool empty() const { return m_at.empty(); }

private:
    struct Entry { unsigned gen; long long due; int hits, tries; };
    std::unordered_map<Key, Entry> m_at;
};

} // namespace Parked
