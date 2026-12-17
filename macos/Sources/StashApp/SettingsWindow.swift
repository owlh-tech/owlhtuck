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

    init(controller: StashController) { store = SettingsStore(controller) }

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
            add("Allmänt", "gearshape", GeneralPane(store: store))
            add("Rännor", "rectangle.split.3x1", GuttersPane(store: store))
            add("Stashar", "rectangle.stack", StashesPane(store: store))
            add("Skärmar", "display.2", ScreensPane(store: store))
            add("Appar", "hand.raised", AppsPane(store: store))
            add("Tangenter", "keyboard", KeysPane(store: store))
            let w = NSWindow(contentViewController: tabs)
            w.styleMask = [.titled, .closable]
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Fönstrets utkast: inställningarna och skärmarna utan tuck. Förhandsvisningen följer utkastet, och
/// `apply` lämnar över allt på en gång. Det som är handlingar och inte inställningar händer direkt:
/// start vid inloggning, glöm storlekar, listan över appar som aldrig stashas och apparnas färger
/// (som på Windows; de flyttar inga fönster).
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

    /// Antal ändringar i utkastet.
    var pending: Int {
        StashController.bools.values.filter { s[keyPath: $0] != applied[keyPath: $0] }.count
            + StashController.numbers.values.filter { abs(s[keyPath: $0] - applied[keyPath: $0]) > 1e-9 }.count
            + (disabledScreens == appliedScreens ? 0 : 1)
    }

    func apply() {
        guard pending > 0 else { return }
        controller.apply(s, disabledScreens: disabledScreens)
        discard()
    }

    /// Utkastet blir det som gäller nu.
    func discard() {
        applied = controller.settings; s = applied
        appliedScreens = controller.disabledScreens; disabledScreens = appliedScreens
    }

    /// Inkopplade skärmar. Läses om när skärmarna ändras medan fönstret är öppet.
    @Published var screens: [Display] = Display.all()
    private var screenObserver: NSObjectProtocol?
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
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screens = Display.all()
        }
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

    /// Standardvärdena, i utkastet, så att man kan titta på dem först.
    func reset() { s = Prefs() }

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
                Text(store.pending == 1 ? "1 ändring gäller inte än" : "\(store.pending) ändringar gäller inte än")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Ångra") { store.discard() }
                Button("Använd") { store.apply() }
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
                Toggle(isOn: $store.launchAtLogin) { Row("Starta vid inloggning", "power", .green) }
                    .disabled(!LoginItem.inApp)
            } footer: {
                if !LoginItem.inApp { Text("Går bara när OwlhTuck körs som app (scripts/make-app.sh), inte från repot.") }
            }

            Section("Pekare och drag") {
                Toggle(isOn: $store.s.clickHold) { Row("Håll stash ute efter klick", "cursorarrow.click", .blue) }
                Toggle(isOn: $store.s.shake) { Row("Skaka ett fönster för att stasha de andra", "hand.wave", .orange) }
                NumberRow(title: "Fästzon vid drag", icon: "arrow.right.to.line", color: .indigo,
                          value: $store.s.dragEdge, range: 40...300, step: 10, unit: .px)
            }

            Section {
                Toggle(isOn: $store.s.fillNewWindows) { Row("Nya fönster fyller scenen", "macwindow.badge.plus", .blue) }
                Toggle(isOn: $store.s.tiling) { Row("Tiling: fönstren på scenen delar den", "rectangle.split.2x1", .green) }
                NumberRow(title: "Mellanrum", icon: "square.split.2x1", color: .green,
                          value: $store.s.tileGap, range: 0...40, step: 1, unit: .px)
                    .disabled(!store.s.tiling)
                Shortcut(keys: ["⌘", "⌥", "⇧", "H"], alt: ["⌘", "⌥", "⇧", "L"], text: "Byt ruta med grannen (J ner, K upp)")
            } header: {
                Text("Scen")
            } footer: {
                Text("Ett nytt fönster tar scenen och det förra stashas. Är fyllningen av behåller det sin storlek, mitt på scenen. Tiling är som dwindle i Hyprland: varje nytt fönster delar i stället det senaste på mitten, och inget stashas av sig självt. Dra ett fönster över ett annat så byter de plats, dra i kanten mellan två så ändras storlekarna.")
            }

            Section("Utseende") {
                Toggle(isOn: $store.s.badges) { Row("Röda brickor på taggar", "app.badge", .red) }
                Toggle(isOn: $store.s.spineColors) { Row("Appens färg på taggar", "paintpalette", .purple) }
                Toggle(isOn: $store.s.spineTitles) { Row("Fönstrets titel på taggar", "textformat", .gray) }
                Toggle(isOn: $store.s.hairline) { Row("Linje runt scenen", "rectangle.dashed", .gray) }
                NumberRow(title: "Animationstid", icon: "wind", color: .teal,
                          value: $store.s.animationDuration, range: 0...0.50, step: 0.01, unit: .ms)
            }

            HStack {
                Spacer()
                Button("Återställ standard") { store.reset() }
            }
        }
    }
}

