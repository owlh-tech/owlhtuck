import AppKit
import SwiftUI

/// Första starten: säger varför Hjälpmedel behövs, öppnar rätt sida och sätter igång appen när det är
/// påslaget. Märks på systemets egen notis, när appen får fokus igen, eller på knappen.
final class WelcomeWindow {
    private var window: NSWindow?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private let onTrusted: () -> Void

    init(onTrusted: @escaping () -> Void) { self.onTrusted = onTrusted }

    func show() {
        if check() { return }
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView { [weak self] in self?.check() ?? false }))
            w.title = "OwlhTuck"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
            let changed: (Notification) -> Void = { [weak self] _ in _ = self?.check() }
            let dist = DistributedNotificationCenter.default()
            observers = [
                (dist, dist.addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil,
                                        queue: .main, using: changed)),
                (.default, NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                                  queue: .main, using: changed))]
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Är behörigheten på? Då stängs fönstret och appen sätter igång.
    private func check() -> Bool {
        guard AX.trusted else { return false }
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        window?.close()
        window = nil
        onTrusted()
        return true
    }
}

struct WelcomeView: View {
    let check: () -> Bool
    @State private var missing = false

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 72, height: 72)
            Text("Välkommen till OwlhTuck").font(.title2.bold())
            Text("OwlhTuck flyttar dina fönster, och det kräver behörigheten Hjälpmedel. Slå på OwlhTuck i listan så sätter den igång: fönstret du använder stannar på scenen och de andra läggs längs kanterna.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Öppna Hjälpmedel…") {
                AX.requestTrust()        // lägger appen i listan
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            Button("Jag har slagit på den") { missing = !check() }.buttonStyle(.link)
            if missing {
                Text("Den är inte på än. Står den redan på: ta bort OwlhTuck ur listan med minus och lägg till den igen.")
                    .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(28)
        .frame(width: 400)
    }
}
