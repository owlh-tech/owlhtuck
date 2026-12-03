import Foundation

/// Rektangel i Quartz-koordinater (origo uppe till vänster), samma som Accessibility använder.
public struct Rect: Equatable, Codable {
    public var x: Double, y: Double, w: Double, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var maxX: Double { x + w }
    public var maxY: Double { y + h }
    public var midY: Double { y + h / 2 }
    public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px < maxX && py >= y && py < maxY }
    public func intersects(_ o: Rect) -> Bool { x < o.maxX && o.x < maxX && y < o.maxY && o.y < maxY }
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
    public var spineColors = true         // taggen får appens färg (ur ikonen) i stället för mörkgrå
    public var spineTitles = false        // taggen visar fönstrets titel efter appens namn
    public var shake = true               // ett fönster som skakas under drag stashar de andra
    public var clickHold = false          // ett klick i en stash håller den ute tills man klickar någon annanstans
    public var tiling = false             // fönstren på scenen delar den (dwindle) i stället för ett huvud
    public var tileGap = 4.0              // px mellan tilade fönster
    public init() {}
}

/// Scen, rännor och remsbredd för en skärm. Ren funktion av skärmram och inställningar.
/// En kant mot en grannskärm (`seamLeft`, `seamRight`) får ingen ränna: en tuckad ruta hänger utanför
/// kanten, och där hade den synts på grannskärmen.
public struct Zones: Equatable {
    public let screenID: String
    public let screen: Rect
    public let full: Rect                 // hela skärmen, med menyrad och Dock
    public let compact: Bool
    public let gutter: Double
    public let strip: Double
    public let recessMax: Double
    public let narrowVisible: Double
    public let left: Bool
    public let right: Bool
    public let stage: Rect

    public init(screenID: String = "main", screen: Rect, full: Rect? = nil, settings s: Settings,
                seamLeft: Bool = false, seamRight: Bool = false) {
        self.screenID = screenID
        self.screen = screen
        self.full = full ?? screen
        compact = screen.w <= s.compactMaxWidth
        gutter = compact ? s.stageMargin : min(max(floor(screen.w * s.gutterFraction), s.gutterMin), s.gutterMax)
        strip = compact ? s.stripPx : floor(gutter * s.stripFractionWide)
        recessMax = min(floor(gutter * s.recessFraction), s.recessMaxPx)
        narrowVisible = s.narrowVisible
        var l = s.leftEnabled && !seamLeft, r = s.rightEnabled && !seamRight
        var n = (l ? 1 : 0) + (r ? 1 : 0)
        if n == 2 && screen.w - 2 * gutter < s.minStageWidth { l = false; n = 1 }
        left = l; right = r
        stage = Rect(x: screen.x + (l ? gutter : 0), y: screen.y, w: screen.w - Double(n) * gutter, h: screen.h)
    }

    /// Hur mycket av en tuckad ruta som syns: remsan minus rutans egen stabila recess,
    /// så att rutorna inte står på en linje utan ser utkastade ut.
    public func visible(id: Int) -> Double { strip - recess(id: id, max: recessMax) }