/// Om, överst i Allmänt: versionen, uppdateringskollen, releaserna och licensen. Som Om-kortet på
/// Windows. GitHub tillfrågas bara när knappen trycks.
private struct AboutSection: View {
    @ObservedObject var updates: Updates

    var body: some View {
        Section("Om") {
            LabeledContent {
                HStack {
                    if case .done(.newer(let r)) = updates.state { Link("Öppna releasesidan", destination: URL(string: r.url) ?? Updates.releasesPage).buttonStyle(.borderedProminent) }
                    if case .done(.local(let r)) = updates.state { Link("Öppna releasesidan", destination: URL(string: r.url) ?? Updates.releasesPage).buttonStyle(.bordered) }
                    Button("Leta efter uppdateringar") { updates.check() }
                        .disabled(updates.state == .checking)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("OwlhTuck \(Updates.version ?? "från repot")")
                        Text(status).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            LabeledContent {
                Link("Öppna releaser", destination: Updates.releasesPage).buttonStyle(.bordered)
            } label: {
                Row("Alla versioner, med vad som ändrats", "clock.arrow.circlepath", .gray)
            }
            LabeledContent {
                Link("Öppna licensen", destination: Updates.licence).buttonStyle(.bordered)
            } label: {
                Row("MIT. Copyright (c) 2026 Lucas Halvarsson och Oliwer Weber", "doc.text", .gray)
            }
        }
    }

    private var status: String {
        switch updates.state {
        case .idle: return "Letar bara efter uppdateringar när du ber om det"
        case .checking: return "Letar efter uppdateringar..."
        case .done(.current): return "Senaste versionen"
        case .done(.newer(let r)): return "OwlhTuck \(r.version) finns"
        case .done(.local(let r)): return "Lokalt bygge, jämförs inte. Senaste releasen är \(r.version)"
        case .done(.failed(let why)): return "Gick inte att leta efter uppdateringar. \(why)"
        }
    }
}

struct KeysPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            Section {
                Toggle(isOn: $store.s.stashAppSiblings) { Row("⌘⌥H/L tar med appens alla fönster", "macwindow.on.rectangle", .purple) }
                Shortcut(keys: ["⌘", "⌥", "H"], alt: ["⌘", "⌥", "L"], text: "Stasha till vänster / höger")
                Shortcut(keys: ["⌘", "⌥", "↩"], text: "Ta ut stashen, eller gör fönstret till huvud")
                Shortcut(keys: ["⌘", "⌥", "M"], text: "Stasha alla andra")
                Shortcut(keys: ["⌘", "⌥", "J"], text: "Byt stash och scen")
                Shortcut(keys: ["⌘", "⌥", "U"], text: "Lägg tillbaka alla")
            } header: {
                Text("Kortkommandon")
            }
        }
    }
}

