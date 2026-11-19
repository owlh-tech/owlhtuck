#include "BrandColor.h"

#include <QHash>
#include <algorithm>
#include <array>
#include <cmath>

namespace {

constexpr int kBins = 36;            // 10 degrees each
constexpr int kBand = 2;             // a band is a bin and two on each side: 50 degrees
constexpr int kMinAlpha = 128;       // half transparent edges don't count
constexpr int kMinChroma = 48;       // of 255: below this a pixel is grey
constexpr double kMinColourful = 0.10;   // less colour than this: no brand hue

struct Bin {
    double weight = 0;
    double r = 0, g = 0, b = 0;   // weighted sums
};

double bandWeight(const std::array<Bin, kBins> &bins, int centre)
{
    double w = 0;
    for (int d = -kBand; d <= kBand; ++d) w += bins[(centre + d + kBins) % kBins].weight;
    return w;
}

QColor bandColour(const std::array<Bin, kBins> &bins, int centre)
{
    double w = 0, r = 0, g = 0, b = 0;
    for (int d = -kBand; d <= kBand; ++d) {
        const Bin &x = bins[(centre + d + kBins) % kBins];
        w += x.weight; r += x.r; g += x.g; b += x.b;
    }
    if (w <= 0) return {};
    return QColor::fromRgbF(float(r / w), float(g / w), float(b / w));
}

int hueDistance(int a, int b)
{
    const int d = std::abs(a - b) % kBins;
    return std::min(d, kBins - d);
}

} // namespace

BrandColor BrandColor::fromIcon(const QImage &icon, const QString &key)
{
    BrandColor out;
    const QImage img = icon.isNull() ? icon
        : icon.scaled(48, 48, Qt::KeepAspectRatio, Qt::SmoothTransformation).convertToFormat(QImage::Format_ARGB32);

    std::array<Bin, kBins> bins{};
    int opaque = 0, coloured = 0;
    for (int y = 0; y < img.height(); ++y) {
        const auto *row = reinterpret_cast<const QRgb *>(img.constScanLine(y));
        for (int x = 0; x < img.width(); ++x) {
            const QRgb p = row[x];
            const int a = qAlpha(p);
            if (a < kMinAlpha) continue;
            ++opaque;
            const int r = qRed(p), g = qGreen(p), b = qBlue(p);
            const int chroma = std::max({ r, g, b }) - std::min({ r, g, b });
            if (chroma < kMinChroma) continue;
            ++coloured;
            const int hue = QColor(r, g, b).hsvHue();   // 0..359 with chroma > 0
            const double w = (a / 255.0) * (chroma / 255.0);
            Bin &bin = bins[(hue * kBins / 360) % kBins];
            bin.weight += w;
            bin.r += w * r / 255.0; bin.g += w * g / 255.0; bin.b += w * b / 255.0;
        }
    }
    out.colourful = opaque ? double(coloured) / opaque : 0;

    double total = 0;
    for (const Bin &b : bins) total += b.weight;
    // Bands strongest first; a band too near a stronger one is the same hue.
    std::array<int, kBins> order{};
    for (int i = 0; i < kBins; ++i) order[i] = i;
    std::sort(order.begin(), order.end(), [&](int a, int b) { return bandWeight(bins, a) > bandWeight(bins, b); });
    QList<int> picked;
    for (int c : order) {
        if (picked.size() == 3 || total <= 0 || bandWeight(bins, c) <= 0) break;
        bool near = false;
        for (int p : picked) near = near || hueDistance(p, c) <= 2 * kBand;
        if (near) continue;
        picked.append(c);
        out.candidates.append({ bandColour(bins, c), bandWeight(bins, c) / total });
    }

    if (out.colourful >= kMinColourful && !out.candidates.isEmpty()) {
        out.source = Icon;
        out.raw = out.candidates.first().color;
        out.color = forLine(out.raw);
    } else {
        out.source = Fallback;
        out.raw = fallback(key);
        out.color = out.raw;
    }
    return out;
}

QColor BrandColor::fallback(const QString &key)
{
    // A stable hue from the key (lower case, so "Code.exe" and "code.exe"
    // agree); qHash is seeded per process, so not that.
    quint32 h = 2166136261u;   // FNV-1a
    for (QChar c : key.toLower()) { h ^= c.unicode(); h *= 16777619u; }
    return QColor::fromHslF(float(h % 360) / 360.f, 0.6f, 0.55f);
}

QColor BrandColor::forLine(const QColor &c)
{
    float h = 0, s = 0, l = 0;
    c.getHslF(&h, &s, &l);
    if (h < 0) h = 0;   // achromatic
    s = std::max(s, 0.5f);
    l = std::clamp(l, 0.42f, 0.62f);
    return QColor::fromHslF(h, s, l);
}
