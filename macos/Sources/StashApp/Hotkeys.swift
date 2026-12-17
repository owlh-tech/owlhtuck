import AppKit
import Carbon.HIToolbox
import StashCore

extension Notification.Name {
    /// Kortkommandona har fått nya tangenter, eller en blev upptagen: menyn och Tangenter ritas om.
    static let hotkeysChanged = Notification.Name("OwlhTuckHotkeysChanged")
}

/// Globala kortkommandon via Carbon. Fungerar utan att appen är aktiv. Tangenterna är inställningen
/// `hotkeys` (se `Shortcuts` i StashCore); varje kortkommando registreras med ensamrätt, så att en
/// kombination ett annat program redan har märks i stället för att båda reagerar.
final class Hotkeys {
    static let shared = Hotkeys()

    private static let key = "hotkeys"
    /// Det som skiljer sig från standard, som det sparas.
    private(set) var map: [String: String]
    /// Kortkommandon vars tangent ett annat program har: de gör ingenting.
    private(set) var failed: Set<String> = []
    private var actions: [String: () -> Void] = [:]
    private var refs: [String: EventHotKeyRef] = [:]
    private var numbers: [UInt32: String] = [:]
    private var handler: EventHandlerRef?
    private var suspended = false

    private init() {
        map = Shortcuts.clean(UserDefaults.standard.dictionary(forKey: Self.key))
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let self_ = Unmanaged<Hotkeys>.fromOpaque(userData!).takeUnretainedValue()
            if let id = self_.numbers[hk.id] { self_.actions[id]?() }
            return noErr
        }, 1, &spec, me, &handler)
    }

    /// Vad varje kortkommando gör. Registrerar dem med tangenterna i inställningen.
    func start(_ actions: [String: () -> Void]) {
        self.actions = actions
        register()
    }

    /// Nya tangenter (bara det som skiljer från standard): sparas och registreras om.
    func apply(_ new: [String: String]) {
        map = new
        UserDefaults.standard.set(new, forKey: Self.key)
        register()
    }

    func combo(_ id: String) -> Combo? { Shortcuts.combo(map, id) }

    /// Medan en tangent spelas in släpper appen sina egna, så att trycket når inställningsfönstret.
    func suspend() { suspended = true; unregisterAll() }
    func resume() { guard suspended else { return }; suspended = false; register() }

    private func unregisterAll() {
        refs.values.forEach { UnregisterEventHotKey($0) }
        refs = [:]
    }

    private func register() {
        unregisterAll()
        guard !suspended else { return }
        var failed: Set<String> = []
        numbers = [:]
        for (n, b) in Shortcuts.all.enumerated() where actions[b.id] != nil {
            guard let c = combo(b.id) else { continue }
            let hkID = EventHotKeyID(signature: OSType(0x53544153 /* STAS */), id: UInt32(n + 1))
            var ref: EventHotKeyRef?
            let err = RegisterEventHotKey(UInt32(c.keyCode), UInt32(c.carbonMods), hkID, GetApplicationEventTarget(),
                                          OptionBits(kEventHotKeyExclusive), &ref)
            if err == noErr, let ref { refs[b.id] = ref; numbers[UInt32(n + 1)] = b.id }
            else { failed.insert(b.id); NSLog("[hotkeys] \(b.id) \(c.text) not registered (\(err))") }
        }
        self.failed = failed
        NotificationCenter.default.post(name: .hotkeysChanged, object: nil)
    }

    /// Har ett annat program `c` redan? Provas med en registrering som släpps direkt. Bara meningsfullt
    /// medan appens egna är släppta (`suspend`), annars svarar den på sina egna.
    func takenElsewhere(_ c: Combo) -> Bool {
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x53544154 /* STAT */), id: 999)
        let err = RegisterEventHotKey(UInt32(c.keyCode), UInt32(c.carbonMods), hkID, GetApplicationEventTarget(),
                                      OptionBits(kEventHotKeyExclusive), &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return err != noErr
    }

    /// Har macOS själv `c`, påslaget, under Tangentbord > Kortkommandon (com.apple.symbolichotkeys)?
    static func takenBySystem(_ c: Combo) -> Bool {
        guard let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
            .dictionary(forKey: "AppleSymbolicHotKeys") as? [String: [String: Any]] else { return false }
        return all.values.contains { e in
            let on = (e["enabled"] as? Bool) ?? ((e["enabled"] as? Int) == 1)
            guard on, let v = e["value"] as? [String: Any], let p = v["parameters"] as? [Int], p.count == 3 else { return false }
            return p[1] == c.keyCode && Combo.mods(eventFlags: p[2]) == c.mods
        }
    }

    /// Tangentens namn i layouten som gäller (en bokstav eller siffra): "Z" på ett tyskt tangentbord
    /// där en amerikansk layout har Y. Nil för tangenter som har en egen symbol.
    static func layoutName(_ c: Combo) -> String? {
        guard c.key.count == 1, c.keyCode >= 0,
              let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            var dead: UInt32 = 0, len = 0
            var chars = [UniChar](repeating: 0, count: 4)
            let err = UCKeyTranslate(layout, UInt16(c.keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                     OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &len, &chars)
            guard err == noErr, len > 0 else { return nil }
            let s = String(utf16CodeUnits: chars, count: len).uppercased()
            return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
        }
    }

    /// Kombinationen som den ritas, i layouten som gäller.
    static func caps(_ c: Combo?) -> [String] { c?.caps(name: layoutName) ?? [] }
    static func symbol(_ c: Combo?) -> String { c?.symbol(name: layoutName) ?? "" }
}
