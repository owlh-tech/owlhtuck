import AppKit
import SwiftUI
import StashCore
import UniformTypeIdentifiers

/// SwiftUI har en egen `Settings`; det här är OwlhTucks.
typealias Prefs = StashCore.Settings

/// Inställningsfönstret: flikar i verktygsfältet, som Macens egna inställningar. Ändringar samlas i ett
/// utkast och gäller först med Använd (⌘S): annars flyttade varje steg på ett reglage alla fönster.
final class SettingsWindow {
    private var window: NSWindow?
    private let store: SettingsStore

    init(controller: StashController) {
        store = SettingsStore(controller)
        // Nytt språk: fönstret byggs om på samma plats, så att flikarna och alla texter följer med.
        // Nästa varv i run-loopen: bytet kommer från Använd, mitt i ett knapptryck i fönstret som stängs.
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.async { self?.rebuild() }
        }
    }

    private func rebuild() {
        guard let w = window else { return }
        let open = w.isVisible, top = NSPoint(x: w.frame.minX, y: w.frame.maxY)
        w.close()
        window = nil
        guard open else { return }
        show()
        window?.setFrameTopLeftPoint(top)
    }

    func show() {
        if window?.isVisible != true { store.reload() }      // redan öppet: utkastet får vara
        if window == nil {
            let tabs = NSTabViewController()
            tabs.tabStyle = .toolbar
            func add<V: View>(_ title: String, _ symbol: String, _ view: V) {
                let host = NSHostingController(rootView: view)
                host.sizingOptions = .preferredContentSize     // fönstret följer flikens höjd
                let item = NSTabViewItem(viewController: host)
                item.label = title
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                tabs.addTabViewItem(item)
            }
            add(L("General"), "gearshape", GeneralPane(store: store))
            add(L("Gutters"), "rectangle.split.3x1", GuttersPane(store: store))
            add(L("Stashes"), "rectangle.stack", StashesPane(store: store))
            add(L("Displays"), "display.2", ScreensPane(store: store))
            add(L("Apps"), "hand.raised", AppsPane(store: store))
            add(L("Keyboard"), "keyboard", KeysPane(store: store))
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            // En inspelning slutar när fönstret tappar fokus: annars vore appens kortkommandon släppta.
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak self] _ in
                self?.store.stopRecording()
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Fönstrets utkast: inställningarna, skärmarna utan tuck, språket och kortkommandona.
/// Förhandsvisningen följer utkastet, och `apply` lämnar över allt på en gång. Det som är handlingar
/// och inte inställningar händer direkt: start vid inloggning, glöm storlekar, listan över appar som
/// aldrig stashas och apparnas färger (som på Windows; de flyttar inga fönster).
final class SettingsStore: ObservableObject {
    private let controller: StashController
    @Published var s: Prefs {
        didSet { if !s.leftEnabled && !s.rightEnabled { s = oldValue } }       // sista rännan går inte att stänga av
    }
    @Published private var applied: Prefs
    @Published private var appliedScreens: Set<String>
    @Published var disabledScreens: Set<String>
    @Published var ignored: [String] { didSet { controller.userIgnoredApps = ignored } }
    @Published var appColors: [String: String] { didSet { controller.appColors = appColors } }
    /// Språket: "system" eller en kod (i18n/languages.json).
    @Published var language = I18n.shared.setting
    /// Kortkommandona: bara det som skiljer från standard, som i inställningen `hotkeys`.
    @Published var hotkeys = Hotkeys.shared.map
    /// Kortkommandon vars tangent ett annat program har, som de är registrerade nu.
    @Published private(set) var hotkeysFailed = Hotkeys.shared.failed

    /// Antal ändringar i utkastet.
    var pending: Int {
        let bools: Int = StashController.bools.values.filter { s[keyPath: $0] != applied[keyPath: $0] }.count
        let numbers: Int = StashController.numbers.values.filter { abs(s[keyPath: $0] - applied[keyPath: $0]) > 1e-9 }.count
        let keys: Int = Shortcuts.all.filter { Shortcuts.key(hotkeys, $0.id) != Shortcuts.key(Hotkeys.shared.map, $0.id) }.count
        let screens = disabledScreens == appliedScreens ? 0 : 1
        let lang = language == I18n.shared.setting ? 0 : 1
        return bools + numbers + keys + screens + lang
    }

    func apply() {
        guard pending > 0 else { return }
        stopRecording()
        controller.apply(s, disabledScreens: disabledScreens)
        if hotkeys != Hotkeys.shared.map { Hotkeys.shared.apply(hotkeys) }
        let newLanguage = language != I18n.shared.setting ? language : nil
        discard()
        if let newLanguage { I18n.shared.use(newLanguage) }     // sist: fönstret byggs om
    }

    /// Utkastet blir det som gäller nu.
    func discard() {
        stopRecording()
        applied = controller.settings; s = applied
        appliedScreens = controller.disabledScreens; disabledScreens = appliedScreens
        language = I18n.shared.setting
        hotkeys = Hotkeys.shared.map
        hotkeysFailed = Hotkeys.shared.failed
    }

    /// Inkopplade skärmar. Läses om när skärmarna ändras medan fönstret är öppet.
    @Published var screens: [Display] = Display.all()
    private var observers: [NSObjectProtocol] = []
    @Published var launchAtLogin = LoginItem.enabled {
        didSet {
            guard launchAtLogin != LoginItem.enabled else { return }
            LoginItem.set(launchAtLogin)
            if launchAtLogin != LoginItem.enabled { launchAtLogin = LoginItem.enabled }
        }
    }

    func forgetSizes() { controller.forgetSizes() }

    /// Uppdateringskollen. Lever med fönstret, så svaret står kvar tills nästa tryck.
    let updates = Updates()

    init(_ c: StashController) {
        controller = c
        s = c.settings
        applied = c.settings
        ignored = c.userIgnoredApps
        appColors = c.appColors
        disabledScreens = c.disabledScreens
        appliedScreens = c.disabledScreens
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                self?.screens = Display.all()
            },
            nc.addObserver(forName: .hotkeysChanged, object: nil, queue: .main) { [weak self] _ in
                self?.hotkeysFailed = Hotkeys.shared.failed
            }]
    }

    /// Tuck på skärmen? Den sista inkopplade skärmen med tuck går inte att stänga av (som sista rännan).
    func tuck(_ id: String) -> Binding<Bool> {
        Binding(get: { !self.disabledScreens.contains(id) }, set: { on in
            if on { self.disabledScreens.remove(id) }
            else if self.screens.contains(where: { $0.id != id && !self.disabledScreens.contains($0.id) }) {
                self.disabledScreens.insert(id)
            }
        })
    }

    func reload() {
        discard()
        if ignored != controller.userIgnoredApps { ignored = controller.userIgnoredApps }
        screens = Display.all()
        if launchAtLogin != LoginItem.enabled { launchAtLogin = LoginItem.enabled }
    }

    /// Standardvärdena, i utkastet, så att man kan titta på dem först. Språket och kortkommandona
    /// har egna återställningar.
    func reset() { s = Prefs() }

    // MARK: Kortkommandon

    /// Kortkommandot som spelas in nu, och svaret på den senaste inspelningen per kortkommando.
    @Published private(set) var recording: String?
    @Published var hotkeyNotes: [String: String] = [:]
    @Published var recordingHint: String?
    private var monitor: Any?

    func record(_ id: String) {
        if recording != nil { stopRecording() }
        hotkeyNotes[id] = nil
        recordingHint = nil
        recording = id
        Hotkeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.recording != nil else { return e }
            self.pressed(e)
            return nil
        }
    }

    func stopRecording() {
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        recordingHint = nil
        Hotkeys.shared.resume()
    }

    /// En tangent medan ett kortkommando spelas in. Esc avbryter, ⌫ ensam tar bort tangenten. En
    /// kombination som inte går nekas med anledningen, och kortkommandot behåller sin gamla.
    private func pressed(_ e: NSEvent) {
        guard let id = recording else { return }
        let mods = Combo.mods(eventFlags: Int(e.modifierFlags.intersection(.deviceIndependentFlagsMask).rawValue))
        if mods.isEmpty && e.keyCode == 0x35 { stopRecording(); return }                        // Esc
        if mods.isEmpty && e.keyCode == 0x33 { hotkeys = Shortcuts.with(hotkeys, id, ""); stopRecording(); return }  // ⌫
        guard let c = Combo(mods: mods, keyCode: Int(e.keyCode)), c.isValid else {
            recordingHint = L("Hold ⌘, ⌃ or ⌥ with a letter, a digit, an F key, an arrow, Return or Space")
            return
        }
        let name = Hotkeys.symbol(c)
        var why: String?
        if let other = Shortcuts.taken(hotkeys, by: id, c.text) {
            why = L("%1 is already used for %2").arg(name).arg(Self.doing(other))
        } else if Hotkeys.takenBySystem(c) {
            why = L("%1: %2").arg(name).arg(L("macOS uses it for a shortcut of its own"))
        } else if Hotkeys.shared.takenElsewhere(c) {
            why = L("%1 is taken by another program").arg(name)
        }
        if let why {
            let old = Shortcuts.combo(hotkeys, id)
            hotkeyNotes[id] = old.map { L("%1. It stays %2").arg(why).arg(Hotkeys.symbol($0)) } ?? L("%1. It stays without a key").arg(why)
        } else {
            hotkeys = Shortcuts.with(hotkeys, id, c.text)
        }
        stopRecording()
    }

    func resetHotkey(_ id: String) { hotkeys = Shortcuts.with(hotkeys, id, Shortcuts.defaultKey(id) ?? ""); hotkeyNotes[id] = nil }
    func resetAllHotkeys() { stopRecording(); hotkeys = [:]; hotkeyNotes = [:] }

    /// Vad ett kortkommando gör, som det står efter "används redan för".
    static func doing(_ id: String) -> String {
        switch id {
        case "left", "leftArrow": return L("stashing to the left")
        case "right", "rightArrow": return L("stashing to the right")
        case "unstash": return L("bringing the stash out")
        case "others": return L("stashing the others")
        case "swap": return L("swapping")
        case "restoreAll": return L("putting all stashes back")
        case "tileLeft": return L("moving a tile left")
        case "tileDown": return L("moving a tile down")
        case "tileUp": return L("moving a tile up")
        case "tileRight": return L("moving a tile right")
        default: return id
        }
    }

    // MARK: Förhandsvisningen

    /// Skärmarna som de är kopplade, var och en lagd ut med utkastet, och stasharna i dem som `apply`
    /// skulle lämna dem: varje stash behåller sin storlek. Utan stashar: exempelfönster på skärmen
    /// pekaren är på (eller den första med tuck).
    func preview() -> Preview {
        let zones = StashController.buildZones(s, skipping: disabledScreens)
        let names = Dictionary(Screen.displays().map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let screens = Screen.all().map { PreviewScreen(id: $0.id, name: names[$0.id] ?? "", visible: $0.frame, full: $0.full, zones: zones[$0.id]) }
        var m = Model()
        m.records = controller.model.records.filter { zones[$0.screen] != nil }.map { var r = $0; r.pose = .rest; return r }
        var example = false
        if m.records.isEmpty {
            example = true
            let at = Screen.at(NSEvent.mouseLocation.quartz)?.id
            if let z = zones[at ?? ""] ?? screens.lazy.compactMap(\.zones).first {
                for (i, a) in Self.examples.enumerated() {
                    if let sz = a.size { m.sizes[a.name] = sz }
                    m.stash(id: -(i + 1), side: a.side, frame: z.stage, app: a.name, bundleID: nil, title: "",
                            centerY: nil, zones: z, settings: s)
                }
                for i in m.records.indices { m.records[i].pose = .rest }
            }
        } else {
            m.moveOffMissingSides(zones: zones)
        }
        m.restack(zones: zones, settings: s)
        var colors: [Int: RGB] = [:]
        for r in m.records { colors[r.id] = example ? Self.examples[-r.id - 1].color : color(of: r) }
        return Preview(screens: screens, zones: zones, model: m, colors: colors, example: example)
    }

    private static var examples: [(name: String, side: Side, color: RGB, size: [Double]?)] { [
        ("Mail", .left, RGB(r: 0.16, g: 0.45, b: 0.85), nil), (L("Calendar"), .left, RGB(r: 0.80, g: 0.25, b: 0.25), [0.22, 0.30]),
        (L("Music"), .left, RGB(r: 0.85, g: 0.25, b: 0.45), nil),
        (L("Messages"), .right, RGB(r: 0.20, g: 0.62, b: 0.30), [0.24, 0.36]), (L("Notes"), .right, RGB(r: 0.78, g: 0.62, b: 0.10), nil)] }

    private var iconColors: [String: RGB?] = [:]
    /// Appens egen färg, annars ikonens, som på taggen.
    private func color(of r: Record) -> RGB {
        if let c = r.bundleID.flatMap({ appColors[$0] }).flatMap(RGB.init(hex:)) { return c }
        let key = r.bundleID ?? r.app
        if iconColors[key] == nil {
            let app = r.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
                ?? NSWorkspace.shared.runningApplications.first { $0.localizedName == r.app }
            iconColors[key] = .some(app?.icon.flatMap(SpineOverlay.iconColor))
        }
        return (iconColors[key] ?? nil) ?? RGB(r: 0.35, g: 0.37, b: 0.40)
    }

    // MARK: Appar

    /// Appar som kör och inte har en egen färg än.
    var colorCandidates: [(id: String, name: String)] {
        var seen = Set(appColors.keys)
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleIdentifier.map { (id: $0, name: a.localizedName ?? $0) } }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
    var colorRows: [(id: String, name: String)] {
        appColors.keys.map { (id: $0, name: Self.appName($0)) }
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }
    func color(_ id: String) -> Binding<Color> {
        Binding(get: {
            let c = self.appColors[id].flatMap(RGB.init(hex:)) ?? RGB(r: 0.5, g: 0.5, b: 0.5)
            return Color(.sRGB, red: c.r, green: c.g, blue: c.b)
        }, set: { v in
            // Färgväljaren kan svara efter att raden tagits bort: då ska den inte komma tillbaka.
            guard self.appColors[id] != nil, let c = NSColor(v).usingColorSpace(.sRGB) else { return }
            self.appColors[id] = RGB(r: c.redComponent, g: c.greenComponent, b: c.blueComponent).hex
        })
    }
    private static func appName(_ id: String) -> String {
        if let n = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.localizedName { return n }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Appar med fönster som går att lägga till i listan.
    var candidates: [String] {
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        return Array(Set(names).subtracting(ignored).subtracting(["OwlhTuck"])).sorted()
    }
}

extension NSPoint {
    /// Från AppKits koordinater (origo nere till vänster på huvudskärmen) till Quartz.
    var quartz: CGPoint { CGPoint(x: x, y: (NSScreen.screens.first?.frame.height ?? 0) - y) }
}

struct PreviewScreen: Identifiable {
    let id: String, name: String
    let visible: Rect, full: Rect        // utan och med menyrad och Dock, Quartz
    let zones: Zones?                    // nil: tuck är av där
}

struct Preview {
    let screens: [PreviewScreen]
    let zones: [String: Zones]
    let model: Model
    let colors: [Int: RGB]
    let example: Bool
}

// MARK: Flikar

private let paneWidth: CGFloat = 520

/// En flik: grupperat formulär i fast bredd, lika högt som innehållet. Under det kommer raden med
/// Använd och Ångra fram så länge utkastet innehåller något.
private struct Pane<Content: View>: View {
    /// Skärmens höjd minus fönstrets titelrad, flikarna och raden med Använd.
    private static var maxHeight: CGFloat { max(300, (NSScreen.main?.visibleFrame.height ?? 900) - 170) }
    @ObservedObject var store: SettingsStore
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            // Får fliken inte plats på skärmen rullar den, så att raden under alltid syns.
            ViewThatFits(in: .vertical) {
                Form { content }.formStyle(.grouped).fixedSize(horizontal: false, vertical: true)
                Form { content }.formStyle(.grouped).frame(height: Self.maxHeight)
            }
            .frame(maxHeight: Self.maxHeight)
            .fixedSize(horizontal: false, vertical: true)
            if store.pending > 0 { ApplyBar(store: store).transition(.move(edge: .bottom)) }
        }
        .frame(width: paneWidth)
    }
}

