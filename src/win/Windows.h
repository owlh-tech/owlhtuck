#pragma once

#include "core/Item.h"

#include <QList>
#include <QQuickImageProvider>
#include <windows.h>

// Open top-level windows as search results, with wintuck's filter: visible,
// not a tool window, not cloaked (another virtual desktop, a suspended
// packaged app), not owned, titled, and not one of Pocket's own.
//
// Each Item: kind Window, key "window:<hwnd hex>", target the same hex,
// title the window's title, subtitle and data.app the app's name (its
// AppUserModelID's name in the Apps folder, else the program's file
// description, else the exe's name), data.pid the process (for a packaged
// app's frame window, the app's process rather than ApplicationFrameHost),
// icon "image://pocket-windowicon/<hwnd hex>" (see WindowIcons below). In z-order,
// topmost first.
QList<Item> openWindows();

// Restores a minimized window and brings it to the front with the keyboard
// (Desktop::takeFocus, with its unassigned-key fallback).
bool switchToWindow(HWND h);

// Asks the window to close (WM_CLOSE, posted). It may still ask to save.
bool closeWindow(HWND h);

// The hex form used in keys and targets, and back.
QString windowHex(HWND h);
HWND windowFromHex(const QString &hex);

// "image://pocket-windowicon/<hwnd hex>": a window's icon as the taskbar would show
// it, at the requested size in pixels (32 when none is asked). In order: the
// app its AppUserModelID names (packaged apps' frame windows, installed web
// apps), the package its process belongs to, the icon the window sets, the
// icon of its program file. Loaded on Qt's image threads (the shell calls
// can be slow), adapted from wintuck's AppIcons.
class WindowIcons : public QQuickImageProvider
{
public:
    WindowIcons();
    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;
};
