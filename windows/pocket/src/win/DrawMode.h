#pragma once

#include <atomic>
#include <windows.h>

// The mode Pocket draws in right now, light or dark. Pocket::place() sets it
// (Windows mode, or what pocket-bench forces), and the native windows under
// and over Pocket's (Surface, the preview pane's overlays and handlers) paint
// by it. Any thread may read it. Header only, so the preview area's sources
// still compile on their own into their test and the spike.
namespace DrawMode {

inline std::atomic<bool> s_light{ false };

inline void setLight(bool on) { s_light = on; }
inline bool light() { return s_light; }

// Theme.solid for native windows: dark #202020, light #f9f9f9.
inline COLORREF solid() { return light() ? RGB(0xf9, 0xf9, 0xf9) : RGB(0x20, 0x20, 0x20); }
// Fluent's primary text on it: white in dark mode; in light mode black at
// 89 %, which on the solid layer is #1a1a1a.
inline COLORREF text() { return light() ? RGB(0x1a, 0x1a, 0x1a) : RGB(0xff, 0xff, 0xff); }

} // namespace DrawMode
