#pragma once

#include <QQuickImageProvider>

// "image://appicon/<hwnd>/<exe>[/<n>]": a window's icon for the rail, as
// Windows would show it on the taskbar, at the requested size in pixels. In
// order: the app its AppUserModelID names (packaged apps, installed web
// apps), the package its process belongs to, the icon the window sets, the
// icon of its program file. The exe in the id only keys the cache, so a
// reused handle doesn't keep someone else's icon; anything after it only
// asks again.
class AppIcons : public QQuickImageProvider
{
public:
    AppIcons() : QQuickImageProvider(QQuickImageProvider::Image) {}
    QImage requestImage(const QString &id, QSize *size, const QSize &requested) override;
};
