#pragma once

#include <QString>

// The standalone pocket.exe, as other processes see it: a hidden window of
// class "PocketApp" that takes commands (toggle, show, hide, quit,
// search <text>) by WM_COPYDATA. A second pocket.exe forwards its command to
// it, and a host (wintuck) checks for it so two Pockets never run at once.
namespace Instance {

constexpr const wchar_t *kAppClass = L"PocketApp";
constexpr unsigned long kCommandData = 0x706f636b;   // "pock", COPYDATASTRUCT.dwData

bool standaloneRunning();

// Hands a command to the running pocket.exe; false if none runs. The caller
// should hold the user's input (a click, a key): the right to take the
// focus is passed on with it.
bool send(const QString &command);

} // namespace Instance
