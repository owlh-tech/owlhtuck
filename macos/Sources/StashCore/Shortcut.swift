import Foundation

/// En tangentkombination: modifierare och en tangent, efter tangentens plats (macOS virtuella
/// tangentkoder, `kVK_*`). Skrivs "Cmd+Opt+H" i inställningarna och ritas "⌘⌥H".
public struct Combo: Equatable, Hashable {
    public struct Mods: OptionSet, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let cmd = Mods(rawValue: 1), ctrl = Mods(rawValue: 2), opt = Mods(rawValue: 4), shift = Mods(rawValue: 8)
    }
    public var mods: Mods
    public var key: String           // namnet i `Combo.keys`, som "H", "Left", "F5"

    public init(mods: Mods, key: String) { self.mods = mods; self.key = key }

    /// Modifierarna i den ordning de skrivs och ritas (som appen alltid ritat dem: ⌘⌥⇧H).
    static let modOrder: [(Mods, String, String)] = [(.cmd, "Cmd", "⌘"), (.ctrl, "Ctrl", "⌃"), (.opt, "Opt", "⌥"), (.shift, "Shift", "⇧")]
    private static let modAlias: [String: Mods] = ["cmd": .cmd, "command": .cmd, "ctrl": .ctrl, "control": .ctrl,
                                                     "opt": .opt, "option": .opt, "alt": .opt, "shift": .shift]

    /// Tangenterna en kombination kan sluta i, med sina virtuella koder. Bokstäverna och siffrorna
    /// efter en amerikansk tangentbordslayout; skiljetecken är utelämnade, de flyttar mellan layouter.
    public static let keys: [String: Int] = {
        var k: [String: Int] = [
            "A": 0x00, "S": 0x01, "D": 0x02, "F": 0x03, "H": 0x04, "G": 0x05, "Z": 0x06, "X": 0x07, "C": 0x08, "V": 0x09,
            "B": 0x0B, "Q": 0x0C, "W": 0x0D, "E": 0x0E, "R": 0x0F, "Y": 0x10, "T": 0x11, "O": 0x1F, "U": 0x20, "I": 0x22,
            "P": 0x23, "L": 0x25, "J": 0x26, "K": 0x28, "N": 0x2D, "M": 0x2E,
            "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "9": 0x19, "7": 0x1A, "8": 0x1C, "0": 0x1D,
            "Return": 0x24, "Space": 0x31, "Delete": 0x33, "ForwardDelete": 0x75, "Home": 0x73, "End": 0x77,
            "PageUp": 0x74, "PageDown": 0x79, "Left": 0x7B, "Right": 0x7C, "Down": 0x7D, "Up": 0x7E]
        let f = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, 0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A]
        for (i, c) in f.enumerated() { k["F\(i + 1)"] = c }
        return k
    }()
    private static let symbols: [String: String] = ["Return": "↩", "Space": "Space", "Delete": "⌫", "ForwardDelete": "⌦",
        "Home": "↖", "End": "↘", "PageUp": "⇞", "PageDown": "⇟", "Left": "←", "Right": "→", "Down": "↓", "Up": "↑"]

    public var keyCode: Int { Self.keys[key] ?? -1 }

    /// Kombinationen en tangenttryckning ger, eller nil om tangenten inte kan avsluta ett kortkommando.
    public init?(mods: Mods, keyCode: Int) {
        guard let k = Self.keys.first(where: { $0.value == keyCode })?.key else { return nil }
        self.init(mods: mods, key: k)
    }

    /// "cmd+opt+return", "Cmd + Shift + F5" i sin enda stavning. Nil om det inte är en kombination:
    /// exakt en tangent sist, och ⌘, ⌃ eller ⌥ (⇧ ensam skulle ta en bokstav från alla program).
    public init?(_ text: String) {
        let parts = text.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        var mods: Mods = [], key: String?
        for (i, p) in parts.enumerated() {
            if let m = Self.modAlias[p.lowercased()] { mods.insert(m); continue }
            guard key == nil, i == parts.count - 1 else { return nil }
            key = Self.keys.keys.first { $0.caseInsensitiveCompare(p) == .orderedSame }
            if key == nil { return nil }
        }
        guard let key else { return nil }
        self.init(mods: mods, key: key)
        guard isValid else { return nil }
    }

    /// Duger som kortkommando: ⌘, ⌃ eller ⌥ med en känd tangent.
    public var isValid: Bool { !mods.isDisjoint(with: [.cmd, .ctrl, .opt]) && Self.keys[key] != nil }

    /// Stavningen inställningen sparar: "Cmd+Opt+H".
    public var text: String { (Self.modOrder.filter { mods.contains($0.0) }.map(\.1) + [key]).joined(separator: "+") }

    /// Som tangenter att rita: ["⌘", "⌥", "H"]. `name` ger tangentens namn i den layout som gäller.
    public func caps(name: (Combo) -> String? = { _ in nil }) -> [String] {
        Self.modOrder.filter { mods.contains($0.0) }.map(\.2) + [Self.symbols[key] ?? name(self) ?? key]
    }

    /// Som en text: "⌘⌥H".
    public func symbol(name: (Combo) -> String? = { _ in nil }) -> String { caps(name: name).joined() }

    /// Modifierarna som Carbon vill ha dem (cmdKey, shiftKey, optionKey, controlKey).
    public var carbonMods: Int {
        (mods.contains(.cmd) ? 0x0100 : 0) | (mods.contains(.shift) ? 0x0200 : 0)
            | (mods.contains(.opt) ? 0x0800 : 0) | (mods.contains(.ctrl) ? 0x1000 : 0)
    }

    /// Ur modifierarna som NSEvent och com.apple.symbolichotkeys skriver dem.
    public static func mods(eventFlags f: Int) -> Mods {
        var m: Mods = []
        if f & (1 << 20) != 0 { m.insert(.cmd) }
        if f & (1 << 18) != 0 { m.insert(.ctrl) }
        if f & (1 << 19) != 0 { m.insert(.opt) }
        if f & (1 << 17) != 0 { m.insert(.shift) }
        return m
    }
}

