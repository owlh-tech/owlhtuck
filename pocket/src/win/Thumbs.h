#pragma once

#include <QImage>
#include <QQuickAsyncImageProvider>
#include <QSize>
#include <QThreadPool>
#include <windows.h>

// "image://pocket-thumb/<percent-encoded path>": the shell's picture of a file or
// folder, the one Explorer shows in its large icon views. A real thumbnail
// when the file type has one (images, videos, documents with a thumbnail
// handler), else the large icon. Register it with
//     engine->addImageProvider(QStringLiteral("pocket-thumb"), new Thumbs);
// and give the Image a sourceSize in physical pixels; without one the
// thumbnail is 256 px on its longer side.
class Thumbs : public QQuickAsyncImageProvider
{
public:
    Thumbs();
    ~Thumbs() override;

    QQuickImageResponse *requestImageResponse(const QString &id, const QSize &requestedSize) override;

    // The path an id names. Qt hands over the part after "image://pocket-thumb/"
    // as written in the URL, so it is percent-decoded here.
    static QString pathOf(const QString &id);

    // Blocking: the thumbnail of path, fitted inside size (aspect kept,
    // never enlarged). COM must be set up on the calling thread. Null when
    // the shell has no picture at all (the path does not exist).
    static QImage load(const QString &path, const QSize &size);

    // A 32-bit DIB section from the shell as a QImage. A bitmap whose alpha
    // is zero everywhere has no alpha channel (opaque); otherwise the shell
    // hands out straight alpha, which is premultiplied here.
    static QImage fromBitmap(HBITMAP bmp);

private:
    QThreadPool m_pool;
};