private struct ApplyBar: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Text(store.pending == 1 ? L("1 change not applied yet") : L("%1 changes not applied yet").arg(store.pending))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L("Discard")) { store.discard() }
                Button(L("Apply")) { store.apply() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
                    .help("⌘S")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(.bar)
    }
}

struct GeneralPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            AboutSection(updates: store.updates)

            Section {
                LanguageRow(store: store)
                Toggle(isOn: $store.launchAtLogin) { Row(L("Start at sign-in"), "power", .green) }
                    .disabled(!LoginItem.inApp)
            } footer: {
                if !LoginItem.inApp { Text(L("Only when OwlhTuck runs as an app (scripts/make-app.sh), not from the repository.")) }
            }

            Section(L("Pointer and drag")) {
                Toggle(isOn: $store.s.clickHold) { Row(L("Keep a stash out after a click"), "cursorarrow.click", .blue) }
                Toggle(isOn: $store.s.shake) { Row(L("Shake a window to stash the others"), "hand.wave", .orange) }
                NumberRow(title: L("Snap zone when dragging"), icon: "arrow.right.to.line", color: .indigo,
                          value: $store.s.dragEdge, range: 40...300, step: 10, unit: .px)
            }

            Section {
                Toggle(isOn: $store.s.fillNewWindows) { Row(L("New windows fill the stage"), "macwindow.badge.plus", .blue) }
                Toggle(isOn: $store.s.tiling) { Row(L("Tiling: the windows on the stage share it"), "rectangle.split.2x1", .green) }
                NumberRow(title: L("Gap between tiles"), icon: "square.split.2x1", color: .green,
                          value: $store.s.tileGap, range: 0...40, step: 1, unit: .px)
                    .disabled(!store.s.tiling)
                Shortcut(keys: Hotkeys.caps(Shortcuts.combo(store.hotkeys, "tileLeft")),
                         alt: Hotkeys.caps(Shortcuts.combo(store.hotkeys, "tileRight")),
                         text: L("Swap a tile with its neighbour"))
            } header: {
                Text(L("Stage"))
            } footer: {
                Text(L("A new window takes the stage and the one before is stashed. With filling off it keeps its size, centred on the stage. Tiling is like dwindle in Hyprland: each new window splits the last one in half instead, and nothing is stashed by itself. Drag a window onto another to trade places, or the edge between two to resize them."))
            }

            Section(L("Appearance")) {
                Toggle(isOn: $store.s.badges) { Row(L("Unread badges on spines"), "app.badge", .red) }
                Toggle(isOn: $store.s.spineColors) { Row(L("App colour on spines"), "paintpalette", .purple) }
                Toggle(isOn: $store.s.spineTitles) { Row(L("Window title on spines"), "textformat", .gray) }
                Toggle(isOn: $store.s.hairline) { Row(L("Line around the stage"), "rectangle.dashed", .gray) }
                NumberRow(title: L("Animation time"), icon: "wind", color: .teal,
                          value: $store.s.animationDuration, range: 0...0.50, step: 0.01, unit: .ms)
            }

            HStack {
                Spacer()
                Button(L("Reset to defaults")) { store.reset() }
            }
        }
    }
}

