#pragma once

#include <QColor>
#include <QRect>
#include <windows.h>

// What Pocket asks of the desktop: where to sit, at what scale, in which
// colours and with or without motion, and how to take the focus.
namespace Desktop {

QRect primaryWorkArea();     // physical px
qreal primaryScale();        // the primary monitor's DPI / 96
// The same for a given monitor; the primary's when it is null or gone.
QRect workArea(HMONITOR m);
qreal scale(HMONITOR m);
bool lightOn();              // Windows mode (Personalization > Colors), the taskbar's and Start's: light or dark
// The accent as Fluent draws it in that mode: AccentLight2 in dark mode
// (#60cdff if unknown), AccentDark1 in light mode (#005fb8 if unknown).
QColor accentColor(bool light);
bool transparencyOn();       // Personalization > Colors > Transparency effects
bool animationsOn();         // Accessibility > Visual effects > Animation effects

// Brings h to the front and gives it the keyboard. Windows lets only the
// process with the last input do that; when that isn't us, an unassigned key
// makes it so (the same trick as wintuck's Windows::focus).
bool takeFocus(HWND h);

} // namespace Desktop
