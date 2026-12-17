import Foundation
import StashCore

/// En text som användaren ser, på språket som gäller. Koden skriver den engelska texten, och
/// `i18n/check.py` hittar den i anropet till `L` (se i18n/README.md). Bara en hel text per anrop, med
/// `%1`, `%2` för delar som fylls i med `.arg(...)`, aldrig bitar som limmas ihop. Två betydelser
/// av samma engelska text skiljs åt med `note`, en sträng direkt efter texten.
func L(_ text: String, _ note: String? = nil) -> String { I18n.shared.catalog.text(text, note: note) }

extension Notification.Name {
    /// Språket har bytts: menyn och inställningsfönstret ritas om.
    static let languageChanged = Notification.Name("OwlhTuckLanguageChanged")
}

/// Språket allt i appen visas på. Översättningarna är JSON-filerna i `i18n/` i repots rot, samma
/// som Windows läser. `scripts/build-app.sh` kopierar dem till appens Resources; körd från repot
/// läses de därifrån. En fil med samma namn i ~/Library/Application Support/OwlhTuck/i18n/ läses
/// i stället för den inbyggda, så att den som översätter kan prova utan att bygga.
final class I18n {
    static let shared = I18n()

    /// Inställningen `language`: "system" eller en kod.
    private static let key = "language"
    private(set) var setting: String
    /// Koden som gäller nu.
    private(set) var language = "en"
    private(set) var catalog = Catalog()
    let languages: [LanguageInfo]

    private static var builtIn: URL? {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("i18n"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("languages.json").path) { return r }
        // Körd från repot: macos/Sources/StashApp/I18n.swift -> i18n/
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../i18n").standardized
        return FileManager.default.fileExists(atPath: repo.appendingPathComponent("languages.json").path) ? repo : nil
    }
    static var overrideDir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OwlhTuck/i18n")
    }

    private init() {
        languages = LanguageInfo.list(json: Self.builtIn.flatMap { try? Data(contentsOf: $0.appendingPathComponent("languages.json")) })
        setting = UserDefaults.standard.string(forKey: Self.key) ?? "system"
        load()
    }

    /// Koden "system" står för på den här datorn.
    var systemLanguage: String { LanguageInfo.pick(preferred: Locale.preferredLanguages, codes: languages.map(\.code)) }

    /// Byter språk, sparar inställningen och säger till. Att välja samma igen läser filen igen.
    func use(_ new: String) {
        setting = new
        UserDefaults.standard.set(new, forKey: Self.key)
        load()
        NotificationCenter.default.post(name: .languageChanged, object: nil)
    }

    private func load() {
        language = LanguageInfo.resolve(setting: setting, preferred: Locale.preferredLanguages, codes: languages.map(\.code))
        guard language != "en" else { catalog = Catalog(); return }
        let name = "\(language).json"
        let own = Self.overrideDir.appendingPathComponent(name)
        let data = (try? Data(contentsOf: own)) ?? Self.builtIn.flatMap { try? Data(contentsOf: $0.appendingPathComponent(name)) }
        catalog = data.flatMap(Catalog.init(json:)) ?? Catalog()
        if data == nil { NSLog("[i18n] no file for \(language)") }
    }
}
