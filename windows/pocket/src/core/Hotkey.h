#pragma once

#include <QString>
#include <optional>

// A global hotkey as the settings spell it ("ctrl+shift+space"), without
// anything Windows-specific: src/win/HotkeyWin maps it to RegisterHotKey.
struct HotkeySpec
{
    bool ctrl = false, shift = false, alt = false, win = false;
    QString key;   // lower case: "space", "a".."z", "0".."9", "f1".."f24", "enter", "tab", "esc", ...
};

// Case and spaces are ignored. Needs at least one modifier and exactly one
// key; anything else is no hotkey at all, so a typo never registers half of one.
std::optional<HotkeySpec> parseHotkey(const QString &spec);

// For the keycaps in the search box: "Ctrl Shift Space".
QString hotkeyText(const HotkeySpec &h);
