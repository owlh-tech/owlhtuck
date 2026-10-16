#include "EmojiImages.h"

#include <QFont>
#include <QPainter>
#include <QUrl>

EmojiImages::EmojiImages() : QQuickImageProvider(QQuickImageProvider::Image) {}

QImage EmojiImages::requestImage(const QString &id, QSize *size, const QSize &requestedSize)
{
    const int side = requestedSize.isValid() ? qMax(requestedSize.width(), requestedSize.height()) : 64;
    QImage image(side, side, QImage::Format_ARGB32_Premultiplied);
    image.fill(Qt::transparent);
    QPainter p(&image);
    p.setRenderHint(QPainter::TextAntialiasing);
    QFont font(QStringLiteral("Segoe UI Emoji"));
    // The glyph's box is taller than the emoji itself: this fills the side.
    font.setPixelSize(qRound(side * 0.78));
    p.setFont(font);
    p.drawText(image.rect(), Qt::AlignCenter, QUrl::fromPercentEncoding(id.toUtf8()));
    p.end();
    if (size) *size = image.size();
    return image;
}