/// Språket, som på Windows: System (det språk macOS har, när tuck har det), engelska och varje
/// språk som följer med. Ett språk ingen granskat än säger det.
private struct LanguageRow: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        let i = I18n.shared
        let name = { (code: String) in i.languages.first { $0.code == code }?.name ?? code }
        let shown = store.language == "system" ? i.systemLanguage : store.language
        let unverified = i.languages.first { $0.code == shown }?.verified == false
        Picker(selection: $store.language) {
            Text(L("System (%1)").arg(name(i.systemLanguage))).tag("system")
            Divider()
            ForEach(i.languages, id: \.code) { l in
                Text(l.verified ? l.name : L("%1: %2").arg(l.name).arg(L("Needs verification"))).tag(l.code)
            }
        } label: {
            HStack(spacing: 8) {
                Icon(symbol: "globe", color: .blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("Language"))
                    Text(unverified ? L("%1: %2").arg(name(shown)).arg(L("Needs verification")) : L("Of the settings and the menu"))
                        .font(.caption).foregroundStyle(unverified ? Color.orange : Color.secondary)
                }
            }
        }
    }
}

/// Om, överst i Allmänt: versionen, uppdateringskollen, releaserna och licensen. Som Om-kortet på
/// Windows. GitHub tillfrågas bara när knappen trycks.
private struct AboutSection: View {
    @ObservedObject var updates: Updates

