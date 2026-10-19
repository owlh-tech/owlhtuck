#pragma once

#include <windows.h>

class QWindow;

// The settings window's backdrop: Windows 11's Mica, as Settings has it.
// DWM draws Mica behind the whole window (the frame extended over the client
// area) and Qt Quick clears to transparent on top of it. This works with the
// software renderer tuck-win uses (main.cpp); the plan's Mica spike showed
// D3D11 hides it. The title bar follows App mode.
namespace Mica {

// Before the window is created: it needs an alpha channel to let Mica show.
void prepare(QWindow *w);
// Mica on, dark or light. False where Windows can't draw it (before 22H2)
// or transparency effects are off: the window then paints itself solid.
bool apply(HWND h, bool dark);

} // namespace Mica
