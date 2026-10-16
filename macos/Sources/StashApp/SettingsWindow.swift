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
    @Published var launchAtLogin = LoginItem.enabled {
        didSet {
            guard launchAtLogin != LoginItem.enabled else { return }
            LoginItem.set(launchAtLogin)
            if launchAtLogin != LoginItem.enabled { launchAtLogin = LoginItem.enabled }
        }
    }

    init(_ c: StashController) {
        controller = c
        s = c.settings
        ignored = c.userIgnoredApps
    }

    func reload() {
        if s != controller.settings { s = controller.settings }
        if ignored != controller.userIgnoredApps { ignored = controller.userIgnoredApps }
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
                NumberRow(title: "Överlapp i stapeln", value: overlap, range: 0...200, step: 5, unit: .px)
                NumberRow(title: "Spridning i rännan", value: $store.s.recessMaxPx, range: 0...100, step: 5, unit: .px)
            } header: {
                Text("Stashar")
            } footer: {
                Text("Standardstorleken gäller appar som OwlhTuck inte redan minns en storlek för. Spridningen drar in rutorna olika mycket så att de inte står på en linje.")
            }

            Section {
                Toggle("Starta vid inloggning", isOn: $store.launchAtLogin).disabled(!LoginItem.inApp)
            } footer: {
                if !LoginItem.inApp { Text("Går bara när OwlhTuck körs som app (scripts/make-app.sh), inte från repot.") }
            }

            Section("Beteende") {
                Toggle("Håll stash ute efter klick", isOn: $store.s.clickHold)
                Toggle("⌘⌥H/L tar med appens alla fönster", isOn: $store.s.stashAppSiblings)
                Toggle("Röda brickor på taggar", isOn: $store.s.badges)
                NumberRow(title: "Fästzon vid drag", value: $store.s.dragEdge, range: 40...300, step: 10, unit: .px)
                NumberRow(title: "Animationstid", value: $store.s.animationDuration, range: 0.08...0.40, step: 0.01, unit: .ms)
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
