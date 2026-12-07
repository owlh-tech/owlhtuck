import Foundation

/// En stashad ruta. Fönstret självt (AXUIElement) lever i appen; kärnan känner bara id.
public struct Record: Codable, Equatable {
    public var id: Int                // app-intern nyckel
    public var screen: String         // Zones.screenID
    public var side: Side
    public var y: Double              // överkant; ger ordningen i stapeln, som sedan sätter avstånden
    public var w: Double
    public var h: Double
    public var pose: Pose
    public var depth: Int             // ankomstordning; avgör bara mellan rutor på samma höjd
    public var app: String
    public var bundleID: String?
    public var title: String
    public var pre: Rect              // ram före stash, återställs vid avstash
    public init(id: Int, screen: String, side: Side, y: Double, w: Double, h: Double, pose: Pose = .rest, depth: Int,
                app: String, bundleID: String?, title: String, pre: Rect) {
        self.id = id; self.screen = screen; self.side = side; self.y = y; self.w = w; self.h = h; self.pose = pose
        self.depth = depth; self.app = app; self.bundleID = bundleID; self.title = title; self.pre = pre
    }

    /// Z-ordning i rännan: den längre ner ligger över, så att varje ruta behåller sin överkant synlig.
    public func isAbove(_ o: Record) -> Bool { (y, depth) > (o.y, o.depth) }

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
    /// Stapeln på en sida, uppifrån och ner (bakifrån och fram).
    public func side(_ s: Side, on screen: String) -> [Record] {
        records.filter { $0.side == s && $0.screen == screen }.sorted { $1.isAbove($0) }
    }
    /// Rutorna som måste lyftas för att staplarna ska ligga i sin ordning, nerifrån och upp. `z`: alla
    /// fönsters verkliga ordning, främst först; en ruta som inte finns där syns inte och räknas inte.
    /// Ett lyft lägger rutan överst, så de som ska ligga över en lyft ruta måste lyftas efter den. Bara
    /// ordning som syns räknas (rutor som överlappar): varje lyft kostar ett fokusbyte.
    /// En utfälld ruta räknas inte, den ska ligga överst.
    public func toRaise(z: [Int], on screens: Set<String>? = nil, zones: [String: Zones]) -> [Int] {
        var out: [Int] = []
        for sid in zones.keys.sorted() where screens?.contains(sid) != false {
            for s in [Side.left, .right] {
                var below: [(frame: Rect, rank: Int)] = []      // lägre tal = längre fram
                var lifted = 0
                for r in side(s, on: sid) where !r.pose.isOut {
                    guard var rank = z.firstIndex(of: r.id), let f = target(for: r, zones: zones) else { continue }
                    if below.contains(where: { $0.rank < rank && $0.frame.intersects(f) }) {
                        lifted += 1; rank = -lifted
                        out.append(r.id)
                    }
                    below.append((f, rank))
                }
            }
        }
        return out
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

    /// Platsen i stapeln: `top` är överkanten där rutan släpptes (drag), `centerY` fönstrets mitt där det
    /// låg. Utan någon av dem tas mitten ur `frame`, och en ruta som redan är stash behåller sin höjd.
    public mutating func stash(id: Int, side: Side, frame: Rect, app: String, bundleID: String?, title: String,
                               centerY: Double?, top: Double? = nil, zones z: Zones, settings s: Settings) {
        guard let side = z.pick(side) else { return }
        if let i = records.firstIndex(where: { $0.id == id }) {
            records[i].side = side; records[i].screen = z.screenID
        } else {
            removeTile(id)      // först: en vald ruta lämnar över till den senaste kvar
            for (k, m) in mains where m.id == id { mains[k] = nil }
            let (w, h) = arrivalSize(app: app, zones: z, settings: s)
            records.append(Record(id: id, screen: z.screenID, side: side, y: frame.midY - h / 2, w: w, h: h, depth: nextDepth,
                                  app: app, bundleID: bundleID, title: title, pre: frame))
            nextDepth += 1
        }
        if let i = records.firstIndex(where: { $0.id == id }) {
            records[i].pose = .landing
            // Släppt mot överkanten: överst. Fönstret kan inte dras längre upp än så på macOS, och
            // stod annars lika högt som den första rutan och hamnade under den.
            if let t = top { records[i].y = t <= z.screen.y + Self.topReach ? z.screen.y - 1 : t }
            else if let c = centerY { records[i].y = c - records[i].h / 2 }
        }
        restack(zones: [z.screenID: z], settings: s)
    }
    private static let topReach = 26.0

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

    /// Stapeln på en sida, med varje rutas plats och synliga remsa.
    public func slots(_ side: Side, on z: Zones, settings s: Settings) -> [PileSlot] {
        pile(self.side(side, on: z.screenID).map { PileItem(id: $0.id, y: $0.y, h: $0.h, seq: $0.depth) },
             zones: z, minSpan: s.spineRun)
    }

    /// Lägger om staplarna per skärm och sida. Ordningen är rutornas överkanter.
    public mutating func restack(zones: [String: Zones], settings s: Settings) {
        for z in zones.values {
            for slot in slots(.left, on: z, settings: s) + slots(.right, on: z, settings: s) {
                if let i = records.firstIndex(where: { $0.id == slot.id }) { records[i].y = slot.y }
            }
        }
    }

    // MARK: Skärmar som kopplas ur och in

    /// Skärmen `a` kopplades ur: dess stashar blir stashar på `b`, på samma sida, och huvudet tar scenen
    /// där om den är fri. Läge och storlek tar samma andel av skärmen. Var allt låg minns `away`.
    /// Ger huvudet om scenen var upptagen: det ska stashas på `b`. Med tiling delar rutorna scenen där.
    public mutating func unplug(_ a: Zones, to b: Zones, away: inout Away) -> Main? {
        guard a.screenID != b.screenID else { return nil }
        func map(_ r: Rect) -> Rect { Zones.map(r, from: a.screen, to: b.screen) }
        for i in records.indices where records[i].screen == a.screenID {
            let r = records[i]
            // Första hemmet gäller: en ruta som bara stod här i väntan på sin egen skärm hör hemma där.
            if !away.hasHome(r.id) { away.stashes[r.id] = Away.Home(record: r, frame: a.screen) }
            let f = map(Rect(x: a.screen.x, y: r.y, w: r.w, h: r.h))
            records[i].screen = b.screenID
            records[i].y = f.y; records[i].w = f.w; records[i].h = f.h
            records[i].pre = map(r.pre)
            records[i].side = b.pick(r.side) ?? r.side
        }
        let main = mains.removeValue(forKey: a.screenID)
        let tiled = tiles[a.screenID] ?? []
        let own = (tiled.isEmpty ? [main].compactMap { $0 } : tiled).filter { !away.hasHome($0.id) }
        if !own.isEmpty {
            away.stages[a.screenID] = Away.Stage(windows: own, main: own.first { $0.id == main?.id } ?? own[0],
                                                 splits: own.count == tiled.count ? tileSplits[a.screenID] ?? [] : [],
                                                 frame: a.screen)
        }
        func moved(_ m: Main) -> Main { Main(id: m.id, pre: m.pre.map(map)) }
        if !tiled.isEmpty {
            tiles[a.screenID] = nil
            tileSplits[a.screenID] = nil
            tiles[b.screenID] = (tiles[b.screenID] ?? []) + tiled.map(moved)
            if mains[b.screenID] == nil { mains[b.screenID] = main.map(moved) }
            return nil
        }
        guard let m = main else { return nil }
        if mains[b.screenID] == nil { mains[b.screenID] = moved(m); return nil }
        return moved(m)
    }

    /// Skärmen `z` är tillbaka: dess stashar går hem till sin sida och höjd, och huvudet (med tiling alla
    /// rutorna) får sin scen igen, vad det än varit under tiden. Ger fönstren som fick scenen.
    public mutating func plugIn(_ z: Zones, away: inout Away, tiling: Bool) -> [Int] {
        for (id, h) in away.stashes where h.screen == z.screenID {
            away.stashes[id] = nil
            guard let i = records.firstIndex(where: { $0.id == id }), let side = z.pick(h.side) else { continue }
            let f = Zones.map(Rect(x: h.frame.x, y: h.y, w: h.w, h: h.h), from: h.frame, to: z.screen)
            records[i].screen = z.screenID; records[i].side = side
            records[i].y = f.y; records[i].w = f.w; records[i].h = f.h
            records[i].pre = Zones.map(h.pre, from: h.frame, to: z.screen)
        }
        guard let st = away.stages.removeValue(forKey: z.screenID) else { return [] }
        func home(_ m: Main) -> Main { Main(id: m.id, pre: m.pre.map { Zones.map($0, from: st.frame, to: z.screen) }) }
        let back = (tiling ? st.windows : [st.main]).map(home)
        for m in back {
            records.removeAll { $0.id == m.id }
            removeTile(m.id)
            for (k, o) in mains where o.id == m.id { mains[k] = nil }
        }
        if tiling {
            tiles[z.screenID] = back
            if back.count > 1 { tileSplits[z.screenID] = st.splits }
        }
        mains[z.screenID] = home(st.main)
        return back.map(\.id)
    }

    /// Skärmarnas mått eller rännor ändrades: skala om rutorna på dem som finns kvar.
    public mutating func zonesChanged(old: [String: Zones], new: [String: Zones]) {
        for i in records.indices {
            guard let z = new[records[i].screen] else { continue }
            if let o = old[records[i].screen], o.screen != z.screen {
                let r = records[i]
                let f = Zones.map(Rect(x: o.screen.x, y: r.y, w: r.w, h: r.h), from: o.screen, to: z.screen)
                records[i].y = f.y; records[i].w = f.w; records[i].h = f.h
            }
            if let p = z.pick(records[i].side) { records[i].side = p }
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

/// Det som minns om urkopplade skärmar. Sparas inte: en omstart däremellan glömmer det.
public struct Away: Equatable {
    public struct Home: Equatable {
        public var screen: String, side: Side, y: Double, w: Double, h: Double, pre: Rect
        public var frame: Rect      // skärmens ram då; den kan komma tillbaka på en annan plats
        init(record r: Record, frame: Rect) {
            screen = r.screen; side = r.side; y = r.y; w = r.w; h = r.h; pre = r.pre; self.frame = frame
        }
    }
    public struct Stage: Equatable {
        public var windows: [Main]  // huvudet, eller alla rutor med tiling, i ordning
        public var main: Main
        public var splits: [Double]
        public var frame: Rect
    }
    public var stashes: [Int: Home] = [:]
    public var stages: [String: Stage] = [:]
    public init() {}

    public func hasHome(_ id: Int) -> Bool {
        stashes[id] != nil || stages.values.contains { $0.windows.contains { $0.id == id } }
    }
    /// Fönster som hör hemma på en urkopplad skärms scen.
    public var stageIDs: Set<Int> { Set(stages.values.flatMap { $0.windows.map(\.id) }) }

    /// Fönstret är stängt, eller användaren har själv lagt det någon annanstans.
    public mutating func forget(_ id: Int) {
        stashes[id] = nil
        for (k, var st) in stages where st.windows.contains(where: { $0.id == id }) {
            st.windows.removeAll { $0.id == id }
            st.splits = []
            if st.main.id == id, let m = st.windows.last { st.main = m }
            stages[k] = st.windows.isEmpty ? nil : st
        }
    }
}
