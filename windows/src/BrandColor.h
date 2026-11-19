#pragma once

#include <QColor>
#include <QImage>
#include <QList>
#include <QString>

// An app's own colour, read from its icon: the colour a stash's border takes
// (border spike, tools/border-color-spike).
//
// The icon's opaque pixels are grouped by hue, each weighted by how saturated
// it is, so a purple icon on a white plate reads as purple and not as white.
// The strongest band of hues wins, and its pixels' average is the raw colour.
// An icon with too little colour in it (a terminal, a grey tool) has no
// brand hue: then a stable colour is taken from the app's key instead, the
// same one every time.
//
// `color` is `raw` brought into a band of saturation and lightness where a
// 1 px line still shows on light and dark content alike.
struct BrandColor
{
    enum Source { Icon, Fallback };

    struct Candidate {
        QColor color;
        double share = 0;   // of the icon's coloured weight
    };

    QColor color;
    QColor raw;
    Source source = Fallback;
    double colourful = 0;    // coloured pixels / opaque pixels
    QList<Candidate> candidates;   // strongest first, at most three

    static BrandColor fromIcon(const QImage &icon, const QString &key);
    static QColor fallback(const QString &key);
    static QColor forLine(const QColor &c);
};
