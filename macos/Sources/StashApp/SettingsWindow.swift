import AppKit
import SwiftUI
import StashCore

/// SwiftUI har en egen `Settings`; det här är OwlhTucks.
typealias Prefs = StashCore.Settings

/// Inställningsfönstret. Ändringar gäller direkt: controllern sparar dem och lägger om rännorna.
final class SettingsWindow {
    private var window: NSWindow?
    private let store: SettingsStore

    init(controller: StashController) { store = SettingsStore(controller) }

    func show() {
        store.reload()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: store)))
            w.title = "OwlhTuck"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

/// Fönstrets kopia av inställningarna. Varje ändring går till controllern, och det den
/// faktiskt tog läses tillbaka (sista rännan går inte att stänga av).
final class SettingsStore: ObservableObject {
    private let controller: StashController
    @Published var s: Prefs {
        didSet {
            controller.update(s)
            if controller.settings != s { s = controller.settings }
        }
    }
    @Published var ignored: [String] { didSet { controller.userIgnoredApps = ignored } }
    /// Inkopplade skärmar. Läses om när skärmarna ändras medan fönstret är öppet.
    @Published var screens: [Display] = Display.all()
    @Published var disabledScreens: Set<String> { didSet { controller.disabledScreens = disabledScreens } }
    private var screenObserver: NSObjectProtocol?
    @Published var launchAtLogin = LoginItem.enabled {
        didSet {
            guard launchAtLogin != LoginItem.enabled else { return }
            LoginItem.set(launchAtLogin)
            if launchAtLogin != LoginItem.enabled { launchAtLogin = LoginItem.enabled }
        }
    }

    func forgetSizes() { controller.forgetSizes() }

    init(_ c: StashController) {
        controller = c
        s = c.settings
        ignored = c.userIgnoredApps
        disabledScreens = c.disabledScreens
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
        if s != controller.settings { s = controller.settings }
        if ignored != controller.userIgnoredApps { ignored = controller.userIgnoredApps }
        if disabledScreens != controller.disabledScreens { disabledScreens = controller.disabledScreens }
        screens = Display.all()
        if launchAtLogin != LoginItem.enabled { launchAtLogin = LoginItem.enabled }
    }

    /// Appar med fönster som går att lägga till i listan.
    var candidates: [String] {
        let names = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap(\.localizedName)
        return Array(Set(names).subtracting(ignored).subtracting(["OwlhTuck"])).sorted()
    }
}

struct SettingsView: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Form {
            if store.screens.count > 1 {
                Section {
                    ScreenArrangement(store: store).frame(height: 130)
                    ForEach(store.screens) { d in
                        Toggle(isOn: store.tuck(d.id)) {
                            Text(d.name)
                            Text("\(Int(d.frame.w)) × \(Int(d.frame.h))")
                        }
                    }
                } header: {
                    Text("Skärmar")
                } footer: {
                    Text("Klicka på en skärm för att slå av eller på tuck där. Valet minns per skärm, även när den kopplas ur. Stängs tuck av läggs skärmens stashar tillbaka.")
                }
            }

            Section {
                Toggle("Vänster ränna", isOn: $store.s.leftEnabled)
                Toggle("Höger ränna", isOn: $store.s.rightEnabled)
                NumberRow(title: "Bredd, stor skärm", value: $store.s.gutterFraction, range: 0.10...0.30, step: 0.01, unit: .percent)
                NumberRow(title: "Högst, stor skärm", value: $store.s.gutterMax, range: 160...800, step: 10, unit: .px)
                NumberRow(title: "Bredd, liten skärm", value: stageMargin, range: 50...150, step: 2, unit: .px)
            } header: {
                Text("Rännor")
            } footer: {
                Text("Liten skärm är upp till 2560 px bred, till exempel laptopen. Där syns en remsa av fönstret och en tagg med namnet.")
            }

            Section {
                NumberRow(title: "Standardbredd", value: $store.s.dockWidthFraction, range: 0.15...0.50, step: 0.01, unit: .percent)
                NumberRow(title: "Standardhöjd", value: $store.s.dockHeightFraction, range: 0.20...0.90, step: 0.01, unit: .percent)
                NumberRow(title: "Minsta höjd", value: $store.s.minStashHeight, range: 80...240, step: 10, unit: .px)
                NumberRow(title: "Överlapp i stapeln", value: overlap, range: 0...200, step: 5, unit: .px)
                NumberRow(title: "Spridning i rännan", value: $store.s.recessMaxPx, range: 0...100, step: 5, unit: .px)
                LabeledContent("Sparade storlekar") {
                    Button("Glöm") { store.forgetSizes() }
                }
            } header: {
                Text("Stashar")
            } footer: {
                Text("Ändrar du storlek på en stash minns OwlhTuck den för appen. Standardstorleken gäller appar den inte minns någon storlek för. Spridningen drar in rutorna olika mycket så att de inte står på en linje.")
            }

