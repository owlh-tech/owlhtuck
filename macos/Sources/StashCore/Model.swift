import Foundation

/// En stashad ruta. Fönstret självt (AXUIElement) lever i appen; kärnan känner bara id.
public struct Record: Codable, Equatable {
    public var id: Int                // app-intern nyckel
    public var screen: String         // Zones.screenID
    public var side: Side
    public var y: Double              // plats i stapeln (överkant)
    public var w: Double
    public var h: Double
    public var pose: Pose
    public var depth: Int             // ankomstordning; senare ligger över tidigare
    public var app: String
    public var bundleID: String?
    public var title: String
    public var pre: Rect              // ram före stash, återställs vid avstash
    public init(id: Int, screen: String, side: Side, y: Double, w: Double, h: Double, pose: Pose = .rest, depth: Int,
                app: String, bundleID: String?, title: String, pre: Rect) {
        self.id = id; self.screen = screen; self.side = side; self.y = y; self.w = w; self.h = h; self.pose = pose
        self.depth = depth; self.app = app; self.bundleID = bundleID; self.title = title; self.pre = pre
    }

    /// Z-ordning i rännan: mindre fönster ligger alltid över större, annars ligger senare över tidigare.
    /// Ett litet fönster kan annars försvinna helt bakom ett stort.
    public func isAbove(_ o: Record) -> Bool {
        let a = w * h, b = o.w * o.h
        return a != b ? a < b : depth > o.depth
    }

    /// Rutan som den ska tas in efter en omstart. Finns inte dess skärm längre flyttar den till
    /// `fallback`, inom den skärmen. Nil om inte heller den finns: då går det inte att ta in den än.
    public func placed(in zones: [String: Zones], fallback: String) -> Record? {
        if zones[screen] != nil { return self }
        guard let z = zones[fallback] else { return nil }
        var r = self
        r.screen = fallback
        r.w = min(w, z.screen.w); r.h = min(h, z.screen.h)
        r.side = z.pick(side) ?? side
        r.y = min(max(y, z.screen.y - r.h / 2), z.screen.maxY - r.h / 2)
        return r
    }
}

/// Hela modellen. Ren: tar händelser och skärmzoner, ger mål-ramar. Inget AppKit.
public struct Main: Codable, Equatable {
    public var id: Int
    public var pre: Rect?
    public init(id: Int, pre: Rect?) { self.id = id; self.pre = pre }
}

/// Hela modellen, alla skärmar. Ren: tar händelser och zoner per skärm, ger mål-ramar.
public struct Model: Codable, Equatable {
    public var records: [Record] = []
    public var mains: [String: Main] = [:]     // screenID -> huvudfönster (med tiling: det senast valda)
    /// Med tiling: fönstren som delar scenen per skärm, i den ordning de kom. Valfri i lagringen så
    /// att en sparad modell från före tilingen går att läsa.
    private var tileLists: [String: [Main]]?
    public var tiles: [String: [Main]] {
        get { tileLists ?? [:] }
        set {
            tileLists = newValue.filter { !$0.value.isEmpty }
            for k in tileSplits.keys where (tiles[k]?.count ?? 0) < 2 { tileSplits[k] = nil }
        }
    }
    /// Med tiling: andelen varje delning ger fönstret före den, per skärm (man har dragit i kanten
    /// mellan två rutor). Saknas en är det mitten. Valfri i lagringen som `tileLists`.
    private var splitLists: [String: [Double]]?
    public var tileSplits: [String: [Double]] {
        get { splitLists ?? [:] }
        set { splitLists = newValue.filter { !$0.value.isEmpty } }
    }
    public var nextDepth = 1
    /// Storleksminne per app: [fw, fh] som andel av skärmen, så det skalar mellan skärmar.
    public var sizes: [String: [Double]] = [:]
    public init() {}

