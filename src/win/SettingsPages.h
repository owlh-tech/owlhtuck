#pragma once

#include "core/Item.h"

#include <QList>

// Windows Settings pages, from the hand-written list bundled as the resource
// :/pocket/settings-pages.json. Each Item: kind Setting, key
// "setting:<ms-settings: URI>", target the URI, title the page's name as
// Windows 11 shows it ("Night light"), subtitle where it lives ("Settings >
// System > Display"), keywords its synonyms, icon "glyph:<hex>" (Segoe
// Fluent Icons). Read once and kept.
QList<Item> settingsPages();

// Lock, Sleep, Restart, Shut down, Sign out, Empty Recycle Bin. Kind System,
// key "system:<name>", target the name runSystemCommand (Power.h) takes,
// data.confirm true for the ones Pocket asks about first (restart, shutdown,
// signout, emptybin).
QList<Item> systemCommands();
