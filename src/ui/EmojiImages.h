#pragma once

#include <QQuickImageProvider>

// "image://pocket-emoji/<emoji, percent-encoded>": one emoji drawn once in
// Segoe UI Emoji into an image. The software renderer redraws a colour glyph
// from the font on every frame, which made a grid of them take half a
// second a frame; as images they are drawn from Qt's image cache instead.
class EmojiImages : public QQuickImageProvider
{
public:
    EmojiImages();
    QImage requestImage(const QString &id, QSize *size, const QSize &requestedSize) override;
};