struct GuttersPane: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Pane(store: store) {
            Section {
                StashPreview(s: store.s)
            }
            Section {
                Toggle(isOn: $store.s.leftEnabled) { Row("Vänster ränna", "rectangle.lefthalf.inset.filled", .blue) }
                Toggle(isOn: $store.s.rightEnabled) { Row("Höger ränna", "rectangle.righthalf.inset.filled", .blue) }
            }
            Section {
                NumberRow(title: "Bredd", icon: "arrow.left.and.right", color: .indigo,
                          value: $store.s.gutterFraction, range: 0.10...0.30, step: 0.01, unit: .percent)
                NumberRow(title: "Högst", icon: "arrow.right.to.line.compact", color: .indigo,
                          value: $store.s.gutterMax, range: 160...800, step: 10, unit: .px)
            } header: {
                Text("Stor skärm")
            }
            Section {
                NumberRow(title: "Bredd", icon: "laptopcomputer", color: .gray,
                          value: $store.s.stageMargin, range: 50...150, step: 2, unit: .px)
            } header: {
                Text("Liten skärm")
            } footer: {
                Text("Liten skärm är upp till 2560 px bred, till exempel laptopen. På alla skärmar syns en remsa av fönstret och en tagg med namnet.")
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
                StashPreview(s: store.s)
            }
            Section {
                NumberRow(title: "Bredd", icon: "arrow.left.and.right", color: .orange,
                          value: $store.s.dockWidthFraction, range: 0.15...0.50, step: 0.01, unit: .percent)
                NumberRow(title: "Höjd", icon: "arrow.up.and.down", color: .orange,
                          value: $store.s.dockHeightFraction, range: 0.20...0.90, step: 0.01, unit: .percent)
                NumberRow(title: "Minsta höjd", icon: "arrow.down.to.line", color: .orange,
                          value: $store.s.minStashHeight, range: 80...240, step: 10, unit: .px)
            } header: {
                Text("Ny stash")
            } footer: {
                Text("Gäller appar OwlhTuck inte minns en storlek för. Ändrar du storlek på en stash minns den storleken för appen.")
            }
            Section("I rännan") {
                NumberRow(title: "Spridning", icon: "sparkles", color: .pink,
                          value: $store.s.jitter, range: 0...1, step: 0.05, unit: .percent)
                LabeledContent {
                    Button(forgot ? "Glömt" : "Glöm") { store.forgetSizes(); forgot = true }
                        .disabled(forgot)
                } label: {
                    Row("Sparade storlekar", "brain", .gray)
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
                    Text("Koppla in en skärm till så kan du välja var tuck ska vara.")
                } else {
                    Text("Klicka på en skärm för att slå av eller på tuck där. Valet minns per skärm, även när den kopplas ur. Stängs tuck av läggs skärmens stashar tillbaka.")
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
                        Text("Alla appar får stashas.").foregroundStyle(.secondary)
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
                    }
                }
                Menu {
                    ForEach(store.candidates, id: \.self) { app in
                        Button { withAnimation { store.ignored.append(app) } } label: {
                            Label { Text(app) } icon: { Image(nsImage: AppIcon.image(app, size: 16)) }
                        }
                    }
                } label: {
                    Label("Lägg till app", systemImage: "plus")
                }
                .fixedSize()
            } header: {
                Text("Stashas aldrig")
            } footer: {
                Text("Fönster i de här apparna lämnas i fred. Har appen stashar nu läggs de tillbaka.")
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
                        .help("Ta bort: appen får ikonens färg igen")
                    }
                }
                Menu {
                    ForEach(store.colorCandidates, id: \.id) { app in
                        Button { withAnimation { store.appColors[app.id] = nextSwatch(store.appColors) } } label: {
                            Label { Text(app.name) } icon: { Image(nsImage: AppIcon.image(app.name, size: 16)) }
                        }
                    }
                } label: {
                    Label("Lägg till app", systemImage: "plus")
                }
                .fixedSize()
            } header: {
                Text("Appfärger")
            } footer: {
                Text("Din egen färg på appens taggar, i stället för ikonens. Gäller direkt, och syns när Appens färg på taggar är på.")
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
                caps(keys)
                if let alt { Text("/").foregroundStyle(.tertiary); caps(alt) }
            }
        } label: {
            Text(text).foregroundStyle(.secondary)
        }
    }

    private func caps(_ k: [String]) -> some View {
        HStack(spacing: 3) {
            ForEach(k, id: \.self) { key in
                Text(key)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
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
        case .ms: return value == 0 ? "direkt" : "\(Int((value * 1000).rounded())) ms"
        }
    }
}

// MARK: Förhandsvisning

