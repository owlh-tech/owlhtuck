#pragma once

#include <mutex>
#include <unordered_map>
#include <windows.h>

// The windows Clips draws stashes' strips in (Clips.h), and which stash
// each one stands for. The pointer on such a strip is on that stash: the
// hooks ask here what a window of ours under the pointer means. Only a
// strip at rest counts; one that is sliding says nothing. Any thread.
namespace ClipHosts {

struct Entry { HWND stash; bool rest; };

inline std::mutex &lock() { static std::mutex m; return m; }
inline std::unordered_map<HWND, Entry> &all() { static std::unordered_map<HWND, Entry> m; return m; }

inline void put(HWND host, HWND stash, bool rest)
{
    std::lock_guard<std::mutex> g(lock());
    all()[host] = { stash, rest };
}
inline void drop(HWND host)
{
    std::lock_guard<std::mutex> g(lock());
    all().erase(host);
}
// The stash whose strip at rest `host` shows; null for any other window.
inline HWND stashOf(HWND host)
{
    std::lock_guard<std::mutex> g(lock());
    auto it = all().find(host);
    return it != all().end() && it->second.rest ? it->second.stash : nullptr;
}

} // namespace ClipHosts