/// Kortkommandona och vilka tangenter de har. Inställningen `hotkeys`: kortkommando -> kombination
/// ("Cmd+Opt+H"), eller "" för ingen, bara för de som skiljer sig från standard. Samma id som
/// Windows `hotkeys`. Att stasha åt vänster har två (H och pilen), båda sina egna.
public enum Shortcuts {
    public struct Binding: Equatable {
        public let id: String, key: String
    }

    public static let all: [Binding] = [
        Binding(id: "left", key: "Cmd+Opt+H"), Binding(id: "leftArrow", key: "Cmd+Opt+Left"),
        Binding(id: "right", key: "Cmd+Opt+L"), Binding(id: "rightArrow", key: "Cmd+Opt+Right"),
        Binding(id: "unstash", key: "Cmd+Opt+Return"), Binding(id: "others", key: "Cmd+Opt+M"),
        Binding(id: "swap", key: "Cmd+Opt+J"), Binding(id: "restoreAll", key: "Cmd+Opt+U"),
        Binding(id: "tileLeft", key: "Cmd+Opt+Shift+H"), Binding(id: "tileDown", key: "Cmd+Opt+Shift+J"),
        Binding(id: "tileUp", key: "Cmd+Opt+Shift+K"), Binding(id: "tileRight", key: "Cmd+Opt+Shift+L"),
    ]

    public static func defaultKey(_ id: String) -> String? { all.first { $0.id == id }?.key }

    /// En karta utifrån (UserDefaults) med det som inte är ett kortkommando och en kombination
    /// (eller "") bortsållat, och det som säger standard borttaget.
    public static func clean(_ v: Any?) -> [String: String] {
        guard let d = v as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (id, raw) in d {
            guard let def = defaultKey(id), let s = raw as? String else { continue }
            let c = s.trimmingCharacters(in: .whitespaces).isEmpty ? "" : Combo(s)?.text
            if let c, c != def { out[id] = c }
        }
        return out
    }

    /// Kombinationen ett kortkommando har: sin egen i `map`, annars standard. "" för ingen.
    public static func key(_ map: [String: String], _ id: String) -> String { map[id] ?? defaultKey(id) ?? "" }
    public static func combo(_ map: [String: String], _ id: String) -> Combo? { Combo(key(map, id)) }

    /// Ett kortkommando får en kombination ("" för ingen): den nya kartan. Standard sparas inte.
    public static func with(_ map: [String: String], _ id: String, _ c: String) -> [String: String] {
        var out = map
        out[id] = c == defaultKey(id) ? nil : c
        return out
    }

    /// Ett annat kortkommando som redan har `c`, eller nil.
    public static func taken(_ map: [String: String], by id: String, _ c: String) -> String? {
        guard !c.isEmpty else { return nil }
        return all.first { $0.id != id && key(map, $0.id) == c }?.id
    }

    /// Två kombinationer som en text: "⌘⌥H / L" när bara sista tangenten skiljer, annars båda
    /// hela; den ena ensam om den andra saknas.
    public static func pair(_ a: Combo?, _ b: Combo?, name: (Combo) -> String? = { _ in nil }) -> String {
        guard let a, let b else { return (a ?? b)?.symbol(name: name) ?? "" }
        if a.mods == b.mods { return a.symbol(name: name) + " / " + (b.caps(name: name).last ?? "") }
        return a.symbol(name: name) + " / " + b.symbol(name: name)
    }
}
