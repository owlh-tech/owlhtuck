import AppKit
import Carbon.HIToolbox
import ServiceManagement
import StashCore

/// Meny-bar-app utan Dock-ikon. Allt arbete sker i StashController.
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var status: NSStatusItem!
    private var controller: StashController?     // nil tills Hjälpmedel är påslaget
    private var hotkeys: Hotkeys!
    private var mouseTap: MouseTap!

    func applicationDidFinishLaunching(_ n: Notification) {
        if LoginItem.outsideApplications { askToMove(); return }
        makeMenu()
        if AX.trusted { start() } else { welcome.show() }
    }

    /// Utan Hjälpmedel går det varken att se eller flytta fönster, och musavlyssningen går inte att skapa.
    /// Därför börjar allt först när behörigheten finns.
    private func start() {
        guard controller == nil else { return }
        controller = StashController()
        hotkeys = Hotkeys()
        mouseTap = MouseTap(onSwapClick: { [weak self] in self?.controller?.swapAtPointer() ?? false },
                            onClick: { [weak self] p in self?.controller?.clicked(at: p) },
                            onDoubleClick: { [weak self] p in self?.controller?.doubleClicked(at: p) ?? false })
        mouseTap.onDown = { [weak self] p in self?.controller?.mouseDown(at: p) }
        mouseTap.onDrag = { [weak self] p in self?.controller?.mouseDragged(to: p) }
        mouseTap.onUp = { [weak self] p in self?.controller?.mouseUp(at: p) }
        mouseTap.onCancel = { [weak self] in self?.controller?.cancelDrag() }

        let cmdAlt = cmdKey | optionKey
        hotkeys.bind(key: kVK_ANSI_H, mods: cmdAlt)        { [weak self] in self?.controller?.stashFocused(side: .left) }
        hotkeys.bind(key: kVK_LeftArrow, mods: cmdAlt)     { [weak self] in self?.controller?.stashFocused(side: .left) }
        hotkeys.bind(key: kVK_ANSI_L, mods: cmdAlt)        { [weak self] in self?.controller?.stashFocused(side: .right) }
        hotkeys.bind(key: kVK_RightArrow, mods: cmdAlt)    { [weak self] in self?.controller?.stashFocused(side: .right) }
        hotkeys.bind(key: kVK_Return, mods: cmdAlt)        { [weak self] in self?.controller?.toggleFocused() }
        hotkeys.bind(key: kVK_ANSI_M, mods: cmdAlt)        { [weak self] in if let w = AX.focusedWindow() { self?.controller?.stashOthers(keep: w) } }
        hotkeys.bind(key: kVK_ANSI_J, mods: cmdAlt)        { [weak self] in self?.controller?.swapFocused() }
        hotkeys.bind(key: kVK_ANSI_U, mods: cmdAlt)        { [weak self] in self?.controller?.unstashAll() }
        // Tiling: byt ruta med grannen (vim-riktningar, som ⌘⌥H/L)
        hotkeys.bind(key: kVK_ANSI_H, mods: cmdAlt | shiftKey) { [weak self] in self?.controller?.moveFocusedTile(.left) }
        hotkeys.bind(key: kVK_ANSI_J, mods: cmdAlt | shiftKey) { [weak self] in self?.controller?.moveFocusedTile(.down) }
        hotkeys.bind(key: kVK_ANSI_K, mods: cmdAlt | shiftKey) { [weak self] in self?.controller?.moveFocusedTile(.up) }
        hotkeys.bind(key: kVK_ANSI_L, mods: cmdAlt | shiftKey) { [weak self] in self?.controller?.moveFocusedTile(.right) }

        if EdgeTiling.enabled { askDisableTiling() }
        LoginItem.enableOnFirstLaunch()
    }

    private lazy var welcome = WelcomeWindow { [weak self] in self?.start() }

    /// Startad direkt ur avbilden: behörigheten och inloggningsobjektet hade pekat på en plats som försvinner.
    private func askToMove() {
        let a = NSAlert()
        a.messageText = "Dra OwlhTuck till Program först"
        a.informativeText = "Öppna den sedan därifrån. Den kan inte köras direkt ur den nedladdade filen."
        a.addButton(withTitle: "Avsluta")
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
        let menu = NSMenu()
        menu.addItem(withTitle: "Stasha vänster  ⌘⌥H", action: #selector(stashLeft), keyEquivalent: "")
        menu.addItem(withTitle: "Stasha höger  ⌘⌥L", action: #selector(stashRight), keyEquivalent: "")
        menu.addItem(withTitle: "Stasha alla andra  ⌘⌥M", action: #selector(stashOthers), keyEquivalent: "")
        menu.addItem(withTitle: "Avstasha allt  ⌘⌥U", action: #selector(unstashAll), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Stäng av läget", action: #selector(modeOff), keyEquivalent: "")
        menu.addItem(withTitle: "Inställningar…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Hjälpmedel-behörighet…", action: #selector(trust), keyEquivalent: "")
        tilingItem = menu.addItem(withTitle: "Stäng av macOS kanttiling (krockar med drag)", action: #selector(disableTiling),
                                  keyEquivalent: "")
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "Avsluta", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        quit.target = NSApp     // terminate(_:) finns på NSApplication, inte här: med self som mål blev raden död
        menu.delegate = self
        status.menu = menu
    }

    /// Appen öppnas igen (Program, Spotlight) medan den redan kör. Utan Dock-ikon syns annars ingenting.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    private var tilingItem: NSMenuItem!
    private var settingsWindow: SettingsWindow?

    func menuNeedsUpdate(_ menu: NSMenu) {
        tilingItem.isHidden = !EdgeTiling.enabled
    }

    /// macOS egen tiling tar fönstret när pekaren når sidokanten, där drag-in fäster. Fråga en gång per start.
    private func askDisableTiling() {
        let a = NSAlert()
        a.messageText = "macOS kanttiling är på"
        a.informativeText = "När du drar ett fönster mot sidokanten tar macOS över och tilar det, och då krockar det med "
            + "OwlhTuck. Stäng av ”Dra fönster till skärmkanter för att placera dem sida vid sida”? "
            + "Option-drag och dra mot toppen fungerar som förut."
        a.addButton(withTitle: "Stäng av")
        a.addButton(withTitle: "Inte nu")
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn { EdgeTiling.disable() }
    }

    @objc func disableTiling() { EdgeTiling.disable() }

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
enum EdgeTiling {
    private static let domain = "com.apple.WindowManager" as CFString
    private static let key = "EnableTilingByEdgeDrag" as CFString

    static var enabled: Bool {
        (CFPreferencesCopyAppValue(key, domain) as? Bool) ?? true     // saknas nyckeln är det på
    }

    static func disable() {
        CFPreferencesSetAppValue(key, kCFBooleanFalse, domain)
        CFPreferencesAppSynchronize(domain)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