    public var out: Record? { records.first { $0.pose.isOut } }
    public func out(on screen: String) -> Record? { records.first { $0.pose.isOut && $0.screen == screen } }
    public func record(_ id: Int) -> Record? { records.first { $0.id == id } }
    public func side(_ s: Side, on screen: String, excluding: Int? = nil) -> [Record] {
        records.filter { $0.side == s && $0.screen == screen && $0.id != excluding }.sorted { $0.depth < $1.depth }
    }
    /// Records på samma sida och skärm som ligger över `r`, nerifrån och upp.
    public func above(_ r: Record) -> [Record] {
        records.filter { $0.screen == r.screen && $0.side == r.side && $0.id != r.id && $0.isAbove(r) }
            .sorted { $1.isAbove($0) }
    }
    /// De av `above(r)` som måste lyftas när `r` hamnat överst, nerifrån och upp. Bara ordning som
    /// syns räknas: en ruta som inte överlappar `r`, eller någon som redan lyfts över den, ligger
    /// rätt som den är. Varje lyft kostar ett fokusbyte, så de som inte behövs hoppas över.
    public func toRaise(over r: Record, zones: [String: Zones]) -> [Record] {
        guard let base = target(for: r, zones: zones) else { return above(r) }
        var lifted = [base]
        return above(r).filter { o in
            guard let f = target(for: o, zones: zones) else { return true }
            guard lifted.contains(where: f.intersects) else { return false }
            lifted.append(f)
            return true
        }
    }
    public func main(on screen: String) -> Main? { mains[screen] }
    public func isMain(_ id: Int) -> Bool { mains.values.contains { $0.id == id } || isTile(id) }
    public func isTile(_ id: Int) -> Bool { tiles.values.contains { $0.contains { $0.id == id } } }
    /// Skärmen ett tilat fönster ligger på.
    public func tileScreen(_ id: Int) -> String? { tiles.first { $0.value.contains { $0.id == id } }?.key }

    /// Fönstret delar scenen på `screen` och blir det valda där. Står det redan i listan behåller
    /// det sin plats; annars läggs det sist (dwindle: det delar det senaste fönstrets ruta).
    public mutating func addTile(_ id: Int, pre: Rect?, on screen: String) {
        removeTile(id, except: screen)
        var list = tiles[screen] ?? []
        if let i = list.firstIndex(where: { $0.id == id }) {
            mains[screen] = list[i]
        } else {
            let m = Main(id: id, pre: pre)
            list.append(m)
            mains[screen] = m
        }
        tiles[screen] = list
    }

    /// Fönstret delar inte längre någon scen. Var det den valda tar det senaste kvar över.
    public mutating func removeTile(_ id: Int, except keep: String? = nil) {
        for (k, list) in tiles where k != keep && list.contains(where: { $0.id == id }) {
            let rest = list.filter { $0.id != id }
            // Delningen fönstret var första del av försvinner; var det sist, delningen före det.
            if var sp = tileSplits[k], let i = list.firstIndex(where: { $0.id == id }) {
                let j = min(i, list.count - 2)
                if sp.indices.contains(j) { sp.remove(at: j) }
                tileSplits[k] = Array(sp.prefix(max(rest.count - 1, 0)))
            }
            tiles[k] = rest
            if mains[k]?.id == id { mains[k] = rest.last }
        }
    }

    /// Två tilade fönster på samma skärm byter plats i ordningen, och därmed rutor.
    public mutating func swapTiles(_ a: Int, _ b: Int) {
        guard let sid = tileScreen(a), tileScreen(b) == sid, var list = tiles[sid],
              let i = list.firstIndex(where: { $0.id == a }), let j = list.firstIndex(where: { $0.id == b }) else { return }
        list.swapAt(i, j)
        tiles[sid] = list
    }

    /// Rutorna på scenen `stage` på skärmen `screen`, i fönstrens ordning. `extra` rutor till på
    /// slutet: där ett fönster som läggs till skulle hamna.
    public func tileRects(on screen: String, stage: Rect, gap: Double, extra: Int = 0) -> [Rect] {
        dwindle(stage, count: (tiles[screen]?.count ?? 0) + extra, gap: gap, ratios: tileSplits[screen] ?? [])
    }

