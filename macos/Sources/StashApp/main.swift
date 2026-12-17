import AppKit
import Carbon.HIToolbox
import ServiceManagement
import StashCore

/// Meny-bar-app utan Dock-ikon. Allt arbete sker i StashController.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var status: NSStatusItem!
    private var controller: StashController?     // nil tills Hjälpmedel är påslaget
    private var mouseTap: MouseTap!

    func applicationDidFinishLaunching(_ n: Notification) {
        if LoginItem.outsideApplications { askToMove(); return }
        makeMenu()
        if AX.trusted { start() } else { welcome.show() }
    }

    func applicationWillTerminate(_ n: Notification) { EdgeTiling.release(SystemEdgeTiling.shared) }

    /// Utan Hjälpmedel går det varken att se eller flytta fönster, och musavlyssningen går inte att skapa.
    /// Därför börjar allt först när behörigheten finns.
    private func start() {
        guard controller == nil else { return }
        controller = StashController()
        mouseTap = MouseTap(onSwapClick: { [weak self] in self?.controller?.swapAtPointer() ?? false },
                            onClick: { [weak self] p in self?.controller?.clicked(at: p) },
                            onDoubleClick: { [weak self] p in self?.controller?.doubleClicked(at: p) ?? false })
        mouseTap.onDown = { [weak self] p in self?.controller?.mouseDown(at: p) }
        mouseTap.onDrag = { [weak self] p in self?.controller?.mouseDragged(to: p) }
        mouseTap.onUp = { [weak self] p in self?.controller?.mouseUp(at: p) }
        mouseTap.onCancel = { [weak self] in self?.controller?.cancelDrag() }

        // Tangenterna är inställningen `hotkeys`; id som på Windows (Shortcuts i StashCore).
        let c = { [weak self] in self?.controller }
        Hotkeys.shared.start([
            "left": { c()?.stashFocused(side: .left) }, "leftArrow": { c()?.stashFocused(side: .left) },
            "right": { c()?.stashFocused(side: .right) }, "rightArrow": { c()?.stashFocused(side: .right) },
            "unstash": { c()?.toggleFocused() },
            "others": { if let w = AX.focusedWindow() { c()?.stashOthers(keep: w) } },
            "swap": { c()?.swapFocused() },
            "restoreAll": { c()?.unstashAll() },
            // Tiling: byt ruta med grannen (vim-riktningar, som ⌘⌥H/L)
            "tileLeft": { c()?.moveFocusedTile(.left) }, "tileDown": { c()?.moveFocusedTile(.down) },
            "tileUp": { c()?.moveFocusedTile(.up) }, "tileRight": { c()?.moveFocusedTile(.right) },
        ])

        LoginItem.enableOnFirstLaunch()
    }

    private lazy var welcome = WelcomeWindow { [weak self] in self?.start() }

    /// Startad direkt ur avbilden: behörigheten och inloggningsobjektet hade pekat på en plats som försvinner.
    private func askToMove() {
        let a = NSAlert()
        a.messageText = L("Drag OwlhTuck to Applications first")
        a.informativeText = L("Then open it from there. It can't run straight from the downloaded file.")
        a.addButton(withTitle: L("Quit"))
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
        NSApp.terminate(nil)
    }

    private func makeMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Ikonen som template: macOS färgar den efter menyradens ljusa/mörka läge.
        // I OwlhTuck.app ligger ikonen i appens Resources; körd från repot i SwiftPM:s resursbundle.
        let res = LoginItem.inApp ? Bundle.main : Bundle.module
        if let icon = res.image(forResource: "MenuIcon") {
            icon.isTemplate = true
            icon.size = NSSize(width: 18, height: 18)
            status.button?.image = icon
        } else {
            status.button?.title = "⫶"
        }
        status.menu = NSMenu()
        fillMenu()
        // Språket eller tangenterna ändrades: menyn skrivs om.
        for n in [Notification.Name.languageChanged, .hotkeysChanged] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.fillMenu() }
        }
    }

    /// Menyns rader, på språket som gäller och med kortkommandona som de är inställda.
    private func fillMenu() {
        guard let menu = status.menu else { return }
        menu.removeAllItems()
        func item(_ title: String, _ action: Selector, hotkey: String? = nil) {
            let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            i.target = self
            if let id = hotkey, let c = Hotkeys.shared.combo(id), let k = Self.keyEquivalent(c) {
                i.keyEquivalent = k
                i.keyEquivalentModifierMask = Self.modifierMask(c)
            }
        }
        item(L("Stash left"), #selector(stashLeft), hotkey: "left")
        item(L("Stash right"), #selector(stashRight), hotkey: "right")
        item(L("Stash all the others"), #selector(stashOthers), hotkey: "others")
        item(L("Restore all"), #selector(unstashAll), hotkey: "restoreAll")
        menu.addItem(.separator())
        item(L("Turn the mode off"), #selector(modeOff))
        item(L("Settings…"), #selector(openSettings))
        menu.items.last?.keyEquivalent = ","
        menu.addItem(.separator())
        item(L("Accessibility permission…"), #selector(trust))
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: L("Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp     // terminate(_:) finns på NSApplication, inte här: med self som mål blev raden död
    }

    /// Tangenten som menyn visar för kombinationen (bara visning: kortkommandot är registrerat globalt).
    private static func keyEquivalent(_ c: Combo) -> String? {
        let special: [String: Int] = ["Left": NSLeftArrowFunctionKey, "Right": NSRightArrowFunctionKey, "Up": NSUpArrowFunctionKey,
                                      "Down": NSDownArrowFunctionKey, "Home": NSHomeFunctionKey, "End": NSEndFunctionKey,
                                      "PageUp": NSPageUpFunctionKey, "PageDown": NSPageDownFunctionKey, "ForwardDelete": NSDeleteFunctionKey]
        if let u = special[c.key] { return String(Character(UnicodeScalar(UInt16(u))!)) }
        if c.key.hasPrefix("F"), let n = Int(c.key.dropFirst()) { return String(Character(UnicodeScalar(UInt16(NSF1FunctionKey + n - 1))!)) }
        switch c.key {
        case "Return": return "\r"
        case "Space": return " "
        case "Delete": return String(Character(UnicodeScalar(8)))
        default: return (Hotkeys.layoutName(c) ?? c.key).lowercased()
        }
    }

    private static func modifierMask(_ c: Combo) -> NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        if c.mods.contains(.cmd) { m.insert(.command) }
        if c.mods.contains(.opt) { m.insert(.option) }
        if c.mods.contains(.ctrl) { m.insert(.control) }
        if c.mods.contains(.shift) { m.insert(.shift) }
        return m
    }

    /// Appen öppnas igen (Program, Spotlight) medan den redan kör. Utan Dock-ikon syns annars ingenting.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    private var settingsWindow: SettingsWindow?

    @objc func stashLeft()   { controller?.stashFocused(side: .left) }
    @objc func stashRight()  { controller?.stashFocused(side: .right) }
    @objc func stashOthers() { if let w = AX.focusedWindow() { controller?.stashOthers(keep: w) } }
    @objc func unstashAll()  { controller?.unstashAll() }
    @objc func modeOff()     { controller?.modeOff() }
    @objc func trust()       { if controller == nil { welcome.show() } else { AX.requestTrust() } }
    @objc func openSettings() {
        guard let controller else { welcome.show(); return }
        if settingsWindow == nil { settingsWindow = SettingsWindow(controller: controller) }
        settingsWindow?.show()
    }
}

/// Start vid inloggning via SMAppService. Bara för den installerade OwlhTuck.app: körd från
/// repot finns ingen app att starta. Första starten av appen slår på den, sedan styr inställningen.
enum LoginItem {
    static var inApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// Körs ur en monterad avbild, eller ur macOS tillfälliga kopia av en nedladdad app som inte flyttats.
    static var outsideApplications: Bool {
        let p = Bundle.main.bundlePath
        return inApp && (p.hasPrefix("/Volumes/") || p.contains("/AppTranslocation/"))
    }

    static var enabled: Bool { inApp && SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        guard inApp else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("OwlhTuck: inloggningsobjekt: \(error)")
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    static func enableOnFirstLaunch() {
        let key = "loginItemOffered"
        guard inApp, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        set(true)
    }
}

/// macOS 15+: "Dra fönster till skärmkanter för att placera dem sida vid sida" (Skrivbord och Dock).
/// macOS tar annars fönstret när pekaren når sidokanten, där drag-in fäster.
final class SystemEdgeTiling: EdgeTilingStore {
    static let shared = SystemEdgeTiling()
    private let domain = "com.apple.WindowManager" as CFString
    private let key = "EnableTilingByEdgeDrag" as CFString
    private let savedKey = "edgeTilingBefore"

    var system: Bool? {
        get {
            CFPreferencesAppSynchronize(domain)
            return CFPreferencesCopyAppValue(key, domain) as? Bool
        }
        set {
            CFPreferencesSetAppValue(key, newValue.map { $0 as CFBoolean }, domain)
            CFPreferencesAppSynchronize(domain)
        }
    }

    var saved: EdgeTilingBefore? {
        get { UserDefaults.standard.string(forKey: savedKey).flatMap(EdgeTilingBefore.init) }
        set {
            UserDefaults.standard.set(newValue?.rawValue, forKey: savedKey)
            UserDefaults.standard.synchronize()     // på disk innan macOS inställning ändras
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
