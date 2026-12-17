import Foundation

/// En översättning ur `i18n/<kod>.json` (se i18n/README.md): den engelska texten, precis som koden
/// har den i anropet till `L`, mot översättningen. Samma filer som Windows läser, så en text översätts en gång.
public struct Catalog: Equatable {
    public let texts: [String: String]
    public init(texts: [String: String] = [:]) { self.texts = texts }

    /// Nil om det inte är ett JSON-objekt med texter.
    public init?(json: Data) {
        guard let o = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        texts = o.compactMapValues { $0 as? String }
    }

    /// Översättningen, eller den engelska texten när filen saknar den eller har den tom. Två
    /// betydelser av samma engelska text skiljs åt med `note`: "Left" med "key" slås upp som
    /// "Left @key", och sedan som "Left".
    public func text(_ english: String, note: String? = nil) -> String {
        if let note, let t = texts["\(english) @\(note)"], !t.isEmpty { return t }
        if let t = texts[english], !t.isEmpty { return t }
        return english
    }
}

/// Ett språk som `i18n/languages.json` listar. `name` är språkets namn på språket självt.
public struct LanguageInfo: Equatable {
    public let code: String, name: String, verified: Bool
    public init(code: String, name: String, verified: Bool) { self.code = code; self.name = name; self.verified = verified }

    /// Listan ur languages.json, engelska först. Engelska läggs till om filen saknar den.
    public static func list(json: Data?) -> [LanguageInfo] {
        let raw = json.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [[String: Any]] } ?? []
        var out = raw.compactMap { d -> LanguageInfo? in
            guard let c = d["code"] as? String, !c.isEmpty else { return nil }
            return LanguageInfo(code: c, name: d["name"] as? String ?? c, verified: d["verified"] as? Bool ?? false)
        }
        if !out.contains(where: { $0.code == "en" }) { out.insert(LanguageInfo(code: "en", name: "English", verified: true), at: 0) }
        return out
    }

    /// Koden bland `codes` för systemets språk, i användarens ordning (`preferred`, som
    /// `Locale.preferredLanguages` ger dem): samma kod, annars samma språk ("pt-PT" får "pt-BR").
    /// Det första språket i ordningen som finns avgör. "en" om inget finns. Som Windows `pick`.
    public static func pick(preferred: [String], codes: [String]) -> String {
        func lang(_ c: String) -> String { String(c.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "") }
        for p in preferred {
            let p = p.replacingOccurrences(of: "_", with: "-")
            if let c = codes.first(where: { $0.caseInsensitiveCompare(p) == .orderedSame }) { return c }
            // "sv-SE" ger "sv", "pt-PT" ger "pt-BR"; ett skript i mitten ("zh-Hans-CN") räknas inte
            if let c = codes.first(where: { lang($0) == lang(p) }) { return c }
        }
        return "en"
    }

    /// Inställningen `language`: "system" eller en kod. En okänd kod är engelska.
    public static func resolve(setting: String, preferred: [String], codes: [String]) -> String {
        if setting == "system" || setting.isEmpty { return pick(preferred: preferred, codes: codes) }
        return codes.contains(setting) ? setting : "en"
    }
}

extension String {
    /// Som Qt:s `arg`: det lägsta numrerade `%n` (1 till 9) i texten byts mot `value`, överallt där
    /// det står. Så kan en översättning flytta en del dit meningen behöver den.
    public func arg(_ value: Any) -> String {
        let chars = Array(self)
        var lowest: Character?
        for i in chars.indices.dropLast() where chars[i] == "%" && ("1"..."9").contains(chars[i + 1]) {
            if lowest == nil || chars[i + 1] < lowest! { lowest = chars[i + 1] }
        }
        guard let n = lowest else { return self }
        return replacingOccurrences(of: "%\(n)", with: "\(value)")
    }
}