    /// Rutan ett tilat fönster ska ha på scenen `stage`.
    public func tileFrame(_ id: Int, stage: Rect, gap: Double) -> Rect? {
        guard let sid = tileScreen(id), let list = tiles[sid], let i = list.firstIndex(where: { $0.id == id }) else { return nil }
        return tileRects(on: sid, stage: stage, gap: gap)[i]
    }

    /// Man drar i en kant på ett tilat fönster så att det fått ramen `got`: delningarna kanten
    /// ligger mot följer med. True om någon ändrades.
    @discardableResult
    public mutating func resizeTile(_ id: Int, to got: Rect, stage: Rect, gap: Double) -> Bool {
        guard let sid = tileScreen(id), let list = tiles[sid], let i = list.firstIndex(where: { $0.id == id }) else { return false }
        let old = tileSplits[sid] ?? []
        let new = resizedTileRatios(stage, count: list.count, gap: gap, ratios: old, index: i, to: got)
        let padded = (0..<new.count).map { $0 < old.count ? old[$0] : 0.5 }
        guard new != padded else { return false }
        tileSplits[sid] = new
        return true
    }

    // MARK: Ändringar

    public mutating func stash(id: Int, side: Side, frame: Rect, app: String, bundleID: String?, title: String,
                               centerY: Double?, zones z: Zones, settings s: Settings) {
        guard let side = z.pick(side) else { return }
        if let i = records.firstIndex(where: { $0.id == id }) {
            records[i].side = side; records[i].screen = z.screenID
        } else {
            removeTile(id)      // först: en vald ruta lämnar över till den senaste kvar
            for (k, m) in mains where m.id == id { mains[k] = nil }
            let (w, h) = arrivalSize(app: app, zones: z, settings: s)
            records.append(Record(id: id, screen: z.screenID, side: side, y: frame.y, w: w, h: h, depth: nextDepth,
                                  app: app, bundleID: bundleID, title: title, pre: frame))
            nextDepth += 1
        }
        if let i = records.firstIndex(where: { $0.id == id }) { records[i].pose = .landing }
        if let cy = centerY { insert(id, at: cy, side: side, screen: z.screenID) }
        restack(zones: [z.screenID: z], settings: s)
    }

    /// Drag (spec 4.2, "the drop point"): rutan tar platsen i stapeln där pekaren släppte den,
    /// före första ruta vars mitt ligger under `y`. Stapeln ordnas efter djup, så djupen byts
    /// sinsemellan; samma värden, ny ordning.
    mutating func insert(_ id: Int, at y: Double, side: Side, screen: String) {
        let others = self.side(side, on: screen, excluding: id)
        let at = others.firstIndex { $0.y + $0.h / 2 > y } ?? others.count
        var order = others.map(\.id)
        order.insert(id, at: at)
        let depths = order.compactMap { o in records.first { $0.id == o }?.depth }.sorted()
        for (k, o) in order.enumerated() {
            if let i = records.firstIndex(where: { $0.id == o }) { records[i].depth = depths[k] }
        }
    }