            Section {
                Toggle("Starta vid inloggning", isOn: $store.launchAtLogin).disabled(!LoginItem.inApp)
                Toggle("Håll stash ute efter klick", isOn: $store.s.clickHold)
                Toggle("⌘⌥H/L tar med appens alla fönster", isOn: $store.s.stashAppSiblings)
                Toggle("Skaka ett fönster för att stasha de andra", isOn: $store.s.shake)
                Toggle("Röda brickor på taggar", isOn: $store.s.badges)
                NumberRow(title: "Fästzon vid drag", value: $store.s.dragEdge, range: 40...300, step: 10, unit: .px)
                NumberRow(title: "Animationstid", value: $store.s.animationDuration, range: 0...0.50, step: 0.01, unit: .ms)
            } header: {
                Text("Beteende")
            } footer: {
                if !LoginItem.inApp { Text("Starta vid inloggning går bara när OwlhTuck körs som app (scripts/make-app.sh), inte från repot.") }
                else { Text("Animationstid 0 gör att fönstren hoppar direkt.") }
            }

            Section {
                ForEach(store.ignored, id: \.self) { app in
                    HStack {
                        Text(app)
                        Spacer()
                        Button { store.ignored.removeAll { $0 == app } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Menu("Lägg till app") {
                    ForEach(store.candidates, id: \.self) { app in Button(app) { store.ignored.append(app) } }
                }
            } header: {
                Text("Stashas aldrig")
            } footer: {
                Text("Fönster i de här apparna lämnas i fred. Har appen stashar nu läggs de tillbaka.")
            }

            HStack {
                Spacer()
                Button("Återställ standard") { store.s = Prefs() }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Remsan följer marginalen så att taggen alltid får plats mellan remsan och scenen.
    private var stageMargin: Binding<Double> {
        Binding(get: { store.s.stageMargin }, set: { v in
            var n = store.s
            n.stageMargin = v
            n.stripPx = max(0, v - Prefs.tagRoom)
            store.s = n
        })
    }

    /// `stackGap` är negativt när rutorna överlappar; i fönstret visas överlappet som ett positivt tal.
    private var overlap: Binding<Double> {
        Binding(get: { -store.s.stackGap }, set: { store.s.stackGap = -$0 })
    }
}

private struct NumberRow: View {
    enum Unit { case px, percent, ms }
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: Unit

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: $value, in: range, step: step).frame(width: 180)
                Text(label).monospacedDigit().frame(width: 56, alignment: .trailing)
            }
        }
    }

    private var label: String {
        switch unit {
        case .px: return "\(Int(value.rounded())) px"
        case .percent: return "\(Int((value * 100).rounded())) %"
        case .ms: return "\(Int((value * 1000).rounded())) ms"
        }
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
            let scale = min(geo.size.width / (maxX - minX), geo.size.height / (maxY - minY)) * 0.92
            let ox = (geo.size.width - (maxX - minX) * scale) / 2, oy = (geo.size.height - (maxY - minY) * scale) / 2
            ForEach(ds) { d in
                let on = store.tuck(d.id)
                Button { on.wrappedValue.toggle() } label: {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(on.wrappedValue ? Color.accentColor.opacity(0.85) : Color.secondary.opacity(0.18))
                        .overlay(RoundedRectangle(cornerRadius: 4)
                            .strokeBorder(on.wrappedValue ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: 1))
                        .overlay(
                            VStack(spacing: 2) {
                                Text(d.name).font(.caption).lineLimit(1)
                                Text(on.wrappedValue ? "Tuck" : "Av").font(.caption2)
                            }
                            .padding(4)
                            .foregroundStyle(on.wrappedValue ? Color.white : Color.secondary))
                }
                .buttonStyle(.plain)
                .frame(width: d.frame.w * scale - 3, height: d.frame.h * scale - 3)
                .position(x: ox + (d.frame.x - minX + d.frame.w / 2) * scale, y: oy + (d.frame.y - minY + d.frame.h / 2) * scale)
            }
        }
    }
}