    var body: some View {
        Section(L("About")) {
            LabeledContent {
                HStack {
                    if case .done(.newer(let r)) = updates.state {
                        Link(L("Open release page"), destination: URL(string: r.url) ?? Updates.releasesPage).buttonStyle(.borderedProminent)
                    }
                    if case .done(.local(let r)) = updates.state {
                        Link(L("Open release page"), destination: URL(string: r.url) ?? Updates.releasesPage).buttonStyle(.bordered)
                    }
                    Button(L("Check for updates")) { updates.check() }
                        .disabled(updates.state == .checking)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("OwlhTuck " + (Updates.version ?? L("from the repository")))
                        Text(status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            LabeledContent {
                Link(L("Open releases"), destination: Updates.releasesPage).buttonStyle(.bordered)
            } label: {
                TwoLines(title: L("Releases"), detail: L("Every version, with what changed in it"), symbol: "clock.arrow.circlepath")
            }
            LabeledContent {
                Link(L("Open licence"), destination: Updates.licence).buttonStyle(.bordered)
            } label: {
                TwoLines(title: L("Licence"), detail: L("MIT. Copyright (c) 2026 Lucas Halvarsson and Oliwer Weber"), symbol: "doc.text")
            }
        }
    }

    private var status: String {
        switch updates.state {
        case .idle: return L("Checks for updates only when you ask")
        case .checking: return L("Checking for updates...")
        case .done(.current): return L("Up to date")
        case .done(.newer(let r)): return L("OwlhTuck %1 is available").arg(r.version)
        case .done(.local(let r)): return L("A local build, so nothing is compared. The newest release is %1").arg(r.version)
        case .done(.failed(let why)): return L("Could not check for updates. %1").arg(Self.reason(why))
        }
    }

    private static func reason(_ f: UpdateCheck.Failure) -> String {
        switch f {
        case .noConnection: return L("No connection to GitHub")
        case .http(let code): return L("GitHub answered %1").arg(code)
        case .unreadable: return L("GitHub's answer could not be read")
        case .noMacRelease: return L("No release with a Mac version")
        }
    }
}

struct KeysPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            Section {
                Toggle(isOn: $store.s.stashAppSiblings) {
                    Row(L("%1 takes all the app's windows").arg(Shortcuts.pair(Shortcuts.combo(store.hotkeys, "left"),
                        Shortcuts.combo(store.hotkeys, "right"), name: Hotkeys.layoutName)), "macwindow.on.rectangle", .purple)
                }
            }
            Section {
                HotkeyRow(store: store, id: "left", text: L("Stash to the left"))
                HotkeyRow(store: store, id: "leftArrow", text: L("Stash to the left"))
                HotkeyRow(store: store, id: "right", text: L("Stash to the right"))
                HotkeyRow(store: store, id: "rightArrow", text: L("Stash to the right"))
                HotkeyRow(store: store, id: "unstash", text: L("Bring the stash out, or make the window the main one"))
                HotkeyRow(store: store, id: "others", text: L("Stash all the others"))
                HotkeyRow(store: store, id: "swap", text: L("Swap a stash and the stage"),
                          detail: L("The focused stash, or the one under the pointer"))
                HotkeyRow(store: store, id: "restoreAll", text: L("Put all stashes back"))
                Shortcut(keys: ["⌘", "⌥", L("Click")], text: L("Swap the stash you click and the stage"))
            } header: {
                Text(L("Shortcuts"))
            } footer: {
                Text(store.recording != nil ? (store.recordingHint ?? L("Esc cancels, Delete removes the key"))
                                            : L("Click a key to record a new one. It applies with Apply."))
            }
            Section {
                HotkeyRow(store: store, id: "tileLeft", text: L("Move a tile left"), detail: L("While tiling is on (General)"))
                HotkeyRow(store: store, id: "tileDown", text: L("Move a tile down"), detail: L("While tiling is on (General)"))
                HotkeyRow(store: store, id: "tileUp", text: L("Move a tile up"), detail: L("While tiling is on (General)"))
                HotkeyRow(store: store, id: "tileRight", text: L("Move a tile right"), detail: L("While tiling is on (General)"))
            }
            Section {
                LabeledContent {
                    Button(L("Reset all")) { store.resetAllHotkeys() }.disabled(store.hotkeys.isEmpty)
                } label: {
                    TwoLines(title: L("Reset all shortcuts"), detail: L("Back to the keys tuck came with"), symbol: "arrow.counterclockwise")
                }
            }
        }
        .onDisappear { store.stopRecording() }
    }
}

