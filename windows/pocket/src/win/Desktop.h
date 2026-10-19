#pragma once

#include <QColor>
#include <QRect>
#include <windows.h>

// What Pocket asks of the desktop: where to sit, at what scale, in which
// colours and with or without motion, and how to take the focus.
namespace Desktop {

QRect primaryWorkArea();     // physical px
qreal primaryScale();        // the primary monitor's DPI / 96
QColor accentColor();        // the dark theme's accent (Fluent's AccentLight2), #60cdff if unknown
bool transparencyOn();       // Personalization > Colors > Transparency effects
bool animationsOn();         // Accessibility > Visual effects > Animation effects

// Brings h to the front and gives it the keyboard. Windows lets only the
// process with the last input do that; when that isn't us, an unassigned key
// makes it so (the same trick as wintuck's Windows::focus).
bool takeFocus(HWND h);

} // namespace Desktop
