import Foundation

/// Rektangel i Quartz-koordinater (origo uppe till vänster), samma som Accessibility använder.
public struct Rect: Equatable, Codable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    public var midY: Double { y + h / 2 }
    public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px < maxX && py >= y && py < maxY }
    public func inset(by d: Double) -> Rect { Rect(x: x - d, y: y - d, w: w + 2 * d, h: h + 2 * d) }
    /// Samma plats inom en pixel. Accessibility rundar, så exakt jämförelse är meningslös.
    public func nearlyEquals(_ o: Rect) -> Bool {
        abs(x - o.x) <= 1 && abs(y - o.y) <= 1 && abs(w - o.w) <= 1 && abs(h - o.h) <= 1
    }
}

public enum Side: String, Codable { case left, right }

public struct Settings: Codable, Equatable {
    public var gutterFraction = 0.16      // rännans bredd som andel av skärmbredden
    public var gutterMin = 160.0          // bred skärm: rännan hålls inom detta spann
    public var gutterMax = 420.0
    public var compactMaxWidth = 2560.0   // bredd upp till detta = compact (remsa + taggar)
    public var stageMargin = 100.0        // compact: fast rännbredd (remsa + tagg, se `tagRoom`)
    public var stripPx = 76.0             // compact: px av fönstret som sticker in; 0 = bara taggen
    public static let tagRoom = 24.0      // compact: plats för taggen mellan remsan och scenen
    public var stripFractionWide = 0.98   // bred skärm: remsan som andel av rännan (inga taggar där)
    public var narrowVisible = 0.6        // fönster smalare än remsan: så här stor del syns indraget
    public var minStageWidth = 900.0
    public var leftEnabled = true
    public var rightEnabled = true
    public var dockWidthFraction = 0.30   // standardstorlek om appen saknar minne
    public var dockHeightFraction = 0.40
    public var dockWidthMax = 0.50        // tak för standardstorleken (inte för en storlek appen minns)
    public var dockHeightMax = 0.90
    public var minStashHeight = 120.0
    public var eligibleMinW = 200.0       // mindre fönster stashas inte (paletter, småfönster)
    public var eligibleMinH = 200.0
    public var stackGap = -40.0           // negativt = rutorna överlappar på höjden
    public var recessFraction = 0.40      // tuckad ruta dras in 0 till så här mycket av rännan, hashat per ruta
    public var recessMaxPx = 60.0         // men aldrig mer än så: på stor skärm ska rutorna ligga nära scenen
    public var spineRun = 150.0           // minsta synliga löpning per ruta i stapeln
    public var spineWidth = 22.0
    public var peekMargin = 5.0           // px runt utfälld ruta som fortfarande räknas som rutan
    public var samplePeriod = 0.05
    public var dragThreshold = 6.0        // px innan ett tryck räknas som drag
    public var dragUnstashTravel = 80.0   // en stash lämnar rännan först efter så här långt drag
    public var dragEdge = 120.0           // pekaren inom så här många px från skärmkanten = fäst där
    public var animationDuration = 0.5    // sekunder för en flytt i rännan; 0 = direkt
    public var dwellSamples = 3
    public var focusSettle = 0.14
    public var stashAppSiblings = true
    public var badges = true
    public var shake = true               // ett fönster som skakas under drag stashar de andra
    public var clickHold = false          // ett klick i en stash håller den ute tills man klickar någon annanstans
    public init() {}
}

/// Scen, rännor och remsbredd för en skärm. Ren funktion av skärmram och inställningar.
/// En kant mot en grannskärm är ränna ändå; rutan parkeras då över på grannskärmen.
public struct Zones: Equatable {
    public let screenID: String
    public let screen: Rect
    public let compact: Bool
    public let gutter: Double
    public let strip: Double
    public let recessMax: Double
    public let narrowVisible: Double
    public let left: Bool
    public let right: Bool
    public let stage: Rect

    public init(screenID: String = "main", screen: Rect, settings s: Settings) {
        self.screenID = screenID
        self.screen = screen
        compact = screen.w <= s.compactMaxWidth
        gutter = compact ? s.stageMargin : min(max(floor(screen.w * s.gutterFraction), s.gutterMin), s.gutterMax)
        strip = compact ? s.stripPx : floor(gutter * s.stripFractionWide)
        recessMax = min(floor(gutter * s.recessFraction), s.recessMaxPx)
        narrowVisible = s.narrowVisible
        var l = s.leftEnabled, r = s.rightEnabled
        var n = (l ? 1 : 0) + (r ? 1 : 0)
        if n == 2 && screen.w - 2 * gutter < s.minStageWidth { l = false; n = 1 }
        left = l; right = r
        stage = Rect(x: screen.x + (l ? gutter : 0), y: screen.y, w: screen.w - Double(n) * gutter, h: screen.h)
    }

    /// Hur mycket av en tuckad ruta som syns: remsan minus rutans egen stabila recess,
    /// så att rutorna inte står på en linje utan ser utkastade ut.
    public func visible(id: Int) -> Double { strip - recess(id: id, max: recessMax) }

    public func has(_ side: Side) -> Bool { side == .left ? left : right }
    /// Närmaste tillåtna sida, eller nil om skärmen saknar rännor.
    public func pick(_ side: Side) -> Side? { has(side) ? side : (left ? .left : (right ? .right : nil)) }
    public func gutterRect(_ side: Side) -> Rect {
        side == .left ? Rect(x: screen.x, y: screen.y, w: gutter, h: screen.h)
                      : Rect(x: screen.maxX - gutter, y: screen.y, w: gutter, h: screen.h)
    }