/// Ett kortkommando: vad det gör, och tangenterna som en knapp. Klick spelar in nya; en egen tangent
/// kan återställas. Under raden står varför en tangent nekades, eller att ett annat program har den.
private struct HotkeyRow: View {
    @ObservedObject var store: SettingsStore
    let id: String, text: String
    var detail: String? = nil

    var body: some View {
        let combo = Shortcuts.combo(store.hotkeys, id)
        let recording = store.recording == id
        let failed = store.hotkeysFailed.contains(id) && Shortcuts.key(store.hotkeys, id) == Shortcuts.key(Hotkeys.shared.map, id)
        let note = store.hotkeyNotes[id]
            ?? (failed ? L("Another program has %1, so it does nothing. Record another key").arg(Hotkeys.symbol(combo)) : nil)
        LabeledContent {
            HStack(spacing: 6) {
                if Shortcuts.key(store.hotkeys, id) != Shortcuts.defaultKey(id) {
                    Button { store.resetHotkey(id) } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless).help(L("Reset"))
                }
                Button { recording ? store.stopRecording() : store.record(id) } label: {
                    if recording {
                        Text(L("Press the keys")).font(.system(size: 11, weight: .medium)).frame(minHeight: 20)
                    } else if let combo {
                        Caps(keys: Hotkeys.caps(combo))
                    } else {
                        Text(L("None")).foregroundStyle(.secondary).frame(minHeight: 20)
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6).strokeBorder(recording ? Color.accentColor : Color.clear, lineWidth: 1.5))
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(text).foregroundStyle(.secondary)
                if let detail { Text(detail).font(.caption).foregroundStyle(.tertiary) }
                if let note { Text(note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

struct GuttersPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            Section {
                StashPreview(store: store)
            }
            Section {
                Toggle(isOn: $store.s.leftEnabled) { Row(L("Left gutter"), "rectangle.lefthalf.inset.filled", .blue) }
                Toggle(isOn: $store.s.rightEnabled) { Row(L("Right gutter"), "rectangle.righthalf.inset.filled", .blue) }
            }
            Section {
                NumberRow(title: L("Width"), icon: "arrow.left.and.right", color: .indigo,
                          value: $store.s.gutterFraction, range: 0.10...0.30, step: 0.01, unit: .percent)
                NumberRow(title: L("At most"), icon: "arrow.right.to.line.compact", color: .indigo,
                          value: $store.s.gutterMax, range: 160...800, step: 10, unit: .px)
            } header: {
                Text(L("Large screen"))
            }
            Section {
                NumberRow(title: L("Width"), icon: "laptopcomputer", color: .gray,
                          value: $store.s.stageMargin, range: 50...150, step: 2, unit: .px)
            } header: {
                Text(L("Small screen"))
            } footer: {
                Text(L("A small screen is up to 2560 px wide, like a laptop. On every screen a strip of the window shows, with a spine for its name."))
            }
        }
    }
}

struct StashesPane: View {
    @ObservedObject var store: SettingsStore
    @State private var forgot = false

    var body: some View {
        Pane(store: store) {
            Section {
                StashPreview(store: store)
            }
            Section {
                NumberRow(title: L("Width"), icon: "arrow.left.and.right", color: .orange,
                          value: $store.s.dockWidthFraction, range: 0.15...0.50, step: 0.01, unit: .percent)
                NumberRow(title: L("Height"), icon: "arrow.up.and.down", color: .orange,
                          value: $store.s.dockHeightFraction, range: 0.20...0.90, step: 0.01, unit: .percent)
                NumberRow(title: L("Minimum height"), icon: "arrow.down.to.line", color: .orange,
                          value: $store.s.minStashHeight, range: 80...240, step: 10, unit: .px)
            } header: {
                Text(L("Default size"))
            } footer: {
                Text(L("For apps that don't have a remembered size yet. Resize a stash and tuck remembers that size for its app."))
            }
            Section(L("In the gutter")) {
                NumberRow(title: L("Stagger"), icon: "sparkles", color: .pink,
                          value: $store.s.jitter, range: 0...1, step: 0.05, unit: .percent)
                LabeledContent {
                    Button(forgot ? L("Forgotten") : L("Forget")) { store.forgetSizes(); forgot = true }
                        .disabled(forgot)
                } label: {
                    Row(L("Remembered sizes"), "brain", .gray)
                }
            }
        }
    }
}

struct ScreensPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            Section {
                ScreenArrangement(store: store).frame(height: 150)
            } footer: {
                if store.screens.count < 2 {
                    Text(L("Connect another display to choose where tuck runs."))
                } else {
                    Text(L("Click a display to turn tuck off or on there. The choice is kept per display, also while it is unplugged. When tuck is turned off, the display's stashes are put back."))
                }
            }
            if store.screens.count > 1 {
                Section {
                    ForEach(store.screens) { d in
                        Toggle(isOn: store.tuck(d.id)) {
                            HStack(spacing: 8) {
                                Icon(symbol: d.frame.w > 2560 ? "display" : "laptopcomputer", color: .blue)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.name)
                                    Text("\(Int(d.frame.w)) × \(Int(d.frame.h))").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct AppsPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            Section {
                if store.ignored.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal").font(.title2).foregroundStyle(.green)
                        Text(L("All apps may be stashed.")).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                ForEach(store.ignored, id: \.self) { app in
                    HStack(spacing: 8) {
                        AppIcon(name: app)
                        Text(app)
                        Spacer()
                        Button { withAnimation { store.ignored.removeAll { $0 == app } } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(L("Remove"))
                    }
                }
                Menu {
                    ForEach(store.candidates, id: \.self) { app in
                        Button { withAnimation { store.ignored.append(app) } } label: {
                            Label { Text(app) } icon: { Image(nsImage: AppIcon.image(app, size: 16)) }
                        }
                    }
                } label: {
                    Label(L("Add app"), systemImage: "plus")
                }
                .fixedSize()
            } header: {
                Text(L("Never stashed"))
            } footer: {
                Text(L("Windows in these apps are left alone. If the app has stashes now, they are put back."))
            }
            Section {
                ForEach(store.colorRows, id: \.id) { app in
                    HStack(spacing: 8) {
                        AppIcon(name: app.name)
                        Text(app.name)
                        Spacer()
                        ColorPicker("", selection: store.color(app.id), supportsOpacity: false).labelsHidden()
                        Button { withAnimation { store.appColors[app.id] = nil } } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(L("Remove: the app gets its icon's colour again"))
                    }
                }
                Menu {
                    ForEach(store.colorCandidates, id: \.id) { app in
                        Button { withAnimation { store.appColors[app.id] = nextSwatch(store.appColors) } } label: {
                            Label { Text(app.name) } icon: { Image(nsImage: AppIcon.image(app.name, size: 16)) }
                        }
                    }
                } label: {
                    Label(L("Add app"), systemImage: "plus")
                }
                .fixedSize()
            } header: {
                Text(L("App colours"))
            } footer: {
                Text(L("Your own colour on the app's spines, in place of its icon's. Applies at once, and shows while App colour on spines is on."))
            }
        }
    }
}

// MARK: Rader

/// En rad med färgad ikon, som i Systeminställningar.
private struct Row: View {
    let title: String, symbol: String, color: Color
    init(_ title: String, _ symbol: String, _ color: Color) { self.title = title; self.symbol = symbol; self.color = color }
    var body: some View {
        HStack(spacing: 8) {
            Icon(symbol: symbol, color: color)
            Text(title)
        }
    }
}

/// En rad med grå ikon, rubrik och en rad till under.
private struct TwoLines: View {
    let title: String, detail: String, symbol: String
    var body: some View {
        HStack(spacing: 8) {
            Icon(symbol: symbol, color: .gray)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct Icon: View {
    let symbol: String, color: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.gradient))
    }
}

/// Appens egen ikon, om appen kör; annars en vanlig appikon.
private struct AppIcon: View {
    let name: String
    var body: some View { Image(nsImage: Self.image(name, size: 22)).resizable().frame(width: 22, height: 22) }

    static func image(_ name: String, size: CGFloat) -> NSImage {
        let ws = NSWorkspace.shared
        let installed = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                         NSHomeDirectory() + "/Applications"]
            .map { "\($0)/\(name).app" }.first { FileManager.default.fileExists(atPath: $0) }
        let img = (ws.runningApplications.first { $0.localizedName == name }?.icon
            ?? installed.map(ws.icon(forFile:))
            ?? ws.icon(for: .applicationBundle)).copy() as! NSImage
        img.size = NSSize(width: size, height: size)
        return img
    }
}

/// Ett kortkommando, med tangenterna ritade som tangenter.
private struct Shortcut: View {
    let keys: [String]
    var alt: [String]? = nil
    let text: String
    var body: some View {
        LabeledContent {
            HStack(spacing: 6) {
                Caps(keys: keys)
                if let alt, !alt.isEmpty { Text("/").foregroundStyle(.tertiary); Caps(keys: alt) }
            }
        } label: {
            Text(text).foregroundStyle(.secondary)
        }
    }
}

private struct Caps: View {
    let keys: [String]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .padding(.horizontal, key.count > 1 ? 4 : 0)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.15)))
            }
        }
    }
}

