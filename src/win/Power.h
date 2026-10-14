#pragma once

#include <QString>

// Runs a system command by name: lock, sleep, restart, shutdown, signout,
// emptybin (the targets of systemCommands() in SettingsPages.h). Asks
// nothing: Pocket's own UI confirms the ones marked data.confirm before
// calling this. False for an unknown name or when Windows refused.
//
// emptybin runs on a thread of its own (a full bin can take a while), so
// its true means started, not done.
bool runSystemCommand(const QString &name);