/// En liten skärm som visar rännorna med inställningarna nu, ritad med samma geometri som appen
/// använder. Vila pekaren på en ruta så fälls den ut; gå till scenen så åker den in, som på riktigt.
private struct StashPreview: View {
    let s: Prefs
    @State private var wide = true
    @State private var peek: Int?

    private static let apps: [(name: String, side: Side, color: Color, size: [Double]?)] = [
        ("Mail", .left, .blue, nil), ("Kalender", .left, .red, [0.22, 0.30]), ("Musik", .left, .pink, nil),
        ("Meddelanden", .right, .green, [0.24, 0.36]), ("Anteckningar", .right, .yellow, nil)]

    var body: some View {
        let screen = wide ? Rect(x: 0, y: 0, w: 3440, h: 1440) : Rect(x: 0, y: 0, w: 1728, h: 1080)
        let z = Zones(screenID: "p", screen: screen, settings: s)
        let m = model(z)
        VStack(spacing: 10) {
            Picker("", selection: $wide) {
                Label("Stor skärm", systemImage: "display").tag(true)
                Label("Laptop", systemImage: "laptopcomputer").tag(false)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()

            GeometryReader { geo in
                let k = geo.size.width / screen.w
                ZStack(alignment: .topLeading) {
                    LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.75), Color(red: 0.85, green: 0.5, blue: 0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let l = z.hairline {
                        RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.7), lineWidth: 0.5)
                            .frame(width: l.w * k, height: l.h * k).offset(x: l.x * k, y: l.y * k)
                    }
                    window(z.stage, k: k, color: Color(nsColor: .windowBackgroundColor), title: nil)
                        .onHover { if $0 { animate { peek = nil } } }
                    ForEach(order(m), id: \.id) { r in
                        if let f = frame(r, m, z) {
                            let app = Self.apps[r.id - 1]
                            window(f, k: k, color: app.color, title: app.name, side: r.side)
                                .onHover { if $0 { animate { peek = r.id } } }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .onHover { if !$0 { animate { peek = nil } } }
            }
            .aspectRatio(screen.w / screen.h, contentMode: .fit)
            .frame(maxWidth: wide ? .infinity : 300)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.15)))
            .animation(.easeOut(duration: 0.2), value: s)

            Text("Vila pekaren på en ruta så fälls den ut. Gå till mitten så åker den in.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    private func model(_ z: Zones) -> Model {
        var m = Model()
        for (i, a) in Self.apps.enumerated() {
            if let sz = a.size { m.sizes[a.name] = sz }
            m.stash(id: i + 1, side: a.side, frame: z.stage, app: a.name, bundleID: nil, title: "",
                    centerY: nil, zones: z, settings: s)
        }
        return m
    }

    /// Där rutan ligger: utfälld om pekaren vilar på den, annars i rännan.
    private func frame(_ r: Record, _ m: Model, _ z: Zones) -> Rect? {
        var r = r
        r.pose = r.id == peek ? .peek : .rest
        return m.target(for: r, zones: ["p": z])
    }

    /// Nerifrån och upp, som i rännan; den utfällda överst.
    private func order(_ m: Model) -> [Record] {
        m.records.sorted { a, b in
            if a.id == peek { return false }
            if b.id == peek { return true }
            return b.isAbove(a)
        }
    }

    /// Namnet står vid kanten mot scenen, den del av rutan som syns i rännan.
    private func window(_ f: Rect, k: Double, color: Color, title: String?, side: Side = .left) -> some View {
        let w = max(f.w * k, 1), h = max(f.h * k, 1)
        return VStack(spacing: 0) {
            HStack(spacing: 2.5) {
                ForEach([Color.red, .yellow, .green], id: \.self) { c in Circle().fill(c.opacity(0.9)).frame(width: 4, height: 4) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4).frame(height: 9)
            .background(title == nil ? Color.primary.opacity(0.06) : color.opacity(0.95))
            ZStack(alignment: side == .left ? .topTrailing : .topLeading) {
                (title == nil ? color : color.opacity(0.55))
                if let title {
                    Text(title).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 4).padding(.vertical, 3)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
        .frame(width: w, height: h)
        .offset(x: f.x * k, y: f.y * k)
    }

    private func animate(_ change: () -> Void) {
        let d = s.animationDuration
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