private struct NumberRow: View {
    enum Unit { case px, percent, ms }
    let title: String
    let icon: String
    let color: Color
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: Unit

    var body: some View {
        LabeledContent {
            HStack {
                // Utan `step` till reglaget: med steg ritar macOS skalstreck under. Värdet rundas här.
                Slider(value: Binding(get: { value }, set: { value = ($0 / step).rounded() * step }), in: range)
                    .frame(width: 180)
                Text(label).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
            }
        } label: {
            Row(title, icon, color)
        }
    }

    private var label: String {
        switch unit {
        case .px: return "\(Int(value.rounded())) px"
        case .percent: return "\(Int((value * 100).rounded())) %"
        case .ms: return value == 0 ? L("at once") : "\(Int((value * 1000).rounded())) ms"
        }
    }
}

// MARK: Förhandsvisning

/// Dina skärmar, som de står, ritade med samma geometri som appen och med inställningarna i
/// fönstret, använda eller inte: scenen, rännorna, linjen runt scenen, menyraden och Docken, och
/// stasharna som ligger nu (eller exempelfönster). Vila pekaren på en stash så fälls den ut; gå till
/// scenen så åker den in, som på riktigt. Samma delar och samma text som Windows förhandsvisning.
private struct StashPreview: View {
    @ObservedObject var store: SettingsStore
    @State private var peek: Int?