    public func has(_ side: Side) -> Bool { side == .left ? left : right }
    /// False på en skärm med grannar på båda sidor, eller grannen på den enda påslagna sidan.
    public var hasGutter: Bool { left || right }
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

// MARK: Flera skärmar

/// Vilka sidor av skärmen `s` som möter en annan skärm. Hela skärmramar: Dockens yta ska inte räknas bort.
public func seams(of s: Rect, among all: [Rect]) -> (left: Bool, right: Bool) {
    func beside(_ o: Rect) -> Bool { o != s && o.y < s.maxY && s.y < o.maxY }
    return (all.contains { beside($0) && abs($0.maxX - s.x) <= 1 },
            all.contains { beside($0) && abs($0.x - s.maxX) <= 1 })
}

/// Ramen ett fönster läggs tillbaka i när dess stash ligger på `screen`. Ligger ramen före stash kvar
/// där är den rätt som den är. Ligger den på en annan skärm (stashen drogs dit) tar den samma andel av
/// `screen`; finns den inte på någon skärm (de har flyttats om) läggs den inom `screen`.
public func homeFrame(_ pre: Rect, on screen: Rect, among all: [Rect]) -> Rect {
    let cx = pre.x + pre.w / 2, cy = pre.midY
    if screen.contains(cx, cy) { return pre }
    if let from = all.first(where: { $0.contains(cx, cy) }) { return Zones.map(pre, from: from, to: screen) }
    return clamp(Rect(x: pre.x, y: pre.y, w: min(pre.w, screen.w), h: min(pre.h, screen.h)), into: screen)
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

/// Var ett fönster som skulle fylla `area` hamnar i den storlek det faktiskt tog. Fönster med fast
/// storlek centreras, per led. `slop`: appar som avrundar till sin egen cellstorlek räknas som att de
/// fyller. Ett fönster större än ytan ligger kvar mot hörnet. `stage`: ytan är en ruta i tilingen på
/// den scenen. Ett avrundat fönster läggs då mot sin granne, så att det som blir över hamnar vid
/// scenens kant och inte i mellanrummet mellan rutorna.
public func fitted(_ got: Rect, in area: Rect, slop: Double = 32, stage: Rect? = nil) -> Rect {
    func at(_ lo: Double, _ size: Double, _ want: Double, _ stageLo: Double?, _ stageHi: Double?) -> Double {
        let short = size - want
        if short > slop { return floor(lo + short / 2) }
        // Avrundat: mot den kant som delas med en granne, om bara den ena gör det.
        if short > 0, let sLo = stageLo, let sHi = stageHi, abs(lo - sLo) < 1, abs(lo + size - sHi) >= 1 { return lo + short }
        return lo
    }
    return Rect(x: at(area.x, area.w, got.w, stage?.x, stage?.maxX),
                y: at(area.y, area.h, got.h, stage?.y, stage?.maxY), w: got.w, h: got.h)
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

/// Går ramen ut över scenens sidor, in i en ränna? Där ligger stasharnas remsor, och ett fönster
/// med fokus täcker dem. Några px tillåts (appar avrundar storlekar till hela tecken eller rader).
public func spillsIntoGutter(_ f: Rect, stage: Rect, slop: Double = 8) -> Bool {
    f.x < stage.x - slop || f.maxX > stage.maxX + slop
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

/// Tiling som Hyprlands dwindle: varje nytt fönster delar rutan det senaste fick. Första delningen
/// går längs scenens längsta sida (bredare än hög: sida vid sida, annars över och under), sedan
/// växlar riktningen, så att tre fönster på en ultrawide ger en halva delad över och under. `gap` px mellan rutorna. Delning `k`
/// ger fönster `k` andelen `ratios[k]` av rutan (saknas den: mitten). Ger `count` rutor i fönstrens
/// ordning, inom `area`. Riktningen på varje delning är den den får på mitten, så att den inte vänder
/// när man drar i den (som `preserve_split` i Hyprland).
public func dwindle(_ area: Rect, count: Int, gap: Double, ratios: [Double] = []) -> [Rect] {
    guard count > 0 else { return [] }
    let across = dwindleAcross(area, count: count, gap: gap)
    var out: [Rect] = []
    var rest = area
    for k in 0..<(count - 1) {
        let r = k < ratios.count ? ratios[k] : 0.5
        if across[k] {
            let w = floor((rest.w - gap) * r)
            out.append(Rect(x: rest.x, y: rest.y, w: w, h: rest.h))
            rest = Rect(x: rest.x + w + gap, y: rest.y, w: rest.w - w - gap, h: rest.h)
        } else {
            let h = floor((rest.h - gap) * r)
            out.append(Rect(x: rest.x, y: rest.y, w: rest.w, h: h))
            rest = Rect(x: rest.x, y: rest.y + h + gap, w: rest.w, h: rest.h - h - gap)
        }
    }
    out.append(rest)
    return out
}

/// För varje delning: sida vid sida (true) eller över och under. Första efter scenens längsta sida,
/// sedan varannan.
func dwindleAcross(_ area: Rect, count: Int, gap: Double) -> [Bool] {
    var out: [Bool] = []
    var rest = area
    for k in 0..<max(count - 1, 0) {
        if k == 0 ? rest.w >= rest.h : !out[k - 1] {
            let w = floor((rest.w - gap) / 2)
            rest = Rect(x: rest.x + w + gap, y: rest.y, w: rest.w - w - gap, h: rest.h)
            out.append(true)
        } else {
            let h = floor((rest.h - gap) / 2)
            rest = Rect(x: rest.x, y: rest.y + h + gap, w: rest.w, h: rest.h - h - gap)
            out.append(false)
        }
    }
    return out
}

/// Minsta och största andel en delning kan få när man drar i den.
public let tileRatioRange = 0.1...0.9

/// Fönster `i` i tilingen har fått ramen `got` (man drar i en kant). Delningarna vars linje en kant
/// som flyttats ligger mot följer med kanten; ytterkanter och kanter som står still ändrar inget.
/// Ger de nya andelarna (en per delning, `count - 1`).
public func resizedTileRatios(_ area: Rect, count: Int, gap: Double, ratios: [Double], index i: Int, to got: Rect) -> [Double] {
    guard count > 1, (0..<count).contains(i) else { return [] }
    let old = dwindle(area, count: count, gap: gap, ratios: ratios)[i]
    var out = (0..<(count - 1)).map { $0 < ratios.count ? ratios[$0] : 0.5 }
    let moved = 1.0
    let across = dwindleAcross(area, count: count, gap: gap)
    func cut(_ r: Rect, _ ratio: Double, _ wide: Bool) -> (line: Double, rest: Rect) {
        if wide {
            let w = floor((r.w - gap) * ratio)
            return (r.x + w + gap, Rect(x: r.x + w + gap, y: r.y, w: r.w - w - gap, h: r.h))
        }
        let h = floor((r.h - gap) * ratio)
        return (r.y + h + gap, Rect(x: r.x, y: r.y + h + gap, w: r.w, h: r.h - h - gap))
    }
    var was = area      // resten som den låg, för att se vilken linje en kant låg mot
    var now = area      // resten med de nya andelarna, som den nya kanten mäts mot
    for k in 0..<min(i + 1, count - 1) {
        let wide = across[k]
        let (line, wasNext) = cut(was, out[k], wide)
        let start = wide ? now.x : now.y
        let len = (wide ? now.w : now.h) - gap
        var first: Double?
        if k == i {         // fönstret är första delen: dess bortre kant är linjen
            let (o, n) = wide ? (old.maxX, got.maxX) : (old.maxY, got.maxY)
            if abs(n - o) > moved { first = n - start }
        } else {            // fönstret ligger i resten: dess främre kant är linjen om den ligger mot den
            let (o, n) = wide ? (old.x, got.x) : (old.y, got.y)
            if abs(o - line) <= moved, abs(n - o) > moved { first = n - gap - start }
        }
        if let f = first, len > 0 {
            out[k] = min(max(f / len, tileRatioRange.lowerBound), tileRatioRange.upperBound)
        }
        was = wasNext
        now = cut(now, out[k], wide).rest
    }
    return out
}

public enum Direction: Equatable { case left, right, up, down }

/// Rutan närmast åt `dir` från rutan `i` (y växer nedåt), för att byta plats i tilingen. Bara rutor
/// som helt ligger åt det hållet räknas. Först de som överlappar i andra leden (står bredvid, inte
/// snett), sedan närmaste kant, sist närmaste mitt i andra leden. Nil om det inte finns någon.
public func neighbor(of i: Int, in rects: [Rect], toward dir: Direction) -> Int? {
    guard rects.indices.contains(i) else { return nil }
    let a = rects[i], slack = 1.0
    func beyond(_ b: Rect) -> Bool {
        switch dir {
        case .left: return b.maxX <= a.x + slack
        case .right: return b.x >= a.maxX - slack
        case .up: return b.maxY <= a.y + slack
        case .down: return b.y >= a.maxY - slack
        }
    }
    func score(_ b: Rect) -> (Int, Double, Double) {
        let horizontal = dir == .left || dir == .right
        let overlaps = horizontal ? (b.y < a.maxY && a.y < b.maxY) : (b.x < a.maxX && a.x < b.maxX)
        let gap: Double
        switch dir {
        case .left: gap = a.x - b.maxX
        case .right: gap = b.x - a.maxX
        case .up: gap = a.y - b.maxY
        case .down: gap = b.y - a.maxY
        }
        let off = horizontal ? abs(b.midY - a.midY) : abs((b.x + b.w / 2) - (a.x + a.w / 2))
        return (overlaps ? 0 : 1, gap, off)
    }
    return rects.indices.filter { $0 != i && beyond(rects[$0]) }.min { score(rects[$0]) < score(rects[$1]) }
}