    /// Samma andel av skärmen på en annan skärm.
    public static func map(_ r: Rect, from a: Rect, to b: Rect) -> Rect {
        let sx = b.w / a.w, sy = b.h / a.h
        return Rect(x: floor(b.x + (r.x - a.x) * sx), y: floor(b.y + (r.y - a.y) * sy), w: floor(r.w * sx), h: floor(r.h * sy))
    }
}

// MARK: Placering

/// Sidan som ligger närmast fönstrets mitt.
public func nearestSide(_ r: Rect, in screen: Rect) -> Side {
    r.x + r.w / 2 < screen.x + screen.w / 2 ? .left : .right
}

/// "Stasha andra": varje fönster till rännan närmast dess mitt. Ett fönster lika nära båda
/// (inom `slop` px från scenens mitt, som ett som fyller scenen) går dit färre är stashade,
/// räknat medan de går, och till vänster när det också är lika. Samma regel som Windows.
public func sidesForOthers(_ frames: [Rect], zones z: Zones, left: Int, right: Int, slop: Double = 16) -> [Side] {
    var n = (left: left, right: right)
    let mid = z.stage.x + z.stage.w / 2
    return frames.map { f in
        let off = f.x + f.w / 2 - mid
        let side: Side = !(z.left && z.right) ? (z.left ? .left : .right)
            : off < -slop ? .left : off > slop ? .right : n.right < n.left ? .right : .left
        if side == .left { n.left += 1 } else { n.right += 1 }
        return side
    }
}

/// Samma storlek, flyttad så att den ligger inom `screen` (så långt det går).
public func clamp(_ r: Rect, into screen: Rect) -> Rect {
    Rect(x: min(max(r.x, screen.x), screen.maxX - r.w), y: min(max(r.y, screen.y), screen.maxY - r.h), w: r.w, h: r.h)
}

/// Delen av `r` som ligger inom skärmens höjd (skuggrutan ska inte sticka ut över kanten).
public func clipVertically(_ r: Rect, to screen: Rect) -> Rect {
    let y0 = max(r.y, screen.y), y1 = min(r.maxY, screen.maxY)
    return Rect(x: r.x, y: y0, w: r.w, h: max(y1 - y0, 0))
}

/// Startramen när ett fönster ska glida från `cur` till `target` som en låda: redan i målets
/// storlek, förankrat i kanten som vetter mot målet så att det som syns står still.
public func drawerStart(from cur: Rect, to target: Rect) -> Rect {
    let fromLeft = cur.x + cur.w / 2 < target.x + target.w / 2
    return Rect(x: fromLeft ? cur.maxX - target.w : cur.x, y: target.y, w: target.w, h: target.h)
}

/// Var en stash ska vara, givet pose. Ren funktion.
/// Stabil recess per ruta i [0, max]. Samma id ger alltid samma värde.
public func recess(id: Int, max: Double) -> Double {
    var x = UInt64(truncatingIfNeeded: id) &* 0x9E3779B97F4A7C15
    x ^= x >> 31; x &*= 0xBF58476D1CE4E5B9; x ^= x >> 29
    return floor(Double(x % 1001) / 1000 * max)
}

public func place(side: Side, y: Double, w: Double, h: Double, out: Bool, visible: Double? = nil, zones z: Zones) -> Rect {
    let sf = z.screen
    if out {
        let x = side == .left ? sf.x : sf.maxX - w
        let cy = min(max(y, sf.y), sf.maxY - h)
        return Rect(x: x, y: cy, w: w, h: h)
    }
    // smalt fönster: ligger mot kanten, inte ute i rännan, och dras ändå in så det syns att det är undanlagt
    let vis = min(visible ?? z.strip, floor(w * z.narrowVisible))
    let x = side == .left ? sf.x - (w - vis) : sf.maxX - vis
    return Rect(x: x, y: y, w: w, h: h)
}

/// Stapel uppifrån i djupordning. Får de inte plats överlappar de, men varje ruta behåller
/// minst `spineRun` px av sin överkant synlig; de nedersta får hänga utanför nederkanten
/// så länge centrum stannar på skärmen. Returnerar y per element, i samma ordning som indata.
public func stackColumn(heights: [Double], screen sf: Rect, gap: Double, spineRun: Double) -> [Double] {
    let n = heights.count
    guard n > 0 else { return [] }
    let total = heights.reduce(0, +)
    var step = gap
    if n > 1 && total + Double(n - 1) * gap > sf.h {
        step = floor((sf.h - total) / Double(n - 1))
    }
    var ys: [Double] = []
    var y = sf.y
    for h in heights {
        ys.append(y)
        y += max(h + step, spineRun)
    }
    return zip(ys, heights).map { y, h in min(y, sf.maxY - floor(h / 2)) }
}

/// Längsta obetäckta löpning av ett fönsters remsa: (längd, start-y).
/// `covering` är de som ligger över det (senare i stapeln).
public func uncoveredRun(y: Double, h: Double, covering: [(y: Double, h: Double)]) -> (len: Double, y: Double) {
    let y0 = y, y1 = y + h
    let cuts = covering.map { (max(y0, $0.y), min(y1, $0.y + $0.h)) }.sorted { $0.0 < $1.0 }
    var bestLen = 0.0, bestY = y0, cur = y0
    for c in cuts where c.1 > c.0 {
        if c.0 - cur > bestLen { bestLen = c.0 - cur; bestY = cur }
        cur = max(cur, c.1)
    }
    if y1 - cur > bestLen { bestLen = y1 - cur; bestY = cur }
    return (bestLen, bestY)
}
