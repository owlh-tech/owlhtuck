#pragma once

#include <QString>

// Start with Windows: a value under HKCU\...\CurrentVersion\Run.
namespace Autostart {

bool isOn();
void set(bool on, const QString &exePath);

} // namespace Autostart
