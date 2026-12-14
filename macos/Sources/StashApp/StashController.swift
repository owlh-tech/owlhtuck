import AppKit
import StashCore

/// Ägaren. Bara den här klassen flyttar stashade fönster. Övriga delar rapporterar
/// pekarläge eller avsikt (spec, sektion 8: "one owner, model then diff").
final class StashController {
    /// Inställningarna som går att ändra i inställningsfönstret. Varje värde sparas för sig i
    /// UserDefaults, så att ett nytt fält i `Settings` inte gör de sparade ogiltiga.
    static let bools: [String: WritableKeyPath<Settings, Bool>] = [
        "clickHold": \.clickHold, "leftEnabled": \.leftEnabled, "rightEnabled": \.rightEnabled,
        "badges": \.badges, "spineColors": \.spineColors, "spineTitles": \.spineTitles, "stashAppSiblings": \.stashAppSiblings, "shake": \.shake,
        "tiling": \.tiling, "fillNewWindows": \.fillNewWindows, "hairline": \.hairline]
    static let numbers: [String: WritableKeyPath<Settings, Double>] = [
        "gutterFraction": \.gutterFraction, "gutterMax": \.gutterMax, "stageMargin": \.stageMargin,
        "dockWidthFraction": \.dockWidthFraction, "dockHeightFraction": \.dockHeightFraction,
        "jitter": \.jitter, "dragEdge": \.dragEdge,
        "animationDuration": \.animationDuration, "minStashHeight": \.minStashHeight, "tileGap": \.tileGap]

    static func loadSettings() -> Settings {
        var s = Settings()
        let d = UserDefaults.standard
        for (k, p) in bools { if let v = d.object(forKey: k) as? Bool { s[keyPath: p] = v } }
        for (k, p) in numbers { if let v = d.object(forKey: k) as? Double { s[keyPath: p] = v } }
        return s
    }

    private(set) var settings = StashController.loadSettings()

    /// Skärmar (display-UUID) utan tuck. Minns även skärmar som inte är inkopplade just nu.
    private(set) var disabledScreens = Set(UserDefaults.standard.stringArray(forKey: "disabledScreens") ?? [])

    /// Hela utkastet från inställningsfönstret på en gång: sparas, och allt läggs om en enda gång.
    /// En skärm som stängs av får sina stashar tillbakalagda och släpper huvudet; en som slås på tas
    /// över som vid start.
    func apply(_ new: Settings, disabledScreens off: Set<String>) {
        var new = new
        if !new.leftEnabled && !new.rightEnabled { new.leftEnabled = settings.leftEnabled; new.rightEnabled = settings.rightEnabled }
        let old = settings, oldOff = disabledScreens
        guard new != old || off != oldOff else { return }
        settings = new
        let d = UserDefaults.standard
        for (k, p) in Self.bools where new[keyPath: p] != old[keyPath: p] { d.set(new[keyPath: p], forKey: k) }
        for (k, p) in Self.numbers where new[keyPath: p] != old[keyPath: p] { d.set(new[keyPath: p], forKey: k) }
        if off != oldOff { disabledScreens = off; d.set(off.sorted(), forKey: "disabledScreens") }

        animator.duration = new.animationDuration
        // Avstängt medan en ruta hålls kvar efter ett klick: släpp den, pekaren avgör.
        if old.clickHold && !new.clickHold, let o = model.out, o.pose == .held { handle(.release, target: o.id); dwell.reset() }
        if new.badges != old.badges { if new.badges { pollBadges() } else { badges = [:] } }

        let closed = off.subtracting(oldOff)
        for r in model.records where closed.contains(r.screen) { unstash(r.id, refresh: false) }
        for k in closed { model.mains[k] = nil; model.tiles[k] = nil; away.stages[k] = nil }
        let before = zones
        zones = Self.buildZones(settings, skipping: disabledScreens)
        guard enabled else { return }
        if zones != before { relayout(from: before) }
        if new.tiling != old.tiling { tilingToggled() }
        refresh()
        if zones != before || new.tiling != old.tiling { orderPiles() }
    }

    /// Egna färger på taggarna: bundle-id -> "#rrggbb". Saknas appen gäller ikonens färg.
    var appColors: [String: String] = UserDefaults.standard.dictionary(forKey: "appColors") as? [String: String] ?? [:] {
        didSet {
            guard appColors != oldValue else { return }
            UserDefaults.standard.set(appColors, forKey: "appColors")
            if enabled { renderSpines() }
        }
    }

    /// Appar användaren aldrig vill stasha. Läggs en app till avstashas dess fönster.
    var userIgnoredApps: [String] = UserDefaults.standard.stringArray(forKey: "ignoredApps") ?? [] {
        didSet {
            UserDefaults.standard.set(userIgnoredApps, forKey: "ignoredApps")
            // Även som huvud släpps appens fönster, annars läggs det tillbaka på scenen när det flyttas.
            for list in model.tiles.values {
                for m in list where windows[m.id].map({ userIgnoredApps.contains($0.appName) }) == true { model.removeTile(m.id) }
            }
            for (k, m) in model.mains where windows[m.id].map({ userIgnoredApps.contains($0.appName) }) == true { model.mains[k] = nil }
            for r in model.records where userIgnoredApps.contains(r.app) { unstash(r.id) }
        }
    }

    private(set) var model = Model()
    private var zones: [String: Zones] = [:]
    private var windows: [Int: AXWindow] = [:]      // id -> fönster
    private var ids: [AXWindow: Int] = [:]
    private var nextID = 1
    private var real: [Int: Rect] = [:]              // senast lästa verkliga ram
    private var enabled = false {
        didSet {
            guard enabled != oldValue else { return }
            if enabled { EdgeTiling.hold(SystemEdgeTiling.shared) } else { EdgeTiling.release(SystemEdgeTiling.shared) }
        }
    }
    private var away = Away()                        // var fönstren från urkopplade skärmar hör hemma

    private var dwell: Dwell<String>
    private var sampler: Timer?
    private var badgeTimer: Timer?
    private var focusSettle: DispatchWorkItem?
    private let focusWatcher = FocusWatcher()
    private let windowWatcher = WindowWatcher(WindowWatcher.stashes)
    private let minimizedWatcher = WindowWatcher(WindowWatcher.minimized)
    private let mainWatcher = WindowWatcher(WindowWatcher.mains)
    private var filled: [Int: Rect] = [:]               // ramen vi senast gav ett fönster på scenen
    private var tileTargets: [Int: Rect] = [:]          // rutan vi senast lade ett tilat fönster i
    private var tileSettle: DispatchWorkItem?
    private var resizeCandidates: Set<Int> = []         // tilade fönster vars kant trycket låg vid
    private var resizingTile: Int?                      // det tilade fönster man drar i kanten på just nu
    private var userShaped = Set<Int>()                 // huvudfönster man själv flyttat eller ändrat med musen
    private var ownSize = Set<Int>()                    // huvudfönster som öppnades i sin egen storlek (`fillNewWindows` av)
    private var insisted: [Int: Rect] = [:]             // ramen appen hade när vi senast rättade den
    private var minimizedHome: [AXWindow: Rect] = [:]   // minimerade som stash: ramen de får när de tas upp
    private var inFullScreen = Set<Int>()               // stashar i helskärm: rörs inte förrän de lämnat den
    private var clickedOut: Int?                        // utfälld ruta man tryckt i: bara då minns vi dess storlek
    private let missionControl = MissionControlWatcher()
    private let spines = SpineOverlay()
    private let hairline = Hairline()
    private let openWatcher = OpenWatcher()
    private var opening: [AXWindow] = []                // nya fönster som väntar på att läggas på scenen
    private var openSettle: DispatchWorkItem?
    private var startedWith = Set<pid_t>()              // appar som redan körde: deras fönster är inte nya
    private let settleWatcher = WindowWatcher(WindowWatcher.moved)
    private var screensChangedAt = Date.distantPast
    private var resettled: [Int: Rect] = [:]            // ramen macOS gav en stash när vi senast lade tillbaka den
    private lazy var animator = Animator(duration: settings.animationDuration)
    private var badges: [String: String] = [:]

    var ignoredApps: Set<String> { Self.builtInIgnored.union(userIgnoredApps) }
    private static let builtInIgnored: Set<String> = ["OwlhTuck", "SecurityAgent", "UserNotificationCenter", "CoreServicesUIAgent",
                                    "Notification Center", "Control Center", "Spotlight", "Dock", "loginwindow", "Installer"]