    private static let width: CGFloat = 480, maxHeight: CGFloat = 250

    var body: some View {
        let p = store.preview()
        let fulls = p.screens.map(\.full)
        let minX = fulls.map(\.x).min() ?? 0, minY = fulls.map(\.y).min() ?? 0
        let w = (fulls.map(\.maxX).max() ?? 1) - minX, h = (fulls.map(\.maxY).max() ?? 1) - minY
        let k = min(Self.width / w, Self.maxHeight / h)
        VStack(spacing: 8) {
            Text(L("A preview of your screens with these settings. Nothing changes until you click Apply."))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            ZStack(alignment: .topLeading) {
                ForEach(p.screens) { sc in
                    screen(sc, p, k: k)
                        .offset(x: (sc.full.x - minX) * k, y: (sc.full.y - minY) * k)
                }
            }
            .frame(width: w * k, height: h * k, alignment: .topLeading)
            .onHover { if !$0 { animate { peek = nil } } }
            .animation(.easeOut(duration: 0.2), value: store.s)
            .accessibilityLabel(L("Preview of your screens"))

            Text((p.example ? L("Nothing is stashed now, so these are example windows.") : L("These are the windows stashed now, at the sizes they have."))
                 + " " + L("Rest the pointer on a stash and it peeks out. Move to the stage and they tuck away."))
                .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    /// En skärm i sina egna koordinater (överkant vänster = 0, 0), klippt vid sina kanter så att det
    /// som hänger utanför inte syns, som på riktigt.
    private func screen(_ sc: PreviewScreen, _ p: Preview, k: Double) -> some View {
        let o = sc.full
        func local(_ r: Rect) -> Rect { Rect(x: r.x - o.x, y: r.y - o.y, w: r.w, h: r.h) }
        return ZStack(alignment: .topLeading) {
            if let z = sc.zones {
                LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.75), Color(red: 0.85, green: 0.5, blue: 0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                bars(sc, k: k)
                if let l = z.hairline {
                    let r = local(l)
                    RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.7), lineWidth: 0.5)
                        .frame(width: r.w * k, height: r.h * k).offset(x: r.x * k, y: r.y * k)
                }
                window(local(z.stage), k: k, color: nil, title: L("Your work"))
                    .onHover { if $0 { animate { peek = nil } } }
                ForEach(order(p.model, on: sc.id), id: \.id) { r in
                    if let f = frame(r, p) {
                        window(local(f), k: k, color: p.colors[r.id], title: r.app, side: r.side)
                            .onHover { if $0 { animate { peek = r.id } } }
                    }
                }
            } else {
                Color.secondary.opacity(0.15)
                bars(sc, k: k)
                Text(L("tuck is off here")).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: o.w * k, height: o.h * k)
            }
            Text(sc.name).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                .shadow(color: .black.opacity(0.4), radius: 1)
                .lineLimit(1)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .frame(width: o.w * k, height: o.h * k, alignment: .bottom)
        }
        .frame(width: o.w * k - 2, height: o.h * k - 2, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.primary.opacity(0.2)))
    }

    /// Menyraden överst och Docken där den är: det som skiljer hela skärmen från den synliga delen.
    private func bars(_ sc: PreviewScreen, k: Double) -> some View {
        let f = sc.full, v = sc.visible
        let top = v.y - f.y, bottom = f.maxY - v.maxY, left = v.x - f.x, right = f.maxX - v.maxX
        return ZStack(alignment: .topLeading) {
            if top > 0 { Color.black.opacity(0.35).frame(width: f.w * k, height: top * k) }
            if bottom > 0 { dock(w: min(f.w * 0.5, f.w) * k, h: bottom * k).offset(x: f.w * 0.25 * k, y: (f.h - bottom) * k) }
            if left > 0 { dock(w: left * k, h: v.h * 0.5 * k).offset(x: 0, y: (v.y - f.y + v.h * 0.25) * k) }
            if right > 0 { dock(w: right * k, h: v.h * 0.5 * k).offset(x: (f.w - right) * k, y: (v.y - f.y + v.h * 0.25) * k) }
        }
    }

    private func dock(w: Double, h: Double) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(0.3))
            .frame(width: max(w - 2, 1), height: max(h - 2, 1)).padding(1)
    }

    /// Där rutan ligger: utfälld om pekaren vilar på den, annars i rännan.
    private func frame(_ r: Record, _ p: Preview) -> Rect? {
        var r = r
        r.pose = r.id == peek ? .peek : .rest
        return p.model.target(for: r, zones: p.zones)
    }

    /// Nerifrån och upp, som i rännan; den utfällda överst.
    private func order(_ m: Model, on screen: String) -> [Record] {
        m.records.filter { $0.screen == screen }.sorted { a, b in
            if a.id == peek { return false }
            if b.id == peek { return true }
            return b.isAbove(a)
        }
    }

    /// Namnet står vid kanten mot scenen, den del av rutan som syns i rännan. Utan färg: scenens fönster.
    private func window(_ f: Rect, k: Double, color: RGB?, title: String, side: Side = .left) -> some View {
        let w = max(f.w * k, 1), h = max(f.h * k, 1)
        let c = color.map { Color(.sRGB, red: $0.r, green: $0.g, blue: $0.b) }
        return VStack(spacing: 0) {
            HStack(spacing: 2.5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { d in Circle().fill(d.opacity(0.9)).frame(width: 4, height: 4) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).frame(height: 9)
            .background(c.map { $0.opacity(0.95) } ?? Color.primary.opacity(0.06))
            ZStack(alignment: c == nil ? .center : (side == .left ? .topTrailing : .topLeading)) {
                c.map { $0.opacity(0.55) } ?? Color(nsColor: .windowBackgroundColor)
                Text(title).font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(c == nil ? Color.secondary : Color.white).lineLimit(1)
                    .padding(.horizontal, 4).padding(.vertical, 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .frame(width: w, height: h)
        .offset(x: f.x * k, y: f.y * k)
    }

    private func animate(_ change: () -> Void) {
        let d = store.s.animationDuration
        withAnimation(d > 0 ? .timingCurve(0.23, 1, 0.32, 1, duration: d) : nil, change)
    }
}

/// En inkopplad skärm som inställningsfönstret visar.
struct Display: Identifiable, Equatable {
    let id: String
    let name: String
    let frame: Rect      // hela skärmen, Quartz

    static func all() -> [Display] { Screen.displays().map { Display(id: $0.id, name: $0.name, frame: $0.frame) } }
}

/// Skärmarna ritade där de står, som i Systeminställningar. Klick slår av eller på tuck.
private struct ScreenArrangement: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        GeometryReader { geo in
            let ds = store.screens
            let minX = ds.map(\.frame.x).min() ?? 0, minY = ds.map(\.frame.y).min() ?? 0
            let maxX = ds.map(\.frame.maxX).max() ?? 1, maxY = ds.map(\.frame.maxY).max() ?? 1
            let scale = min(geo.size.width / (maxX - minX), geo.size.height / (maxY - minY)) * 0.9
            let ox = (geo.size.width - (maxX - minX) * scale) / 2, oy = (geo.size.height - (maxY - minY) * scale) / 2
            ForEach(ds) { d in
                let on = store.tuck(d.id)
                Button { withAnimation(.spring(duration: 0.3)) { on.wrappedValue.toggle() } } label: {
                    ScreenTile(name: d.name, on: on.wrappedValue)
                }
                .buttonStyle(.plain)
                .disabled(ds.count < 2)
                .frame(width: d.frame.w * scale - 4, height: d.frame.h * scale - 4)
                .position(x: ox + (d.frame.x - minX + d.frame.w / 2) * scale, y: oy + (d.frame.y - minY + d.frame.h / 2) * scale)
            }
        }
    }
}

/// En skärm i ordna-vyn: bakgrundsbild med rännor när tuck är på, grå när den är av.
private struct ScreenTile: View {
    let name: String, on: Bool
    var body: some View {
        ZStack {
            if on {
                LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.75), Color(red: 0.85, green: 0.5, blue: 0.55)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { g in
                    let gw = g.size.width * 0.14
                    HStack(spacing: 0) {
                        Color.white.opacity(0.25).frame(width: gw)
                        Spacer()
                        Color.white.opacity(0.25).frame(width: gw)
                    }
                }
            } else {
                Color.secondary.opacity(0.15)
            }
            VStack(spacing: 3) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 14, weight: .semibold))
                Text(name).font(.caption).lineLimit(1)
            }
            .padding(4)
            .foregroundStyle(on ? Color.white : Color.secondary)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous)
            .strokeBorder(on ? Color.white.opacity(0.6) : Color.secondary.opacity(0.4), lineWidth: 1))
        .shadow(color: .black.opacity(on ? 0.2 : 0), radius: 3, y: 1)
    }
}