    public mutating func unstash(id: Int, zones: [String: Zones], settings s: Settings) -> Rect? {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return nil }
        let pre = records[i].pre
        records.remove(at: i)
        restack(zones: zones, settings: s)
        return pre
    }

    /// Super+klick: stashen och scenfönstret byter plats, inte storlek. Scenfönstret tar stashens
    /// sida, plats och djup i sin egen apps storlek i rännan; stashen blir huvud. Med stashens
    /// storlek kom det ut nästa gång i en storlek ingen gett det. Utan scenfönster (`tile` nil)
    /// tar stashen bara scenen.
    public mutating func swap(stash id: Int, tile: (id: Int, frame: Rect, app: String, bundleID: String?, title: String)?,
                              zones: [String: Zones], settings s: Settings, tiling: Bool = false) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let r = records[i]
        if let t = tile, t.id != id {
            let pre = mains[r.screen].flatMap { $0.id == t.id ? $0.pre : nil } ?? t.frame
            let (w, h) = zones[r.screen].map { arrivalSize(app: t.app, zones: $0, settings: s) } ?? (r.w, r.h)
            records[i] = Record(id: t.id, screen: r.screen, side: r.side, y: r.y, w: w, h: h, pose: .landing,
                                depth: r.depth, app: t.app, bundleID: t.bundleID, title: t.title, pre: pre)
        } else {
            records.remove(at: i)
        }
        // Med tiling tar stashen scenfönstrets plats i ordningen; utan scenfönster läggs den sist.
        if tiling {
            var list = tiles[r.screen] ?? []
            let m = Main(id: id, pre: r.pre)
            if let t = tile, let k = list.firstIndex(where: { $0.id == t.id }) { list[k] = m } else { list.append(m) }
            tiles[r.screen] = list
        }
        mains[r.screen] = Main(id: id, pre: r.pre)
    }

    /// Rutan har en annan storlek än modellen. `remember`: storleken gavs för hand och blir appens
    /// i rännan. Annars (appen vägrade storleken) tas den bara av rutan, som på Windows: en apps
    /// minsta storlek ska inte skriva över den storlek användaren gett. `tolerance`: mindre skillnad
    /// än så räknas inte. En vägrad storlek tas med 1 px: annars skiljer sig modellen från fönstret
    /// för alltid (Terminal rundar till hela tecken) och storleken sätts om vid varje omläggning.
    public mutating func adoptSize(id: Int, real: Rect, zones: [String: Zones], remember: Bool = true, tolerance: Double = 8) {
        guard let i = records.firstIndex(where: { $0.id == id }) else { return }
        let r = records[i]
        if abs(real.w - r.w) > tolerance || abs(real.h - r.h) > tolerance {
            records[i].w = real.w; records[i].h = real.h
            if remember, let z = zones[r.screen] { sizes[r.app] = [real.w / z.screen.w, real.h / z.screen.h] }
        }
    }

    public func arrivalSize(app: String, zones z: Zones, settings s: Settings) -> (Double, Double) {
        // Taket gäller standardstorleken. En storlek appen minns ges tillbaka hel: med tak kom en
        // bredd över halva skärmen tillbaka som halv varje gång.
        var fw = min(s.dockWidthFraction, s.dockWidthMax), fh = min(s.dockHeightFraction, s.dockHeightMax)
        if let m = sizes[app], m.count == 2 { fw = min(m[0], 1); fh = min(m[1], 1) }
        return (floor(z.screen.w * fw), max(s.minStashHeight, floor(z.screen.h * fh)))
    }

    /// Fönstrets titel ändrades. Tom titel ignoreras: det är oftast en läsning som misslyckades.
    /// Returnerar true om något ändrades.
    public mutating func setTitle(id: Int, _ title: String) -> Bool {
        guard !title.isEmpty, let i = records.firstIndex(where: { $0.id == id }), records[i].title != title else { return false }
        records[i].title = title
        return true
    }

    /// Rutor på en sida som inte längre har ränna (sparade från en körning med annan skärmlayout)
    /// flyttar till den andra sidan.
    public mutating func moveOffMissingSides(zones: [String: Zones]) {
        for i in records.indices {
            if let z = zones[records[i].screen], !z.has(records[i].side), let p = z.pick(records[i].side) { records[i].side = p }
        }
    }

    /// Lägger om stapeln per skärm och sida. Ordning = djup (ankomst).
    public mutating func restack(zones: [String: Zones], settings s: Settings) {
        for (sid, z) in zones {
            for side in [Side.left, .right] {
                let list = self.side(side, on: sid)
                let ys = stackColumn(heights: list.map(\.h), screen: z.screen, gap: s.stackGap, spineRun: s.spineRun)
                for (r, y) in zip(list, ys) {
                    if let i = records.firstIndex(where: { $0.id == r.id }) { records[i].y = y }
                }
            }
        }
    }

    /// Flyttar allt på skärm `a` till skärm `b`: records, deras ram före stash och huvudet.
    /// Läge och storlek skalas så att de tar samma andel av skärmen.
    public mutating func moveScreen(from a: Zones, to b: Zones) {
        guard a.screenID != b.screenID else { return }
        func map(_ r: Rect) -> Rect { Zones.map(r, from: a.screen, to: b.screen) }
        for i in records.indices where records[i].screen == a.screenID {
            let f = map(Rect(x: 0, y: records[i].y, w: records[i].w, h: records[i].h))
            records[i].screen = b.screenID
            records[i].y = f.y; records[i].w = f.w; records[i].h = f.h
            records[i].pre = map(records[i].pre)
            if !b.has(records[i].side), let p = b.pick(records[i].side) { records[i].side = p }
            records[i].y = min(max(records[i].y, b.screen.y - records[i].h / 2), b.screen.maxY - records[i].h / 2)
        }
        if var m = mains[a.screenID] {
            mains[a.screenID] = nil
            if mains[b.screenID] == nil { m.pre = m.pre.map(map); mains[b.screenID] = m }
        }
        if let moved = tiles[a.screenID] {
            tiles[a.screenID] = nil
            tileSplits[a.screenID] = nil
            let have = Set((tiles[b.screenID] ?? []).map(\.id))
            tiles[b.screenID] = (tiles[b.screenID] ?? []) + moved.filter { !have.contains($0.id) }.map { Main(id: $0.id, pre: $0.pre.map(map)) }
        }
    }

    /// Skärmar ändrades: flytta records från försvunna skärmar till `fallback`, skala om de som blev kvar.
    public mutating func zonesChanged(old: [String: Zones], new: [String: Zones], fallback: String) {
        if let f = new[fallback] {
            for (sid, oz) in old where new[sid] == nil { moveScreen(from: oz, to: f) }
        }
        for i in records.indices {
            if new[records[i].screen] == nil { records[i].screen = fallback }
            guard let z = new[records[i].screen] else { continue }
            if let o = old[records[i].screen], o.screen != z.screen {
                records[i].y = floor(records[i].y * (z.screen.h / o.screen.h))
                records[i].w = floor(records[i].w * (z.screen.w / o.screen.w))
                records[i].h = floor(records[i].h * (z.screen.h / o.screen.h))
            }
            if !z.has(records[i].side), let p = z.pick(records[i].side) { records[i].side = p }
            records[i].y = min(max(records[i].y, z.screen.y - records[i].h / 2), z.screen.maxY - records[i].h / 2)
        }
        for k in mains.keys where new[k] == nil { mains[k] = nil }
        for k in tiles.keys where new[k] == nil { tiles[k] = nil }
        handle(.zonesChanged)
    }

    /// Kör en händelse genom alla records. Returnerar true om någon pose ändrades.
    @discardableResult
    public mutating func handle(_ ev: Event, target: Int? = nil, clickHold: Bool = false) -> Bool {
        var changed = false
        for i in records.indices {
            let targeted = target == nil ? true : records[i].id == target
            // Riktade händelser: utan target gäller de ingen.
            let isTargetedEvent = [Event.enter, .press, .release, .landed].contains(ev)
            let t = isTargetedEvent ? (records[i].id == target) : targeted
            if let to = transition(from: records[i].pose, event: ev, targeted: t, clickHold: clickHold), to != records[i].pose {
                records[i].pose = to; changed = true
            }
        }
        return changed
    }

    public func target(for r: Record, zones: [String: Zones]) -> Rect? {
        guard let z = zones[r.screen] else { return nil }
        return place(side: r.side, y: r.y, w: r.w, h: r.h, out: r.pose.isOut, visible: z.visible(id: r.id), zones: z)
    }
}
