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
            Text(L("Welcome to OwlhTuck")).font(.title2.bold())
            Text(L("OwlhTuck moves your windows, and that needs the Accessibility permission. Turn OwlhTuck on in the list and it starts: the window you use stays on the stage and the others are kept along the edges."))
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L("Open Accessibility…")) {
                AX.requestTrust()        // lägger appen i listan
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
            Button(L("I have turned it on")) { missing = !check() }.buttonStyle(.link)
            if missing {
                Text(L("It is not on yet. If it already is: remove OwlhTuck from the list with minus and add it again."))
                    .font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(28)
        .frame(width: 400)
    }
}
