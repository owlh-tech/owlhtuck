import Foundation

/// En färg i sRGB, 0 till 1 per kanal.
public struct RGB: Equatable {
    public var r: Double, g: Double, b: Double
    public init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    /// Relativ luminans (WCAG): det som avgör kontrasten mot vit text.
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }
}

extension RGB {
    /// "#rrggbb", som färgerna sparas. Nil om det inte är en sådan.
    public init?(hex: String) {
        let t = hex.trimmingCharacters(in: .whitespaces)
        guard t.count == 7, t.hasPrefix("#"), t.dropFirst().allSatisfy(\.isHexDigit), let v = Int(t.dropFirst(), radix: 16)
        else { return nil }
        self.init(r: Double(v >> 16) / 255, g: Double(v >> 8 & 255) / 255, b: Double(v & 255) / 255)
    }
    public var hex: String {
        func c(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }
    /// Läses svart text bättre än vit på den här färgen?
    public var wantsDarkText: Bool { (luminance + 0.05) / 0.05 > 1.05 / (luminance + 0.05) }
}

/// Färgerna en app kan börja med när man ger den en egen. Samma som Windows.
public let swatches = ["#e74856", "#f7630c", "#ffb900", "#16c60c", "#00b7c3",
                       "#0078d4", "#8764b8", "#e3008c", "#c8c8c8", "#ffffff"]
/// Den första färgen ingen app har än.
public func nextSwatch(_ used: [String: String]) -> String {
    swatches.first { !used.values.contains($0) } ?? swatches[0]
}

/// Appens färg ur dess ikon: den nyans som det finns mest av, mättnaden väger tyngst.
/// `pixels` är RGBA, 8 bitar per kanal, inte förmultiplicerad. Genomskinliga, grå, nästan svarta
/// och nästan vita bildpunkter räknas inte: de är bakgrund, skugga och glans, inte appens färg.
/// Nil för en ikon utan färg (Terminal): då får taggen sin vanliga mörka bakgrund.
public func dominantColor(rgba pixels: [UInt8]) -> RGB? {
    let bins = 12
    var weight = [Double](repeating: 0, count: bins)
    var sum = [(r: Double, g: Double, b: Double)](repeating: (0, 0, 0), count: bins)
    var i = 0
    while i + 3 < pixels.count {
        defer { i += 4 }
        let a = Double(pixels[i + 3]) / 255
        guard a > 0.5 else { continue }
        let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
        let hi = max(r, g, b), lo = min(r, g, b), d = hi - lo
        guard hi > 0.2, d / hi > 0.3, d > 0.12 else { continue }
        var h = hi == r ? (g - b) / d : hi == g ? 2 + (b - r) / d : 4 + (r - g) / d
        if h < 0 { h += 6 }
        let bin = min(bins - 1, Int(h / 6 * Double(bins)))
        let w = a * (d / hi)
        weight[bin] += w
        sum[bin].r += r * w; sum[bin].g += g * w; sum[bin].b += b * w
    }
    guard let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > 0 else { return nil }
    // Några få färgade bildpunkter i en grå ikon är ingen appfärg.
    guard weight[best] >= Double(pixels.count / 4) * 0.02 else { return nil }
    return RGB(r: sum[best].r / weight[best], g: sum[best].g / weight[best], b: sum[best].b / weight[best])
}

/// Taggens bakgrund ur appens färg: samma nyans, mörkad tills vit text går att läsa
/// (kontrast minst 4,5:1, alltså luminans högst 0,18).
public func spineFill(_ c: RGB, maxLuminance: Double = 0.18) -> RGB {
    var out = c
    while out.luminance > maxLuminance {
        out = RGB(r: out.r * 0.94, g: out.g * 0.94, b: out.b * 0.94)
    }
    return out
}
