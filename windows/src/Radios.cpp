#include "Radios.h"

#include <windows.h>
#include <combaseapi.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Devices.Radios.h>
#include <algorithm>
#include <mutex>
#include <thread>
#include <vector>

using namespace winrt::Windows::Devices::Radios;

struct Radios::Impl
{
    std::mutex lock;
    std::vector<std::pair<Radio, winrt::event_token>> radios;
    std::function<void(State)> onChange;

    State read()
    {
        State s;
        std::lock_guard g(lock);
        for (auto &[r, _] : radios) {
            int on = r.State() == RadioState::On ? 1 : 0;
            if (r.Kind() == RadioKind::WiFi) s.wifi = std::max(s.wifi, on);
            else if (r.Kind() == RadioKind::Bluetooth) s.bluetooth = std::max(s.bluetooth, on);
        }
        return s;
    }

    void notify()
    {
        std::function<void(State)> fn;
        { std::lock_guard g(lock); fn = onChange; }
        if (fn) fn(read());
    }
};

Radios::Radios(std::function<void(State)> onChange) : d(std::make_shared<Impl>())
{
    d->onChange = std::move(onChange);
    // The radios are free-threaded; keeping the MTA alive lets any thread
    // (ours, the pool's, Qt's) use and release them.
    CO_MTA_USAGE_COOKIE cookie;
    CoIncrementMTAUsage(&cookie);

    std::thread([d = d] {
        try {
            Radio::RequestAccessAsync().get();
            auto all = Radio::GetRadiosAsync().get();
            std::lock_guard g(d->lock);
            if (!d->onChange) return;   // already gone
            for (const Radio &r : all) {
                if (r.Kind() != RadioKind::WiFi && r.Kind() != RadioKind::Bluetooth) continue;
                std::weak_ptr<Impl> w = d;
                auto token = r.StateChanged([w](const Radio &, const auto &) {
                    if (auto d = w.lock()) d->notify();
                });
                d->radios.emplace_back(r, token);
            }
        } catch (...) {
            return;
        }
        d->notify();
    }).detach();
}

Radios::~Radios()
{
    std::lock_guard g(d->lock);
    d->onChange = nullptr;
    for (auto &[r, token] : d->radios) r.StateChanged(token);
    d->radios.clear();
}

void Radios::set(bool bluetooth, bool on)
{
    std::thread([d = d, bluetooth, on] {
        std::vector<Radio> targets;
        {
            std::lock_guard g(d->lock);
            for (auto &[r, _] : d->radios)
                if (r.Kind() == (bluetooth ? RadioKind::Bluetooth : RadioKind::WiFi)) targets.push_back(r);
        }
        for (Radio &r : targets) {
            try { r.SetStateAsync(on ? RadioState::On : RadioState::Off).get(); } catch (...) {}
        }
    }).detach();
}