    init() {
        zones = Self.buildZones(settings, skipping: disabledScreens)
        dwell = Dwell(samples: settings.dwellSamples)
        sampler = Timer.scheduledTimer(withTimeInterval: settings.samplePeriod, repeats: true) { [weak self] _ in self?.sample() }
        badgeTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.pollBadges() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            self?.appActivated((note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.screensChanged() }
        focusWatcher.onChange = { [weak self] in self?.focusChangedInApp() }
        windowWatcher.onChange = { [weak self] in self?.refresh() }
        windowWatcher.onTitle = { [weak self] in self?.titlesChanged() }
        mainWatcher.onWindow = { [weak self] w in self?.mainChanged(w) }
        settleWatcher.onWindow = { [weak self] w in self?.stashMoved(w) }
        openWatcher.onOpen = { [weak self] w in self?.opened(w) }
        minimizedWatcher.onChange = { [weak self] in self?.restoreMinimized() }
        // Göms, visas eller avslutas en app, eller byts skrivbord: taggarna följer fönstren.
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
                  NSWorkspace.activeSpaceDidChangeNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                self?.renderSpines()
                if self?.settings.tiling == true, n == NSWorkspace.didHideApplicationNotification { self?.refresh() }
            }
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.leftFullScreen()
        }
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let a = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.watchOpens(a) }
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            if let a = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                self?.openWatcher.forget(a.processIdentifier)
                self?.startedWith.remove(a.processIdentifier)
            }
            self?.refresh()
        }
        if let a = NSWorkspace.shared.frontmostApplication { focusWatcher.watch(a.processIdentifier) }
        missionControl.onExit = { [weak self] in self?.missionControlClosed() }
        missionControl.watch()
        AX.useNormalTimeout()
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy != .prohibited {
            startedWith.insert(a.processIdentifier)
            _ = openWatcher.watch(a.processIdentifier)
        }
        Persistence.restore(into: self)
        startMode()
    }

    /// Start av appen slår på läget på alla skärmar (som ⌘⌥M på var och en): fönstret i fokus blir
    /// huvud på sin skärm, på de andra det översta fönstret på scenen, och alla övriga stashas.
    /// Till skillnad från ⌘⌥M tas även fönster som ligger i en ränna, mest utanför skärmen: det är
    /// stashar från en tidigare körning som inte gick att återta, och de ska inte behöva stashas om.
    private func startMode() {
        enabled = true
        let focused = takeOver()
        refresh()
        focus(focused ?? zoneAtPointer().flatMap { model.mains[$0.screenID] }.flatMap { windows[$0.id] }, ordering: nil)
    }

    /// Startens jobb på skärmarna `only` (alla om nil): huvud och stashar, bara modellen och
    /// huvudets ram. Ger fönstret i fokus om det gick att ta.
    @discardableResult
    private func takeOver(_ only: Set<String>? = nil) -> AXWindow? {
        let eligible = { (w: AXWindow) in
            w.isEligible(minW: self.settings.eligibleMinW, minH: self.settings.eligibleMinH, ignoredApps: self.ignoredApps)
        }
        let focused = AX.focusedWindow().flatMap { eligible($0) && !isStashed($0) ? $0 : nil }
        var loose: [String: [(AXWindow, Rect)]] = [:]
        for w in AX.allWindows() where !isStashed(w) && ids[w].map(model.isTile) != true && eligible(w) && w.app?.isHidden != true {
            guard let f = w.frame, let sid = Screen.idNearest(f) else { continue }
            loose[sid, default: []].append((w, f))
        }
        for (sid, ws) in loose where only?.contains(sid) != false {
            guard let z = zones[sid] else { continue }
            let keep = focused.flatMap { f in ws.contains { $0.0 == f } ? f : nil }
                ?? model.mains[sid].flatMap { windows[$0.id] } ?? stageWindow(on: z)
            let go = ws.filter { $0.0 != keep }.sorted { ($0.1.y, $0.1.x) < ($1.1.y, $1.1.x) }
            for ((w, _), side) in zip(go, othersSides(go.map(\.1), on: z)) { stash(w, side: side, zones: z, apply: false) }
            guard let keep else { continue }
            let keepID = id(for: keep)
            setMain(keepID, pre: keep.frame, on: z)
            fill(keep, stageFrame(keepID, on: z))
        }
        return focused
    }

    /// Zoner per skärm, utom avstängda. En kant mot en grannskärm har ingen ränna (se `Zones`),
    /// även om grannen är avstängd: det som hänger över kanten syns där ändå.
    static func buildZones(_ s: Settings, skipping off: Set<String>) -> [String: Zones] {
        var out: [String: Zones] = [:]
        let screens = Screen.all(), fulls = screens.map(\.full)
        for sc in screens where !off.contains(sc.id) {
            let seam = seams(of: sc.full, among: fulls)
            out[sc.id] = Zones(screenID: sc.id, screen: sc.frame, full: sc.full, settings: s, seamLeft: seam.left, seamRight: seam.right,
                               seamBottom: seam.bottom)
        }
        return out
    }

    /// Sidorna för "stasha andra" på skärmen `z`, räknat från de som redan ligger där.
    private func othersSides(_ frames: [Rect], on z: Zones) -> [Side] {
        sidesForOthers(frames, zones: z, left: model.side(.left, on: z.screenID).count,
                       right: model.side(.right, on: z.screenID).count)
    }

    /// Ligger fönstrets mitt på en skärm utan tuck? Då rörs det inte. En stash hör till sin egen skärm.
    private func onDisabledScreen(_ w: AXWindow) -> Bool {
        !isStashed(w) && w.frame.flatMap(Screen.idContaining).map { zones[$0] == nil } ?? false
    }

    /// Skärmen fönstret hör till. En stash har sin egen: tuckad ligger dess mitt utanför skärmen.
    /// Annars skärmen det mest ligger på.
    private func zone(for w: AXWindow) -> Zones? {
        if let r = ids[w].flatMap({ model.record($0) }) { return zones[r.screen] }
        guard let f = w.frame, let id = Screen.idNearest(f) else { return zones.values.first }
        return zones[id]
    }

    private func zoneAtPointer() -> Zones? {
        let (px, py) = Screen.mousePosition()
        return zones.values.first { $0.full.contains(px, py) } ?? zones.values.first
    }

    // MARK: Identitet

    private func id(for w: AXWindow) -> Int {
        if let i = ids[w] { return i }
        let i = nextID; nextID += 1
        ids[w] = i; windows[i] = w
        return i
    }

    private func readReal(_ id: Int) -> Rect? {
        guard let f = windows[id]?.frame else { return nil }
        real[id] = f
        return f
    }

    // MARK: Modell -> fönster

    private func apply(_ r: Record) {
        guard let w = windows[r.id], var target = model.target(for: r, zones: zones) else { return }
        if let t = animator.target(r.id), t.nearlyEquals(target) { return }     // redan på väg dit
        guard let cur = real[r.id] ?? readReal(r.id), !cur.nearlyEquals(target) else { return }
        if w.isFullScreen { inFullScreen.insert(r.id); return }
        var from = cur
        if abs(cur.w - target.w) > 1 || abs(cur.h - target.h) > 1 {
            // storleken sätts direkt och läses tillbaka; bara positionen animeras
            w.setSize(target.w, target.h)
            if let got = w.frame {
                from = Rect(x: cur.x, y: cur.y, w: got.w, h: got.h)
                if abs(got.w - target.w) > 1 || abs(got.h - target.h) > 1 {
                    // appen vägrade storleken: anta den verkliga och lägg om
                    model.adoptSize(id: r.id, real: got, zones: zones, remember: false, tolerance: 1)
                    model.restack(zones: zones, settings: settings)
                    restackedInApply = true
                    if let r2 = model.record(r.id), let t2 = model.target(for: r2, zones: zones) { target = t2 }
                }
            }
        }
        real[r.id] = target       // pekartest och nästa apply räknar med målet medan den rör sig
        animator.move(r.id, w, from: from, to: target) { [weak self] in _ = self?.readReal(r.id); self?.renderSpines() }
    }

    /// Bara fönster som syns får tagg: inte de i en gömd app eller på ett annat skrivbord.
    private func renderSpines() {
        let onScreen = AX.onScreenWindowIDs()
        var wids: [Int: CGWindowID] = [:]
        for r in model.records { if let wid = windows[r.id]?.windowID { wids[r.id] = wid } }
        let shown = model.records.filter { wids[$0.id].map(onScreen.contains) ?? false }
        spines.render(records: shown, model: model, badges: badges, zones: zones, settings: settings, appColors: appColors, windowIDs: wids,
                      moving: animator.moving, icon: { [windows] id in windows[id]?.app?.icon })
    }

    private var restackedInApply = false

    /// Varje record läses färskt ur modellen. Vägrade en app sin storlek lades stapeln om mitt
    /// i: då körs ett varv till, så att de redan flyttade också får sina nya platser.
    private func applyAll() {
        for _ in 0..<2 {
            restackedInApply = false
            for id in model.records.map(\.id) { if let r = model.record(id) { apply(r) } }
            if !restackedInApply { return }
        }
    }

    private func refresh() {
        // döda och minimerade fönster bort; de minimerade rörs inte, de ligger i Docken
        for r in model.records {
            let w = windows[r.id]
            if (readReal(r.id) == nil && w?.isGone != false) || w?.isMinimized == true {
                if let w, w.isMinimized {
                    // Slutar vara stash nu; får sin vanliga plats när det tas upp ur Docken.
                    minimizedHome[w] = home(r.pre, stashedOn: r.screen)
                    minimizedWatcher.watch(w)
                }
                _ = model.unstash(id: r.id, zones: zones, settings: settings)
                animator.cancel(r.id); real[r.id] = nil
            } else if zones[r.screen]?.hasGutter == false, let pre = model.unstash(id: r.id, zones: zones, settings: settings) {
                // skärmen har inga rännor längre (grannar på båda sidor): tillbaka på scenen
                animator.cancel(r.id); real[r.id] = nil
                w?.place(home(pre, stashedOn: r.screen))
            }
        }
        model.moveOffMissingSides(zones: zones)
        // Ett tilat fönster som stängts, minimerats eller gömts lämnar sin ruta åt de andra.
        for list in model.tiles.values {
            for m in list where windows[m.id].map({ $0.isGone || $0.isAuxiliary || $0.isMinimized || $0.app?.isHidden == true }) ?? true {
                model.removeTile(m.id)
            }
        }
        // Ett stängt huvudfönster släpps, liksom ett inställningsfönster som blivit huvud (före den här versionen).
        for (k, m) in model.mains where windows[m.id].map({ $0.isGone || $0.isAuxiliary }) ?? true { model.mains[k] = nil }
        // Bara stashar och huvudfönster behöver minnas; annars växer listorna så länge appen kör.
        let tileIDs = model.tiles.values.flatMap { $0.map(\.id) }
        forgetGoneAway()
        let kept = Set(model.records.map(\.id)).union(model.mains.values.map(\.id)).union(tileIDs).union(away.stageIDs)
        for (id, w) in windows where !kept.contains(id) {
            windows[id] = nil; ids[w] = nil; real[id] = nil
            filled[id] = nil; insisted[id] = nil; userShaped.remove(id); tileTargets[id] = nil
            ownSize.remove(id); resettled[id] = nil; away.forget(id)
        }
        let mainWindows = Set((model.mains.values.map(\.id) + tileIDs).compactMap { windows[$0] })
        mainWindows.forEach(mainWatcher.watch)
        mainWatcher.prune(keeping: mainWindows)
        let live = model.records.compactMap { windows[$0.id] }
        live.forEach(windowWatcher.watch)
        windowWatcher.prune(keeping: Set(live))
        model.restack(zones: zones, settings: settings)
        applyAll()
        model.restack(zones: zones, settings: settings)   // en gång till med verkliga höjder
        applyAll()
        layoutTiles()
        renderSpines()
        hairline.render(enabled ? zones : [:])
        dwell.reset()
        Persistence.save(self)
    }

    /// Ett fönster titlar byts på: taggen följer med. Notisen säger inte vilket, så alla jämförs.
    private func titlesChanged() {
        var any = false
        for r in model.records { if let t = windows[r.id]?.title, model.setTitle(id: r.id, t) { any = true } }
        if any { renderSpines() }
    }

    /// Ett fönster som minimerades som stash togs upp (eller stängdes i Docken).
    private func restoreMinimized() {
        for (w, f) in minimizedHome where w.isGone || !w.isMinimized {
            minimizedHome[w] = nil
            if !w.isGone { w.place(f) }
        }
        minimizedWatcher.prune(keeping: Set(minimizedHome.keys))
    }

    /// Att gå in i eller ur helskärm byter Space. En stash som legat i helskärm tas tillbaka till rännan.
    private func leftFullScreen() {
        guard !inFullScreen.isEmpty else { return }
        inFullScreen = []
        refresh()
    }

    /// Fönstret fyller `area`, eller centreras där om det inte kan (fast storlek). Ramen det fick.
    @discardableResult
    private func fill(_ w: AXWindow, _ area: Rect) -> Rect? {
        guard let got = w.place(area) else { return nil }
        let at = fitted(got, in: area, stage: ids[w].flatMap(tileStage))
        let end = at.nearlyEquals(got) ? got : w.place(at)
        if let id = ids[w] { filled[id] = end; userShaped.remove(id); insisted[id] = nil; ownSize.remove(id) }
        return end
    }

    /// Fönstret ligger mitt på scenen i sin egen storlek (högst scenens).
    private func centre(_ w: AXWindow, _ id: Int, on z: Zones) {
        guard let f = w.frame else { return }
        let want = Rect(x: f.x, y: f.y, w: min(f.w, z.stage.w), h: min(f.h, z.stage.h))
        let got = w.place(centred(want, on: z.stage, within: z.screen)) ?? want
        let at = centred(got, on: z.stage, within: z.screen)
        if !at.nearlyEquals(got) { w.setPosition(at.x, at.y) }
        filled[id] = w.frame ?? at
        insisted[id] = nil
        ownSize.insert(id)
    }

    /// Huvudet på sin scen, som det var: det som hade egen storlek behåller den, annars fyller det.
    private func settleMain(_ id: Int, on z: Zones) {
        guard let w = windows[id], !w.isMinimized, !w.isFullScreen else { return }
        if !settings.tiling, ownSize.contains(id) || userShaped.contains(id) { userShaped.remove(id); centre(w, id, on: z) }
        else { fill(w, stageFrame(id, on: z)) }
    }

    /// Ett huvudfönster flyttades, ändrade storlek eller stängdes. Har appen eller macOS lagt det ut
    /// över en ränna (gröna knappen, Fyll, appen växer själv) läggs det tillbaka på scenen: som
    /// fönstret i fokus täcker det annars stasharnas remsor, och macOS kan inte lyfta dem utan att
    /// ta fokus. Ändras det medan musknappen är nere gör man det själv; då får det vara tills det
    /// läggs på scenen igen. En app som genast tar tillbaka sin ram rättas inte en gång till.
    private func mainChanged(_ w: AXWindow) {
        guard enabled, let id = ids[w],
              let sid = model.tileScreen(id) ?? model.mains.first(where: { $0.value.id == id })?.key else { return }
        if w.isGone || (model.isTile(id) && w.isMinimized) { refresh(); return }
        guard let z = zones[sid], animator.target(id) == nil, let f = w.frame else { return }
        if filled[id]?.nearlyEquals(f) == true { return }
        if NSEvent.pressedMouseButtons & 1 != 0 {
            if tileResized(id, to: f, on: z) { return }
            userShaped.insert(id); return
        }
        // På en annan skärm: bara strax efter att skärmarna ändrats, då macOS själv flyttar fönster.
        guard !userShaped.contains(id), Screen.idNearest(f) == sid ? spillsIntoGutter(f, stage: z.stage) : screensSettling,
              insisted[id]?.nearlyEquals(f) != true, !w.isFullScreen, !w.isMinimized else { return }
        settleMain(id, on: z)
        insisted[id] = f
    }

    // MARK: Tiling

    /// Var fönstret ska ligga på scenen: sin ruta med tiling, annars hela scenen.
    private func stageFrame(_ id: Int, on z: Zones) -> Rect {
        settings.tiling ? model.tileFrame(id, stage: z.stage, gap: settings.tileGap) ?? z.stage : z.stage
    }

    /// Scenen ett tilat fönster delar, annars nil.
    private func tileStage(_ id: Int) -> Rect? {
        guard settings.tiling, let sid = model.tileScreen(id) else { return nil }
        return zones[sid]?.stage
    }

    /// Fönstret blir huvud på `z`: med tiling delar det scenen med de andra, annars är det ensamt.
    private func setMain(_ id: Int, pre: Rect?, on z: Zones) {
        if settings.tiling { model.addTile(id, pre: pre, on: z.screenID) }
        else if model.mains[z.screenID]?.id != id { model.mains[z.screenID] = Main(id: id, pre: pre) }
    }

    /// Lägger de tilade fönstren i sina rutor. Bara de vars ruta ändrats sedan sist: ett fönster man
    /// själv flyttat får vara tills tilingen ändras. Inte ett som animeras dit, dras eller ändras
    /// i kanten just nu.
    private func layoutTiles() {
        guard settings.tiling else { return }
        let dragged = drag.flatMap { ids[$0.w] }
        for (sid, list) in model.tiles {
            guard let z = zones[sid] else { continue }
            for (m, r) in zip(list, model.tileRects(on: sid, stage: z.stage, gap: settings.tileGap))
            where m.id != dragged && m.id != resizingTile {
                guard tileTargets[m.id]?.nearlyEquals(r) != true, let w = windows[m.id], animator.target(m.id) == nil else { continue }
                fill(w, r)
                tileTargets[m.id] = r
            }
        }
    }

    /// Man drar i kanten på ett tilat fönster (storleken ändras medan knappen är nere, och trycket
    /// låg vid dess kant): delningen följer med och grannarna läggs om medan man drar. Släppet
    /// lägger fönstret exakt i sin nya ruta. True om ändringen var en sådan.
    private func tileResized(_ id: Int, to f: Rect, on z: Zones) -> Bool {
        guard settings.tiling, model.isTile(id), resizingTile == id || (resizingTile == nil && resizeCandidates.contains(id)),
              let t = tileTargets[id] ?? model.tileFrame(id, stage: z.stage, gap: settings.tileGap), abs(f.w - t.w) > 1 || abs(f.h - t.h) > 1 else { return false }
        resizingTile = id
        if model.resizeTile(id, to: f, stage: z.stage, gap: settings.tileGap) { layoutTiles() }
        return true
    }

    /// Trycket: de tilade fönster vars kant ligger nära pekaren kan vara de man börjar dra i.
    private func noteResizePress(at p: CGPoint) {
        resizingTile = nil
        resizeCandidates = []
        guard enabled, settings.tiling else { return }
        let reach = 8.0
        for (sid, list) in model.tiles {
            guard let z = zones[sid] else { continue }
            for (m, r) in zip(list, model.tileRects(on: sid, stage: z.stage, gap: settings.tileGap)) {
                let outer = Rect(x: r.x - reach, y: r.y - reach, w: r.w + 2 * reach, h: r.h + 2 * reach)
                let inner = Rect(x: r.x + reach, y: r.y + reach, w: r.w - 2 * reach, h: r.h - 2 * reach)
                if outer.contains(p.x, p.y) && !inner.contains(p.x, p.y) { resizeCandidates.insert(m.id) }
            }
        }
    }

    /// Knappen släpptes efter ett drag i en tilad kant: fönstret läggs i sin nya ruta.
    private func endTileResize() {
        resizeCandidates = []
        guard let id = resizingTile else { return }
        resizingTile = nil
        tileTargets[id] = nil; userShaped.remove(id)
        refresh()
    }

    /// Under ett drag: det tilade fönstret pekaren är över, om det dragna också är tilat och på samma skärm.
    private func tileSwapTarget(_ d: Drag, at p: CGPoint) -> Int? {
        guard settings.tiling, d.moving, d.stashID == nil, let id = ids[d.w], let sid = model.tileScreen(id),
              let z = d.zones, z.screenID == sid, let list = model.tiles[sid] else { return nil }
        let rects = model.tileRects(on: sid, stage: z.stage, gap: settings.tileGap)
        return zip(list, rects).first { $0.0.id != id && $0.1.contains(p.x, p.y) }?.0.id
    }

    /// ⌘⌥⇧H/J/K/L: fönstret i fokus byter ruta med grannen åt det hållet.
    func moveFocusedTile(_ dir: Direction) {
        guard enabled, settings.tiling, let w = AX.focusedWindow(), let id = ids[w], let sid = model.tileScreen(id),
              let z = zones[sid], let list = model.tiles[sid], let i = list.firstIndex(where: { $0.id == id }),
              let j = neighbor(of: i, in: model.tileRects(on: sid, stage: z.stage, gap: settings.tileGap), toward: dir) else { return }
        model.swapTiles(id, list[j].id)
        refresh()
        focus(w)
    }

    /// Fokus bytte fönster i en app (⌘N, ett nytt fönster): fönstret har kanske ingen ram än, så
    /// det tas in efter samma settle som en appaktivering.
    private func tileFocusedSoon() {
        tileSettle?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.tileFocused() }
        tileSettle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.focusSettle, execute: item)
    }

    /// Med tiling: ett vanligt fönster på scenen som får fokus och inte redan delar den (nytt, eller
    /// som legat löst) läggs in sist. Stashar, inställningsfönster, frågor och fönster i helskärm rörs inte.
    private func tileFocused() {
        guard enabled, settings.tiling, drag == nil, let w = AX.focusedWindow(), !isStashed(w),
              !w.isAuxiliary, !w.isDialog, !w.isFullScreen, !w.isMinimized, !onDisabledScreen(w),
              w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps),
              let f = w.frame, let z = zone(for: w), z.stage.contains(f.x + f.w / 2, f.midY) else { return }
        if let id = ids[w], model.isTile(id) {
            model.addTile(id, pre: nil, on: z.screenID)        // blir den valda; platsen är kvar
            return
        }
        let id = id(for: w)
        model.addTile(id, pre: f, on: z.screenID)
        refresh()
    }

    /// Tilingen slogs på eller av. På: huvudet och de vanliga fönstren på scenen delar den, huvudet
    /// först. Av: den valda blir ensamt huvud och fyller scenen; de andra ligger kvar där de är.
    /// Den som anropar kör `refresh`.
    private func tilingToggled() {
        if settings.tiling {
            let all = AX.allWindows()
            for z in zones.values {
                var list: [AXWindow] = model.mains[z.screenID].flatMap { windows[$0.id] }.map { [$0] } ?? []
                let loose = all.filter { w in
                    !isStashed(w) && !list.contains(w) && !w.isAuxiliary && !w.isDialog && !w.isMinimized
                        && w.app?.isHidden != true
                        && w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps)
                        && w.frame.map { z.stage.contains($0.x + $0.w / 2, $0.midY) } == true
                }.sorted { a, b in
                    let fa = a.frame!, fb = b.frame!
                    return (fa.x, fa.y) < (fb.x, fb.y)
                }
                list += loose
                let mainPre = model.mains[z.screenID]?.pre
                for (i, w) in list.enumerated() { model.addTile(id(for: w), pre: i == 0 && mainPre != nil ? mainPre : w.frame, on: z.screenID) }
                if let m = model.tiles[z.screenID]?.first { model.mains[z.screenID] = m }
            }
        } else {
            model.tiles = [:]
            tileTargets = [:]
            for (sid, m) in model.mains { if let z = zones[sid], let w = windows[m.id] { fill(w, z.stage) } }
        }
    }

    // MARK: Kommandon

    /// `pre`: ramen fönstret återställs till vid avstash (ett drag in: där det låg innan draget).
    /// `zones`: skärmen det stashas på, annars den fönstret ligger på.
    /// `apply` false: bara modellen; den som anropar kör `refresh` själv (efter en animation).
    /// `top`: drag, överkanten där den släpptes ger platsen i stapeln. Annars fönstrets egen höjd.
    func stash(_ w: AXWindow, side: Side, pre: Rect? = nil, zones dz: Zones? = nil, top: Double? = nil, apply: Bool = true) {
        guard w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps), let f = w.frame,
              let z = dz ?? zone(for: w) else { return }
        enabled = true
        let id = id(for: w)
        real[id] = f
        let known = isStashed(w)
        if known { away.stashes[id] = nil }      // man lägger den själv någon annanstans: där hör den hemma nu
        model.stash(id: id, side: side, frame: pre ?? f, app: w.appName, bundleID: w.bundleID, title: w.title,
                    centerY: known ? nil : f.midY, top: top, zones: z, settings: settings)
        guard apply else { return }
        refresh()
    }

    func stashFocused(side: Side) {
        guard let w = AX.focusedWindow() else { return }
        stash(w, side: side, apply: false)
        // Vägrades fönstret (dialog, palett, för litet) ska inte resten av appen åka iväg.
        guard let id = ids[w], model.record(id) != nil else { return }
        if settings.stashAppSiblings, let app = w.app, let z = zone(for: w) {
            for o in AX.windows(of: app) where o != w && !isStashed(o) && zone(for: o)?.screenID == z.screenID {
                stash(o, side: side, apply: false)
            }
        }
        refresh()
        if let r = model.record(id) { focusStage(r.screen, top: w, ifNeeded: true) }
    }

    /// Ligger i en ränna nu. (`ids` kan också innehålla huvudfönster.)
    private func isStashed(_ w: AXWindow) -> Bool { ids[w].flatMap { model.record($0) } != nil }

    /// Där ett fönster landar när det lämnar stashen: på skärmen stashen låg på. Är den borta, på
    /// den skärm ramen ligger närmast.
    private func home(_ pre: Rect, stashedOn sid: String) -> Rect {
        let screens = Screen.all()
        let near = Screen.idNearest(pre)
        guard let on = zones[sid]?.screen ?? (screens.first { $0.id == sid } ?? screens.first { $0.id == near })?.frame else { return pre }
        return homeFrame(pre, on: on, among: screens.map(\.frame))
    }

    /// Fönstret som ligger på scenen får lämna plats åt `w`: till den sida som har minst, och det
    /// minns ramen det hade innan det blev huvud.
    private func stashStageWindow(on z: Zones, excluding w: AXWindow) {
        guard !settings.tiling else { return }     // med tiling delar de scenen i stället
        guard let old = stageWindow(on: z, excluding: w) else { return }
        let l = model.side(.left, on: z.screenID).count, r = model.side(.right, on: z.screenID).count
        let pre = ids[old].flatMap { i in model.mains[z.screenID].flatMap { $0.id == i ? $0.pre : nil } }
        stash(old, side: l <= r ? .left : .right, pre: pre, zones: z, apply: false)
    }

    /// `fill`: ett fönster som tas ut (⌘⌥Return, drag ut) fyller scenen på skärmen det hamnar på
    /// och blir huvud där, som på Windows. Utan (lägg tillbaka alla, läget av, app eller skärm
    /// avstängd): tillbaka till ramen före stash, på skärmen stashen låg på. `dropped`: ramen när
    /// det släpptes efter ett drag ut, och pekaren, som avgör skärmen precis som skuggrutan;
    /// på en skärm utan tuck stannar det där, i den storleken.
    func unstash(_ id: Int, dropped: (frame: Rect, pointer: CGPoint)? = nil, fill: Bool = false, refresh lay: Bool = true) {
        guard let w = windows[id], let r = model.record(id),
              let saved = model.unstash(id: id, zones: zones, settings: settings) else { return }
        let pre = home(saved, stashedOn: r.screen)
        var f = pre
        let at = dropped.flatMap { Screen.at($0.pointer) }
        if let d = dropped, let sc = at?.frame ?? zones[r.screen]?.screen { f = clamp(d.frame, into: sc) }
        let z = at != nil ? zones[at!.id] : zones[r.screen]
        animator.cancel(id)
        if fill, let z {
            stashStageWindow(on: z, excluding: w)
            setMain(id, pre: pre, on: z)
            self.fill(w, stageFrame(id, on: z))
        } else {
            w.place(f)
        }
        real[id] = nil
        if fill { focus(w, ordering: z.map { [$0.screenID] } ?? []) }
        if lay { refresh() }
    }

    /// Return-tangenten: stash -> avstasha, scenfönster -> blir huvud och alla andra stashas.
    func toggleFocused() {
        guard let w = AX.focusedWindow() else { return }
        if let id = ids[w], isStashed(w) { unstash(id, fill: true) } else { stashOthers(keep: w) }
    }

    /// `place` false (skakat under drag): bara de andra stashas; fönstret dras ju fortfarande.
    func stashOthers(keep: AXWindow, place: Bool = true) {
        guard keep.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps), let z = zone(for: keep) else { return }
        enabled = true
        let keepID = id(for: keep)
        var others: [(AXWindow, Rect)] = []
        for w in AX.visibleWindows() where w != keep && !isStashed(w) {
            guard w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps), let f = w.frame,
                  Screen.idContaining(f) == z.screenID else { continue }
            if f.maxX > z.stage.x && f.x < z.stage.maxX { others.append((w, f)) }
        }
        // Bara modellen per fönster; en enda refresh på slutet (annars en full omläggning per fönster).
        let go = others.sorted { ($0.1.y, $0.1.x) < ($1.1.y, $1.1.x) }
        for ((w, _), side) in zip(go, othersSides(go.map(\.1), on: z)) { stash(w, side: side, zones: z, apply: false) }
        guard place else { refresh(); return }
        // En stash som blir huvud minns ramen före stash, inte var den råkar ligga i rännan.
        var pre = keep.frame
        if let saved = model.unstash(id: keepID, zones: zones, settings: settings) {
            pre = home(saved, stashedOn: z.screenID)
            animator.cancel(keepID); real[keepID] = nil
        }
        setMain(keepID, pre: pre, on: z)
        fill(keep, stageFrame(keepID, on: z))
        refresh()
        focus(keep, ordering: [z.screenID])
    }

    /// ⌘⌥+klick. Träffar pekaren en stash byter den plats med scenfönstret och klicket äts upp.
    /// Scenfönstret är det översta vanliga fönstret vars mitt ligger på scenen och som inte är stashat.
    /// (Fokus duger inte: stashen under pekaren har fokus när man klickar på den.)
    func swapAtPointer() -> Bool {
        guard enabled, case .stash(let id) = classify() else { return false }
        return swap(id)
    }

    /// ⌘⌥J: stashen i fokus byter plats med scenfönstret, annars stashen under pekaren.
    func swapFocused() {
        guard enabled else { return }
        if let w = AX.focusedWindow(), let id = ids[w], isStashed(w) { swap(id); return }
        if case .stash(let id) = classify() { swap(id) }
    }

    /// Glöm storlekarna apparna fått i rännan; nya stashar får standardstorleken igen.
    func forgetSizes() {
        model.sizes = [:]
        Persistence.save(self)
    }

    /// Stashen `id` byter plats med scenfönstret.
    @discardableResult
    private func swap(_ id: Int, animated: Bool = true) -> Bool {
        guard let r = model.record(id), let w = windows[id], let z = zones[r.screen] else { return false }
        let tileW = stageWindow(on: z, excluding: w)
        let tile = tileW.flatMap { t in t.frame.map { (id: self.id(for: t), frame: $0, app: t.appName, bundleID: t.bundleID, title: t.title) } }
        model.swap(stash: id, tile: tile, zones: zones, settings: settings, tiling: settings.tiling)
        real[id] = nil
        if let t = tile { real[t.id] = nil; tileTargets[t.id] = nil }
        place(id, w, at: settings.tiling ? stageFrame(id, on: z) : tile?.frame ?? z.stage, animated: animated) { [weak self] in self?.refresh() }
        focus(w, ordering: [z.screenID])
        return true
    }

    /// Ett fönster tar scenen (eller scenfönstrets plats). Animerat: det får sin nya storlek
    /// direkt, förankrat i kanten som vetter mot målet så att det som syns står still, och glider
    /// sedan dit som en låda. Bara positionen animeras (storlek bild för bild hackar i tunga appar).
    /// Därefter `then`, där den gamla huvudrutan glider ut bakom den nya. Ramen läses alltid tillbaka.
    private func place(_ id: Int, _ w: AXWindow, at f: Rect, animated: Bool, then: @escaping () -> Void) {
        animator.cancel(id)
        userShaped.remove(id); insisted[id] = nil; ownSize.remove(id)
        if model.isTile(id) { tileTargets[id] = f }
        guard animated, let cur = w.frame, !cur.nearlyEquals(f) else {
            fill(w, f); then(); return
        }
        let start = drawerStart(from: cur, to: f)
        let got = w.place(start) ?? start
        let fit = fitted(got, in: f, stage: tileStage(id))
        // Från höger växer fönstret ut förbi skärmens högerkant, och där behåller en del appar sin gamla
        // bredd (från vänster växer det in över skärmen). Går storleken att ändra glider det därför till
        // målets hörn, där hela ramen ryms, och får storleken igen. Fast storlek: glid till mitten.
        let retry = w.isResizable && (f.w - got.w > 32 || f.h - got.h > 32)
        let end = retry ? Rect(x: f.x, y: f.y, w: got.w, h: got.h) : fit
        animator.move(id, w, from: got, to: end) { [weak self] in
            guard let self else { return }
            if retry { self.fill(w, f) }
            else { self.filled[id] = w.place(end.x == f.x && end.y == f.y ? f : end) }
            then()
        }
    }

    // MARK: Drag in och ut

    /// Ett tryck som kan bli ett fönsterdrag. Fönstret drar appen (eller systemet) själv; vi tittar bara,
    /// visar skuggrutan och gör jobbet när knappen släpps.
    private struct Drag {
        let w: AXWindow
        let start: CGPoint
        let frame: Rect          // fönstrets ram vid trycket
        let stashID: Int?        // satt om fönstret redan ligger i en ränna
        let screen: String?      // skärmen draget började på
        var moving = false      // pekaren har gått förbi tröskeln från titelraden: det är ett fönsterdrag
        var drop: Drop = .none
        var zones: Zones?
        /// Fönstrets överkant med pekaren i `p`. AX visar den gamla ramen tills knappen släpps.
        func top(at p: CGPoint) -> Double { frame.y + p.y - start.y }
        var swapWith: Int?       // tiling: ett tilat fönster släpps över det här, och de byter rutor
    }
    private var drag: Drag?
    private let ghost = Ghost()
    private var shake = Shake()     // pausen efter en skakning ska räcka längre än draget

    func mouseDown(at p: CGPoint) {
        drag = nil
        noteResizePress(at: p)
        press()
        // Bara titelraden kan bli ett fönsterdrag; en AX-fråga per tryck.
        guard let w = AX.titleBarWindow(at: p), w.pid != getpid(), let f = w.frame else { return }
        let sid = ids[w].flatMap { model.record($0) }?.id
        guard sid != nil || w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps)
        else { return }
        drag = Drag(w: w, start: p, frame: f, stashID: sid, screen: Screen.at(p)?.id)
        shake.begin(p.x, p.y)
    }

    func mouseDragged(to p: CGPoint) {
        guard var d = drag else { return }
        // Ett fönster från scenen som skakas: de andra stashas, som med ⌘⌥M.
        if d.stashID == nil, settings.shake, shake.feed(p.x, p.y, at: CACurrentMediaTime()) {
            stashOthers(keep: d.w, place: false)
        }
        let travel = hypot(p.x - d.start.x, p.y - d.start.y)
        if !d.moving {
            guard travel > settings.dragThreshold else { return }
            // Trycket var i titelraden, där drar macOS fönstret. Fönstrets ram duger inte som bevis:
            // AX visar den gamla ramen tills knappen släpps.
            d.moving = true
            if let id = d.stashID { animator.cancel(id) }
        }
        let z = zones.values.first { $0.full.contains(p.x, p.y) }
        d.zones = z
        d.drop = z.map { dropTarget(px: p.x, py: p.y, zones: $0, stashed: d.stashID != nil, travel: travel,
                                    minTravel: settings.dragUnstashTravel, edge: settings.dragEdge) }
            // skärm utan tuck: en stash som dras dit lämnar rännan och stannar där
            ?? (d.stashID != nil && travel >= settings.dragUnstashTravel ? .stage : .none)
        d.swapWith = d.drop == .none ? tileSwapTarget(d, at: p) : nil
        // nytt mål (eller ny skärm): glid dit; samma mål: följ pekaren direkt
        let glide = d.drop != drag?.drop || d.zones?.screenID != drag?.zones?.screenID || d.swapWith != drag?.swapWith
        drag = d
        // I rännan ändras rutan bara när pekaren byter plats i stapeln: glid dit.
        var slide = glide
        if case .side = d.drop { slide = true }
        if let g = ghostFrame(d, at: p) { ghost.show(g, glide: slide) } else { ghost.hide() }
    }

    /// Musavlyssningen stängdes av (OwlhTuck var upptagen): släppet kan ha gått förlorat.
    /// Släpp draget i stället för att hänga kvar i det.
    func cancelDrag() {
        release()
        endTileResize()
        guard let d = drag else { return }
        drag = nil
        ghost.hide()
        if d.moving, let id = d.stashID { real[id] = nil; refresh() }
    }

    func mouseUp(at p: CGPoint) {
        if !opening.isEmpty { openSoon() }      // ett fönster som drogs loss (en flik) väntade på släppet
        defer { release() }        // efter draget: en stash som just flyttats är `landing` och berörs inte
        if let t = missionControlThumb {
            missionControlThumb = nil
            pickInMissionControl(t, releasedAt: p)
        }
        endTileResize()
        guard let d = drag else { return }
        drag = nil
        ghost.hide()
        guard d.moving else { return }
        // Ändrades storleken på samma skärm var det en storleksändring, inte ett drag in eller ut. Ett
        // vanligt fönster lämnas som det är; en stash läggs tillbaka i rännan. På väg till en annan
        // skärm kan macOS krympa fönstret för att det ska få plats: det är fortfarande ett drag.
        if Screen.at(p)?.id == d.screen, let f = d.w.frame, abs(f.w - d.frame.w) > 1 || abs(f.h - d.frame.h) > 1 {
            if let id = d.stashID { real[id] = nil; refresh() }
            return
        }
        switch d.drop {
        case .side(let side):
            stash(d.w, side: side, pre: d.stashID == nil ? d.frame : nil, zones: d.zones, top: d.top(at: p))
            if let r = ids[d.w].flatMap({ model.record($0) }) { focusStage(r.screen, top: d.w, ifNeeded: true) }
        case .stage:
            if let id = d.stashID, let f = d.w.frame { unstash(id, dropped: (f, p), fill: true) }
        case .none:
            if let id = d.stashID { real[id] = nil; refresh() }      // tillbaka på sin plats
            else if settings.tiling, let id = ids[d.w], model.isTile(id) {
                // Över ett annat tilat fönster: de byter rutor. På en annan skärms scen: det läggs
                // sist i tilingen där. På en skärm utan tuck: det lämnar tilingen och stannar där.
                // Annars tillbaka i sin egen ruta.
                if let t = d.swapWith { model.swapTiles(id, t) }
                else if let z = d.zones, z.screenID != model.tileScreen(id) { model.addTile(id, pre: d.frame, on: z.screenID) }
                else if d.zones == nil, Screen.at(p) != nil { model.removeTile(id) }
                tileTargets[id] = nil
                refresh()
            }
        }
        dwell.reset()
    }

    // MARK: Tryck i en stash (spec 5.3, `held`)

    /// Knappen ner. I en stash: den hålls ute så länge knappen är nere, så att den inte fälls in
    /// när man drar en fil, ett mejl eller text ut över scenen. Någon annanstans: en utfälld
    /// ruta fälls in direkt. Med `clickHold` hålls rutan ute efter släppet också, tills man
    /// trycker någon annanstans; då blir den `peek` och pekarens läge spelas upp igen.
    private func press() {
        guard enabled, !model.records.isEmpty else { return }
        if case .stash(let i) = classify() { clickedOut = i; handle(.press, target: i) }
        // Klicket som stänger emoji-rutan stänger bara den. Ett klick i Docken gäller appen där.
        else if pendingDock == nil, panelHold.press(out: model.out?.id) { panelClosedAt = Date() }
        else { panelHold = PanelHold(); handle(.pressOut) }
        dwell.reset()
    }

    /// Knappen upp: `held` blir `peek`, och pekarens läge just nu spelas upp igen (dwell
    /// nollställs). Är pekaren ute på scenen fälls rutan in, är den kvar i rutan stannar den ute.
    /// Med `clickHold` stannar den `held` (övergångstabellen).
    private func release() {
        guard enabled, let o = model.out, o.pose == .held else { return }
        handle(.release, target: o.id)
        dwell.reset()
    }

    /// Där fönstret syns om man släpper nu. I en ränna: hela rutan som den ser ut utfälld vid kanten,
    /// så det syns tydligt var den fäster. En stash ut på scenen: scenen, som den fyller (som Windows).
    private func ghostFrame(_ d: Drag, at p: CGPoint) -> Rect? {
        guard let z = d.zones else { return nil }
        switch d.drop {
        case .none:
            if let t = d.swapWith { return model.tileFrame(t, stage: z.stage, gap: settings.tileGap) }
            // Ett tilat fönster över en annan skärms scen: rutan det får när det läggs sist där.
            guard settings.tiling, d.stashID == nil, let id = ids[d.w], let from = model.tileScreen(id),
                  from != z.screenID else { return nil }
            return model.tileRects(on: z.screenID, stage: z.stage, gap: settings.tileGap, extra: 1).last
        case .side(let side):
            var m = model
            let id = d.stashID ?? -1
            m.stash(id: id, side: side, frame: d.frame, app: d.w.appName, bundleID: nil, title: "",
                    centerY: nil, top: d.top(at: p), zones: z, settings: settings)
            guard var r = m.record(id) else { return nil }
            r.pose = .peek
            return m.target(for: r, zones: zones).map { clipVertically($0, to: z.screen) }
        case .stage:
            if settings.tiling {      // rutan den får när den läggs sist i tilingen
                return model.tileRects(on: z.screenID, stage: z.stage, gap: settings.tileGap, extra: 1).last
            }
            return z.stage  // skärm utan tuck har inga zoner: där stannar fönstret där det släpps
        }
    }

    // MARK: Dock

    private var pendingDock: String?        // bundle-id för appen som just klickades i Docken
    private var missionControlPick: Date?   // klick i Mission Control: fönstret som får fokus blir huvud
    private var missionControlThumb: (title: String, frame: Rect)?   // miniatyren trycket träffade
    private var pendingMissionControl: AXWindow?   // valt i Mission Control, blir huvud när det stängt

    /// Vanligt klick någonstans. Träffar det en app i Docken blir appens fönster huvud när appen
    /// aktiveras. Var appen redan aktiv kommer ingen aktivering, så då hanteras det direkt.
    /// I Mission Control: fönstret man väljer blir huvud, i en ny app eller i samma.
    func clicked(at p: CGPoint) {
        guard enabled else { return }
        missionControl.watch()                 // Docken kan ha startats om
        let mc = missionControl.isOpen
        missionControlPick = mc ? Date() : nil
        if !mc { pendingMissionControl = nil }
        missionControlThumb = mc ? AX.missionControlThumb(at: p.x, p.y) : nil
        if mc { return }
        guard let bundle = AX.dockApp(at: p) else { return }
        pendingDock = bundle
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle { appActivated() }
    }

    // MARK: Dubbelklick = maximera i arbetsytan

    private var maximized: [CGWindowID: (pre: Rect, got: Rect)] = [:]   // maximerat av oss: ram före, ram det fick

    /// Dubbelklick på ett fönsters titelrad. Anropas från klick-tappen innan appen får klicket:
    /// returnerar true om vi tar det. Då zoomar macOS aldrig (inget att slåss med) och fönstret
    /// läggs i arbetsytan, eller tillbaka om vi redan maximerat det. Textfält, flikar och knappar
    /// släpps igenom.
    func doubleClicked(at p: CGPoint) -> Bool {
        guard enabled, let hit = AX.titleBarWindow(at: p), let f = hit.frame, let wid = hit.windowID,
              !isStashed(hit),
              hit.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps),
              let z = zone(for: hit) else { return false }
        // Med tiling tar fönstret hela scenen och de andra stashas, som ⌘⌥M: fyllde det bara scenen
        // låg de andra kvar bakom det.
        if settings.tiling {
            DispatchQueue.main.async { [self] in stashOthers(keep: hit) }
            return true
        }
        DispatchQueue.main.async { [self] in
            // Jämför mot ramen fönstret faktiskt fick: en app som vägrar scenstorleken ska ändå kunna återställas.
            if let m = maximized.removeValue(forKey: wid), f.nearlyEquals(m.got) {
                hit.place(m.pre)
            } else if let got = fill(hit, z.stage) {
                maximized[wid] = (f, got)
            }
        }
        return true
    }

    /// Fönstret blir huvud. I rännan: byter plats med scenfönstret. Annars tar det scenen och det
    /// förra scenfönstret stashas på den sida som har minst.
    private func makeMain(_ w: AXWindow, animated: Bool = true) {
        guard w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps),
              !onDisabledScreen(w), let z = zone(for: w) ?? zoneAtPointer() else { return }
        if let id = ids[w], isStashed(w) {
            // Med tiling tas stashen ut och delar scenen; utan byter den plats med scenfönstret.
            if settings.tiling { unstash(id, fill: true) } else { swap(id, animated: animated) }
            return
        }
        let id = id(for: w)
        if settings.tiling {
            let was = model.isTile(id)
            model.addTile(id, pre: w.frame, on: z.screenID)
            if !was { place(id, w, at: stageFrame(id, on: z), animated: animated) { [weak self] in self?.refresh() } }
            focus(w)
            return
        }
        // Redan huvud och där vi lade det. Ett fönster som inte kan fylla scenen (fast storlek,
        // Terminal som rundar) har aldrig scenens ram: utan `filled` togs det om vid varje
        // Dock-klick, nästa fönster på scenen stashades och ramen före skrevs över.
        if model.mains[z.screenID]?.id == id, let f = w.frame,
           f.nearlyEquals(z.stage) || filled[id]?.nearlyEquals(f) == true { return }
        stashStageWindow(on: z, excluding: w)
        if model.mains[z.screenID]?.id != id { model.mains[z.screenID] = Main(id: id, pre: w.frame) }
        place(id, w, at: z.stage, animated: animated) { [weak self] in self?.refresh() }
        focus(w, ordering: [z.screenID])
    }

    // MARK: Nya fönster

    /// Appen startade, eller svarar först nu. Körde den inte när OwlhTuck startade är alla dess fönster nya.
    private func watchOpens(_ a: NSRunningApplication) {
        guard a.activationPolicy != .prohibited, openWatcher.watch(a.processIdentifier),
              !startedWith.contains(a.processIdentifier) else { return }
        AX.windows(of: a).forEach(opened)
    }

    /// En app öppnade ett fönster. En dialog centreras genast; ett vanligt fönster tas in efter samma
    /// settle som ett fokusbyte, när appen hunnit ge det sin ram.
    private func opened(_ w: AXWindow) {
        guard enabled, !opening.contains(w), !isStashed(w), ids[w].map(model.isMain) != true else { return }
        if centreDialog(w) { return }
        opening.append(w)
        openSoon()
    }

    private func openSoon() {
        openSettle?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.takeOpened() }
        openSettle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.focusSettle, execute: item)
    }

    /// Nya fönster tar scenen i tur och ordning, det i fokus sist. Ett som inte syns än väntar till nästa
    /// fokusbyte, och ett som dras just nu (en flik som rivits loss) tills knappen släpps.
    private func takeOpened() {
        guard enabled else { opening = []; return }
        if NSEvent.pressedMouseButtons & 1 != 0 { return }
        if !pending.isEmpty { pendingWindowAppeared() }       // en sparad stash går till sin plats, inte till scenen
        let shown = AX.onScreenWindowIDs()
        let focused = AX.focusedWindow()
        var wait: [AXWindow] = []
        let now = opening.filter { $0 != focused } + opening.filter { $0 == focused }
        opening = []
        for w in now where !w.isGone && !isStashed(w) && ids[w].map(model.isMain) != true {
            if centreDialog(w) { continue }
            guard let wid = w.windowID, shown.contains(wid) else {
                if !w.isMinimized, w.app?.isHidden != true { wait.append(w) }
                continue
            }
            open(w, shown: shown)
        }
        opening = wait
    }

    /// Ett nytt vanligt fönster blir huvud på sin skärm, och det förra stashas på sidan med minst (med
    /// tiling delar de scenen). `fillNewWindows` av: det behåller sin storlek, mitt på scenen.
    private func open(_ w: AXWindow, shown: Set<CGWindowID>) {
        guard w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps),
              !w.isFixedPanel, !onDisabledScreen(w), let f = w.frame, let z = zone(for: w) else { return }
        // En ny flik är ett nytt fönster för macOS, precis där det gamla låg, och det gamla syns inte
        // längre. I en stash är det ingen som bett om scenen; på scenen tar den bara över platsen.
        func isTab(of id: Int) -> Bool {
            guard let o = windows[id], o != w, o.pid == w.pid, let oid = o.windowID, !shown.contains(oid) else { return false }
            return (o.frame ?? real[id] ?? filled[id])?.nearlyEquals(f) == true
        }
        if model.records.contains(where: { isTab(of: $0.id) }) { return }
        if !settings.tiling, let m = model.mains[z.screenID], isTab(of: m.id) {
            let id = id(for: w)
            model.mains[z.screenID] = Main(id: id, pre: m.pre)
            filled[id] = filled[m.id]
            if userShaped.contains(m.id) { userShaped.insert(id) }
            if ownSize.contains(m.id) { ownSize.insert(id) }
            refresh()
            return
        }
        guard !settings.fillNewWindows, !settings.tiling else { makeMain(w, animated: false); return }
        let id = id(for: w)
        stashStageWindow(on: z, excluding: w)
        model.mains[z.screenID] = Main(id: id, pre: f)
        centre(w, id, on: z)
        refresh()
        focus(w, ordering: [z.screenID])
    }

    /// En dialog eller ett inställningsfönster som just öppnats läggs mitt på scenen på skärmen där appens
    /// fönster är (utan ett sådant: där pekaren är). Bara platsen, och bara nu. True om fönstret är ett
    /// sådant, även när det lämnas: undantagna appar, flytande paneler, mitt i ett drag, skärm utan tuck.
    private func centreDialog(_ w: AXWindow) -> Bool {
        // Utan ram än är det inte klart: då väntar det in settle som ett vanligt fönster.
        guard w.role == kAXWindowRole, w.isDialog || w.isAuxiliary, let f = w.frame, f.w > 1, f.h > 1,
              let wid = w.windowID else { return false }
        guard !ignoredApps.contains(w.appName), NSEvent.pressedMouseButtons & 1 == 0, !w.isFullScreen, !w.isMinimized
        else { return true }
        // Vanlig nivå eller en modal dialogs; allt annat ligger alltid överst och är appens egen sak.
        if let l = AX.layer(of: wid), l != 0, l != Int(CGWindowLevelForKey(.modalPanelWindow)) { return true }
        let owner = AX.zOrder().first { $0.pid == w.pid && $0.id != wid && $0.frame.w >= settings.eligibleMinW && $0.frame.h >= settings.eligibleMinH }
        let sid: String?
        if let o = owner {
            sid = model.records.first { windows[$0.id]?.windowID == o.id }?.screen ?? Screen.idNearest(o.frame)
        } else {
            let (px, py) = Screen.mousePosition()
            sid = Screen.at(CGPoint(x: px, y: py))?.id
        }
        guard let z = sid.flatMap({ zones[$0] }) else { return true }
        let at = centred(f, on: z.stage, within: z.screen)
        if !at.nearlyEquals(f) { w.setPosition(at.x, at.y) }
        return true
    }

    private func stageWindow(on z: Zones, excluding skip: AXWindow? = nil) -> AXWindow? {
        var stashed = Set(model.records.compactMap { windows[$0.id]?.windowID })
        if let wid = skip?.windowID { stashed.insert(wid) }
        var byPid: [pid_t: [AXWindow]] = [:]
        for e in AX.zOrder() where !stashed.contains(e.id) && z.stage.contains(e.frame.x + e.frame.w / 2, e.frame.midY) {
            if byPid[e.pid] == nil { byPid[e.pid] = NSRunningApplication(processIdentifier: e.pid).map(AX.windows(of:)) ?? [] }
            if let w = byPid[e.pid]?.first(where: { $0.windowID == e.id }),
               w.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps) { return w }
        }
        return nil
    }

    func unstashAll() { model.records.map(\.id).forEach { unstash($0) } }

    func modeOff() {
        unstashAll()
        for (sid, list) in model.tiles {
            for m in list where model.mains[sid]?.id != m.id {
                guard let pre = m.pre, let w = windows[m.id] else { continue }
                w.place(home(pre, stashedOn: sid))
            }
        }
        model.tiles = [:]
        for (sid, m) in model.mains {
            guard let pre = m.pre, let w = windows[m.id] else { continue }
            w.place(home(pre, stashedOn: sid))
        }
        model.mains = [:]; enabled = false
        pending = []; watchPending()
        away = Away(); opening = []
        hairline.render([:])
        spines.clear()
        Persistence.clear()
    }

    // MARK: Poser

    private func mainWindow(on screen: String) -> AXWindow? {
        if let m = model.mains[screen], let w = windows[m.id] { return w }
        return zones[screen].flatMap { stageWindow(on: $0) }
    }

    /// Rutorna som måste lyftas för att staplarna ska ligga rätt, nerifrån och upp. `top`: fönstret som
    /// just hade fokus och alltså ligger överst, vad fönsterlistan än hunnit visa.
    private func raises(on screens: Set<String>?, top: AXWindow? = nil) -> [AXWindow] {
        model.restack(zones: zones, settings: settings)
        var byWindow: [CGWindowID: Int] = [:]
        for r in model.records { if let wid = windows[r.id]?.windowID { byWindow[wid] = r.id } }
        var z = AX.zOrder().compactMap { byWindow[$0.id] }
        if let t = top.flatMap({ ids[$0] }), let i = z.firstIndex(of: t) { z.remove(at: i); z.insert(t, at: 0) }
        return model.toRaise(z: z, on: screens, zones: zones).compactMap { windows[$0] }
    }

    /// `w` får fokus, och först läggs staplarna på skärmarna (nil: alla) i sin ordning: längst ner främst.
    private func focus(_ w: AXWindow?, ordering screens: Set<String>?) {
        let up = raises(on: screens)
        if up.isEmpty { focus(w) } else { focusInOrder(up + [w].compactMap { $0 }) }
    }

    /// Staplarna i sin ordning, med fokus kvar där det är.
    private func orderPiles() {
        let up = raises(on: nil)
        if !up.isEmpty { focusInOrder(up + [AX.focusedWindow()].compactMap { $0 } + transientWindows()) }
    }

    /// En ruta gick in i rännan (`top`) och ligger överst: de under den i stapeln lyfts över den, sedan
    /// scenen, sist inställningsfönster och frågor. macOS har inget z-API utan fokus, så det är en
    /// fokusburst. `ifNeeded`: ligger stapeln redan rätt får fokus vara.
    private func focusStage(_ screen: String, top: AXWindow?, ifNeeded: Bool = false) {
        let up = raises(on: [screen], top: top)
        if ifNeeded && up.isEmpty { return }
        focusInOrder(up + [mainWindow(on: screen)].compactMap { $0 } + transientWindows())
    }

    /// Synliga inställningsfönster och frågor (dialoger, modala fönster), frågorna sist så att de
    /// får fokus. Fokusbursten lägger annars huvudrutan över dem, och en fråga från en stash som
    /// just fällts in (Finders "Ersätt?" efter ett drag) hamnar bakom allt.
    /// Bara appar med ett synligt fönster vi inte redan håller reda på frågas: en app vars enda
    /// fönster är stashar och huvud har ingen fråga uppe.
    private func transientWindows() -> [AXWindow] {
        let onScreen = AX.zOrder()
        let shown = Set(onScreen.map(\.id))
        let known = Set(windows.values.compactMap(\.windowID))
        var found: [AXWindow] = []
        for pid in Set(onScreen.filter({ !known.contains($0.id) }).map(\.pid)) where pid != getpid() {
            guard let app = NSRunningApplication(processIdentifier: pid) else { continue }
            found += AX.windows(of: app).filter { ($0.isAuxiliary || $0.isDialog) && $0.windowID.map(shown.contains) == true }
        }
        return found.filter { !$0.isDialog } + found.filter(\.isDialog)
    }

    // MARK: Fokus i tur och ordning

    /// Fönster som väntar på att lyftas, och appen vars aktivering nästa steg väntar på.
    private var focusQueue: [AXWindow] = []
    private var awaited: (pid: pid_t, since: Date)?
    private var replaced: (pid: pid_t, since: Date)?     // väntad i en kedja som en ny tog över från

    /// Ett eget fokus utanför kedjan: det som står kvar i en pågående kedja gäller inte längre.
    private func focus(_ w: AXWindow?) {
        focusQueue = []; awaited = nil; replaced = nil
        w?.focus()
    }

    /// Lyfter fönstren i ordning, det sista får fokus. Aktivering är asynkron och macOS lovar ingen
    /// ordning mellan flera i rad: skickades alla på en gång kunde fokus hamna på en stash och
    /// stapeln ligga fel. Därför väntar varje byte av app på att aktiveringen kommit fram.
    private func focusInOrder(_ ws: [AXWindow]) {
        replaced = awaited
        focusQueue = ws
        advanceFocus()
    }

    private func advanceFocus() {
        awaited = nil
        while !focusQueue.isEmpty {
            let w = focusQueue.removeFirst()
            w.raise()
            // Appen är redan framme: lyftet räcker och ingen aktivering kommer att vänta på.
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == w.pid { continue }
            if w.app?.activate() == true { awaited = (w.pid, Date()); return }
        }
    }

    /// En aktivering kom. Sant om den var ett steg mitt i kedjan, som ingen annan ska agera på.
    /// En annan app än den väntade betyder att någon annan (du, Docken) tog fokus: då släpps
    /// resten, kedjan ska inte ta tillbaka det. Likaså en väntad som kommer långt efteråt: det
    /// är inte vårt anrop som svarar, utan ett senare byte till samma app.
    private func focusStep(_ pid: pid_t?) -> Bool {
        guard let a = awaited else { return false }
        // Svaret på den förra kedjans sista steg, inte någon annan som tog fokus: vänta vidare.
        if let r = replaced, pid == r.pid, pid != a.pid, Date().timeIntervalSince(r.since) < 1 { replaced = nil; return true }
        guard pid == a.pid, Date().timeIntervalSince(a.since) < 1 else {
            focusQueue = []; awaited = nil
            return false
        }
        advanceFocus()
        return awaited != nil
    }

    private func handle(_ ev: Event, target: Int? = nil) {
        let wasOut = model.out
        // Helskärm är ingen storlek i rännan. Storleken minns bara om man tryckt i rutan: en app som
        // ändrar storlek själv ska inte skriva över den du gett, som på Windows.
        if let o = wasOut, windows[o.id]?.isFullScreen != true, let f = readReal(o.id) {
            model.adoptSize(id: o.id, real: f, zones: zones, remember: clickedOut == o.id)
        }
        guard model.handle(ev, target: target, clickHold: settings.clickHold) else { return }
        model.restack(zones: zones, settings: settings)
        applyAll()
        let nowOut = model.out
        if nowOut?.id != clickedOut { clickedOut = nil }
        if let n = nowOut, n.id != wasOut?.id {
            // Från en ruta till nästa: den förra hamnar bakom dem under sig genast, annars täcker den
            // just de remsor man siktar på härnäst.
            let up = wasOut.map { raises(on: [$0.screen], top: windows[$0.id]) } ?? []
            if up.isEmpty { focus(windows[n.id]) } else { focusInOrder(up + [windows[n.id]].compactMap { $0 }) }
        } else if let p = wasOut, nowOut == nil { focusStage(p.screen, top: windows[p.id]) }
        renderSpines()
    }

    private enum Hit: Equatable { case stash(Int), stage, edge }

    /// En ögonblicksbild av fönsterlistan för ett helt prov, hämtad först när den behövs.
    private final class WindowSnapshot { lazy var list = AX.windowList() }

    private var panelHold = PanelHold()
    private var panelClosedAt: Date?        // klicket som stängde en inmatningsruta

    /// Som `classify`, men en ruta man just valt en emoji till räknas som träffad fast pekaren är utanför.
    private func hover() -> Hit {
        let snap = WindowSnapshot()
        let hit = classify(snap)
        guard let o = model.out else { panelHold = PanelHold(); return hit }
        let (px, py) = Screen.mousePosition()
        let panel = AX.inputPanel(at: px, py, in: snap.list)
        var pointer = PanelHold.Pointer.outside
        if case .stash(let i) = hit { pointer = i == o.id && panel.hit ? .panel : .stash }
        return panelHold.sample(out: o.id, pointer: pointer, open: panel.open) ? .stash(o.id) : hit
    }

    private func classify(_ snap: WindowSnapshot = WindowSnapshot()) -> Hit {
        let (px, py) = Screen.mousePosition()
        func list() -> [[String: Any]] { snap.list }
        // Menyraden hör till appen i fokus, alltså den utfällda rutans: där fälls den inte in.
        if let o = model.out, Screen.inMenuBar(px, py) { return .stash(o.id) }
        if let o = model.out, let f = real[o.id], f.inset(by: settings.peekMargin).contains(px, py),
           !(f.contains(px, py) && covered(o.id, px, py, ownApp: true, in: list())) { return .stash(o.id) }
        // menyer, popovers och små fönster som den utfällda rutans app öppnat utanför rutan
        if let o = model.out, let w = windows[o.id], let wid = w.windowID,
           AX.pointerOnApp(w.pid, inFrontOf: wid, at: px, py, in: list()) { return .stash(o.id) }
        // En skärm utan tuck räknas som scen: pekaren har lämnat rännorna, och en utfälld ruta ska fällas in.
        guard let z = zones.values.first(where: { $0.full.contains(px, py) }) else { return .stage }
        // Rutorna under pekaren. Vilken som syns avgörs av den verkliga z-ordningen (fokus), inte
        // modellens: en ruta som fokuserats ligger över en mindre. Ligger ett annat fönster överst
        // (Finder, en dialog) är pekaren i det, inte i någon ruta.
        let under = model.records.sorted(by: { $0.isAbove($1) })
            .filter { !$0.pose.isOut && $0.screen == z.screenID && z.strip > 0 && real[$0.id]?.contains(px, py) == true }
        // En meny eller popover (t.ex. scenfönstrets) som ligger över stashen: pekaren är i menyn.
        if let first = under.first, !AX.popupAt(px, py, in: list()) {
            guard let top = AX.topWindow(at: px, py, in: list()) else { return .stash(first.id) }
            if let r = under.first(where: { windows[$0.id]?.windowID == top.id }) { return .stash(r.id) }
        }
        return z.stage.contains(px, py) ? .stage : .edge
    }

    /// Ligger ett annat fönster (Finder, en dialog) ovanpå stashen under pekaren? Då är pekaren i det
    /// fönstret, inte i rutan. `ownApp`: stashens egna menyer och popovers räknas som rutan.
    /// Utanför marginalen runt rutan finns inget fönster under: där räknas rutan som träffad.
    private func covered(_ id: Int, _ px: Double, _ py: Double, ownApp: Bool, in list: [[String: Any]]) -> Bool {
        guard let w = windows[id], let wid = w.windowID, let top = AX.topWindow(at: px, py, in: list) else { return false }
        return top.id != wid && !(ownApp && top.pid == w.pid)
    }

    private func sample() {
        // Knappen nere på en titelrad: inget hover. Fälls rutan ut under trycket slåss vi med macOS om fönstret.
        guard enabled, !model.records.isEmpty, drag == nil else { return }
        let hit = hover()
        let key: String
        switch hit { case .stash(let i): key = "s\(i)"; case .stage: key = "stage"; case .edge: key = "edge" }
        guard dwell.feed(key) != nil else { return }
        switch hit {
        case .stash(let i): handle(.enter, target: i)
        case .stage:        handle(.leaveStage)
        case .edge:         handle(.leaveEdge)
        }
    }

    /// Släppt på en miniatyr i Mission Control: fönstret blir huvud direkt, innan Mission Control
    /// hinner animera tillbaka det till sin gamla plats (annars åker det dit och sedan till scenen).
    /// Släpps knappen utanför miniatyren var det ett drag (till ett annat skrivbord): rör inget.
    /// Hittas inget fönster med titeln tar fokusvägen över.
    private func pickInMissionControl(_ t: (title: String, frame: Rect), releasedAt p: CGPoint) {
        guard enabled, t.frame.contains(p.x, p.y), let w = window(matching: t) else { return }
        missionControlPick = nil
        pendingMissionControl = w
    }

    /// Mission Control har stängt klart: fönstren står där de stod innan. Nu glider det valda
    /// fönstret till scenen. Görs det medan Mission Control är öppet animerar Mission Control
    /// ändå till de gamla platserna och fönstret hoppar när det stängt.
    private func missionControlClosed() {
        guard let w = pendingMissionControl else { return }
        pendingMissionControl = nil
        makeMain(w)
    }

    /// Fönstret en miniatyr visar. Titeln kan vara förkortad med "…" eller kortare än AX-titeln; flera träffar avgörs av
    /// vilket fönsters proportioner som liknar miniatyrens. Alla fönster i apparna som har ett
    /// känt fönster med titeln jämförs, så att appens andra fönster med samma titel (Heliums
    /// tilläggsruta och huvudfönster) tävlar på lika villkor. Ingen känd träff: alla fönster.
    private func window(matching t: (title: String, frame: Rect)) -> AXWindow? {
        let parts = t.title.components(separatedBy: "…")
        // Mission Control visar ibland en kortare titel än AX: Helium lägger till " – ingår i gruppen … – Helium".
        // Därför räcker det att AX-titeln börjar med miniatyrens; proportionerna avgör sedan.
        func matches(_ title: String) -> Bool {
            guard parts.count == 2 else { return title.hasPrefix(t.title) }
            return title.hasPrefix(parts[0]) && title.contains(parts[1])
        }
        let aspect = t.frame.w / max(t.frame.h, 1)
        func best(_ ws: [AXWindow]) -> AXWindow? {
            let c = ws.compactMap { w in w.frame.map { (w, $0) } }.filter { matches($0.0.title) }
            return c.min { abs($0.1.w / max($0.1.h, 1) - aspect) < abs($1.1.w / max($1.1.h, 1) - aspect) }?.0
        }
        let apps = Set(windows.values.filter { matches($0.title) }.map(\.pid))
        let pool = apps.isEmpty ? AX.allWindows()
            : apps.compactMap { NSRunningApplication(processIdentifier: $0) }.flatMap(AX.windows(of:))
        return best(pool)
    }

    /// Valet i Mission Control gäller bara fokusbytet som följer direkt på klicket. Stängdes
    /// Mission Control utan val ska ett senare ⌘-tabb inte flytta något.
    private var missionControlPicked: Bool {
        guard let t = missionControlPick else { return false }
        return Date().timeIntervalSince(t) < 1.5
    }

    /// Fokus bytte fönster inom den aktiva appen. Spelar bara roll efter ett val i Mission Control.
    /// Notisen kommer när fokus redan har bytts, så här behövs ingen settle: agera direkt,
    /// medan Mission Control fortfarande tonar ut, så att man inte ser den gamla layouten först.
    private func focusChangedInApp() {
        if !opening.isEmpty { openSoon() }
        if enabled, settings.tiling, !missionControlPicked { tileFocusedSoon() }
        guard enabled, missionControlPicked, let fw = AX.focusedWindow() else { return }
        missionControlPick = nil
        focusSettle?.cancel()
        makeMain(fw)
    }

    private func appActivated(_ pid: pid_t? = nil) {
        if let a = NSWorkspace.shared.frontmostApplication { focusWatcher.watch(a.processIdentifier); watchOpens(a) }
        if !opening.isEmpty { openSoon() }
        // Ett steg mitt i fokuskedjan: inget att agera på förrän den är klar.
        if focusStep(pid) { focusSettle?.cancel(); return }
        guard enabled else { return }
        renderSpines()        // fönsterordningen ändrades: sortera om taggarna ovanför sina fönster
        focusSettle?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.missionControlPicked {
                self.missionControlPick = nil
                if let fw = AX.focusedWindow() { self.makeMain(fw) }
                return
            }
            if let b = self.pendingDock {
                self.pendingDock = nil
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == b, let fw = AX.focusedWindow() {
                    self.makeMain(fw); return
                }
            }
            if let fw = AX.focusedWindow(), self.isStashed(fw) { return }
            if case .stash = self.classify() { return }
            // Klicket som stängde emoji-rutan gav fokus åt fönstret under: tillbaka till rutan man skriver i.
            let closed = self.panelClosedAt
            self.panelClosedAt = nil
            if let t = closed, Date().timeIntervalSince(t) < 1, self.drag == nil, let o = self.model.out, let w = self.windows[o.id] {
                self.focus(w); return
            }
            self.panelHold = PanelHold()
            self.handle(.stageFocused)
            self.tileFocused()
        }
        focusSettle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.focusSettle, execute: item)
    }

    /// macOS säger att skärmarna ändrats. Notisen kommer även när inget rört scenen (uppvakning, färgprofil).
    private func screensChanged() {
        // Inga skärmar alls (alla somnade, KVM-byte): ingenstans att lägga något. Läget ligger kvar.
        guard !Screen.all().isEmpty else { return }
        let old = zones
        zones = Self.buildZones(settings, skipping: disabledScreens)
        guard enabled else { return }
        if zones != old {
            screensChangedAt = Date()
            resettled = [:]
            relayout(from: old)
        }
        refresh()
        guard zones != old else { return }
        model.records.compactMap { windows[$0.id] }.forEach(settleWatcher.watch)
        orderPiles()
    }

    /// macOS flyttar själv fönster en stund efter att en skärm kommit eller försvunnit.
    private var screensSettling: Bool { Date().timeIntervalSince(screensChangedAt) < 3 }

    /// En stash flyttades strax efter att skärmarna ändrats. Var det inte vi läggs den tillbaka, en gång per ram.
    private func stashMoved(_ w: AXWindow) {
        guard screensSettling else { settleWatcher.prune(keeping: []); return }
        guard let id = ids[w], model.record(id) != nil, drag == nil, animator.target(id) == nil, let f = w.frame,
              real[id]?.nearlyEquals(f) != true, resettled[id]?.nearlyEquals(f) != true else { return }
        resettled[id] = f
        refresh()
    }

    /// Fönster från urkopplade skärmar som stängts hör inte hemma någonstans längre.
    private func forgetGoneAway() {
        for id in away.stageIDs.union(away.stashes.keys) where windows[id]?.isGone != false { away.forget(id) }
    }

    /// Zonerna ändrades från `old`. Varje skärm behåller sitt. En urkopplad skärms fönster kommer till en
    /// som är kvar, och går hem när den är tillbaka; en annan ny skärm tas över som vid start.
    /// Den som anropar kör `refresh`.
    private func relayout(from old: [String: Zones]) {
        let mainsBefore = model.mains
        let fresh = Set(zones.keys).subtracting(old.keys)
        forgetGoneAway()
        // De som kommer hem går först: ingen annan ska hinna ta deras scen.
        var homed = Set<String>()
        for sid in fresh {
            guard let z = zones[sid] else { continue }
            // Minimerat eller gömt: det ligger inte på någon scen, så skärmen tas över som en ny.
            for id in away.stages[sid]?.windows.map(\.id) ?? []
            where windows[id].map({ $0.isMinimized || $0.app?.isHidden == true }) ?? true { away.forget(id) }
            let back = model.plugIn(z, away: &away, tiling: settings.tiling)
            for id in back {
                animator.cancel(id); real[id] = nil; tileTargets[id] = nil
                userShaped.remove(id); ownSize.remove(id)       // hemma igen fyller det scenen
            }
            if !back.isEmpty { homed.insert(sid) }
        }
        var displaced: [(Main, Zones)] = []
        if let f = Screen.all().lazy.compactMap({ self.zones[$0.id] }).first {
            for (sid, a) in old where zones[sid] == nil && !disabledScreens.contains(sid) {
                if let m = model.unplug(a, to: f, away: &away) { displaced.append((m, f)) }
            }
        } else {
            // Ingen skärm med tuck kvar att ta stasharna till: lägg tillbaka dem.
            for r in model.records { unstash(r.id, refresh: false) }
        }
        model.zonesChanged(old: old, new: zones)
        // Bara huvud vars scen ändrades eller som bytte skärm läggs om: annars ska ett man själv format få vara.
        for (sid, m) in model.mains where !settings.tiling && (old[sid]?.stage != zones[sid]?.stage || mainsBefore[sid] != m) {
            if let z = zones[sid] { settleMain(m.id, on: z) }
        }
        for (m, z) in displaced {
            guard let w = windows[m.id], z.hasGutter, !w.isMinimized else { continue }
            let l = model.side(.left, on: z.screenID).count, r = model.side(.right, on: z.screenID).count
            stash(w, side: l <= r ? .left : .right, pre: m.pre, zones: z, apply: false)
        }
        let new = fresh.subtracting(homed)
        if !new.isEmpty { takeOver(new) }
    }

    private func pollBadges() {
        guard enabled, settings.badges, !model.records.isEmpty else { return }
        let found = AX.dockBadges()
        var next: [String: String] = [:]
        for r in model.records {
            if let b = found[r.app] { next[r.app] = b }
            else if let w = windows[r.id], let m = w.title.range(of: #"\((\d+)\)"#, options: .regularExpression) {
                next[r.app] = String(w.title[m]).trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            }
        }
        if next != badges { badges = next; renderSpines() }
    }

    // MARK: Persistens-stöd

    func snapshot() -> Persistence.Snapshot {
        Persistence.Snapshot(model: model, keys: model.records.map { r in
            let w = windows[r.id]
            return Persistence.Key(id: r.id, bundleID: r.bundleID, title: r.title, pid: w?.pid ?? 0,
                                   windowID: w?.windowID, frame: real[r.id])
        })
    }

    func adopt(_ snap: Persistence.Snapshot) {
        var m = snap.model
        m.records = []
        m.mains = [:]
        m.tiles = [:]
        model = m
        pending = snap.model.records.compactMap { r in snap.keys.first { $0.id == r.id }.map { (r, $0) } }
        let candidates = AX.allWindows()
            .filter { $0.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps) }
        if adoptPending(from: candidates) { enabled = true; refresh() }
        watchPending()
    }

    /// Sparade stashar vars fönster inte fanns: appen startar efter OwlhTuck (inloggning) eller
    /// återställer sina fönster sent. De tas in när fönstret dyker upp. Bara under den här körningen:
    /// sparades de med kunde de ligga kvar för alltid och ta ett helt nytt fönster med samma titel.
    private var pending: [(record: Record, key: Persistence.Key)] = []
    private let newWindows = NewWindowWatcher()
    private var launchObserver: NSObjectProtocol?

    /// Matcha väntande stashar mot fönster: fönster-id, annars samma pid och ram (en stash ligger
    /// kvar där vi lade den), samma ram (appen startad om och fönstret återställt där det låg),
    /// sist titel. Varje fönster tas en gång; huvudfönster och redan stashade tas inte.
    private func adoptPending(from candidates: [AXWindow]) -> Bool {
        var free = candidates.filter { w in ids[w].map { model.record($0) == nil && !model.isMain($0) } ?? true }
        var took = false
        let fallback = Screen.all().map(\.id).first { zones[$0] != nil } ?? ""
        pending = pending.filter { r, key in
            let same = free.filter { $0.bundleID == key.bundleID }
            func at(_ f: Rect) -> (AXWindow) -> Bool { { $0.frame.map { $0.nearlyEquals(f) } == true } }
            // Även fönster-id jämförs inom appen: efter en omstart av datorn kan ett annat fönster ha fått det.
            let hit = key.windowID.flatMap { wid in same.first { $0.windowID == wid } }
                ?? key.frame.flatMap { f in same.first { $0.pid == key.pid && at(f)($0) } }
                ?? key.frame.flatMap { f in same.first(where: at(f)) }
                ?? same.first { $0.pid == key.pid && $0.title == key.title }
                ?? same.first { $0.title == key.title }
            guard let w = hit, var rr = r.placed(in: zones, fallback: fallback) else { return true }
            free.removeAll { $0 == w }
            let id = id(for: w)
            rr.id = id; rr.pose = .rest
            model.records.append(rr)
            if let f = w.frame { real[id] = f }
            took = true
            return false
        }
        return took
    }

    /// Lyssna efter nya fönster i apparna som har väntande stashar, och efter att de startar.
    private func watchPending() {
        guard !pending.isEmpty else {
            newWindows.stopAll()
            if let o = launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(o); launchObserver = nil }
            return
        }
        newWindows.onChange = { [weak self] in self?.pendingWindowAppeared() }
        let bundles = Set(pending.compactMap(\.key.bundleID))
        for a in NSWorkspace.shared.runningApplications where a.bundleIdentifier.map(bundles.contains) == true {
            newWindows.watch(a.processIdentifier)
        }
        guard launchObserver == nil else { return }
        launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            self?.watchPending()
            self?.pendingWindowAppeared()
        }
    }

    private func pendingWindowAppeared() {
        guard !pending.isEmpty else { return }
        let bundles = Set(pending.compactMap(\.key.bundleID))
        let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier.map(bundles.contains) == true }
        let candidates = apps.flatMap(AX.windows(of:))
            .filter { $0.isEligible(minW: settings.eligibleMinW, minH: settings.eligibleMinH, ignoredApps: ignoredApps) }
        guard adoptPending(from: candidates) else { return }
        enabled = true
        refresh()
        watchPending()
    }
}

