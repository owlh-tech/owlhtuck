#pragma once

#include <functional>
#include <memory>

// The Wi-Fi and Bluetooth radios, through Windows.Devices.Radios (the API
// Quick Settings' own toggles sit on). Kept apart from the Qt code: C++/WinRT
// and Qt's keyword macros do not share a translation unit well. Everything
// runs off the caller's thread; `onChange` is called from Windows' thread
// pool with the new states.
class Radios
{
public:
    // -1: no such radio, 0: off (or disabled), 1: on.
    struct State { int wifi = -1, bluetooth = -1; };

    explicit Radios(std::function<void(State)> onChange);
    ~Radios();

    void set(bool bluetooth, bool on);

private:
    struct Impl;
    std::shared_ptr<Impl> d;
};
