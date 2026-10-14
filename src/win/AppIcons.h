#pragma once

#include <QImage>
#include <QQuickAsyncImageProvider>

class QQmlEngine;

namespace pocket {

// Copied from wintuck's src/AppIcons and adapted: Pocket asks by Apps folder
// id or by path rather than by window, and reads off the UI thread on a pool
// of its own, with a cache in memory.
//
//   image://pocket-appicon/<parsing name, percent-encoded>   an app in shell:AppsFolder
//   image://pocket-fileicon/<path, percent-encoded>          a file's or folder's shell icon
//
// The size asked for (QML's sourceSize, in physical pixels) is snapped to one
// that icons are drawn at, 16/20/24/32/48/64/96/256, so the app's own pixels
// land on the screen's; the image comes back at exactly that size. A packaged
// app gets its unplated app list logo, as the taskbar shows it, rather than
// the shell's rescale of its tile.
class AppIcons : public QQuickAsyncImageProvider
{
public:
    enum Kind { App, File };
    explicit AppIcons(Kind kind) : m_kind(kind) {}

    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &requestedSize) override;

    // Registers both providers ("pocket-appicon" and "pocket-fileicon") with an engine,
    // which takes ownership of them.
    static void install(QQmlEngine *engine);

    // The image sources for an app and for a path.
    static QString appSource(const QString &parsingName);
    static QString fileSource(const QString &path);

    // The size an icon is drawn at for a request of px: the nearest of
    // 16/20/24/32/48/64/96/256 (a tie goes to the bigger one, which shrinks
    // well); 32 when nothing is asked.
    static int snap(int px);

    // The icons themselves, blocking, at exactly px (not snapped here), on
    // whatever thread calls them; COM is set up for the thread if it has none.
    // Null when there is none. What the providers run on their pool; public
    // for tests and for C++ callers.
    static QImage appIcon(const QString &parsingName, int px);
    static QImage fileIcon(const QString &path, int px);

private:
    Kind m_kind;
};

} // namespace pocket
