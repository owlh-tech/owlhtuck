#pragma once

// Start at sign-in: a value `OwlhTuck` under
// HKCU\Software\Microsoft\Windows\CurrentVersion\Run holding the quoted path
// of the running tuck-win.exe. Copied from Pocket's (pocket/src/win), which
// tuck-win doesn't include. The registry is the setting: nothing is stored.
namespace Autostart {

// On only when the value names this exe; one left by a build that has
// since moved (the old wintuck\build) reads as off.
bool enabled();
void setEnabled(bool on);

} // namespace Autostart
