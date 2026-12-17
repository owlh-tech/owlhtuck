import Foundation

/// Vad uppdateringskollen kommer fram till, skilt från frågan till GitHub (StashApp/Updates.swift),
/// så att testerna kan köra den på påhittade svar. Samma regler som Windows `UpdateCheck.h`.
///
/// Releaserna delar taggar med Windows, och alla taggar har inte en Mac-version (0.1.3 var bara
/// Windows), så "senaste releasen" är fel fråga. Svaret är den nyaste releasen som har en dmg.
/// Utkast och taggar med suffix (v0.2.0-beta) erbjuds aldrig. GitHubs pre-release-ruta tittas
/// inte på: alla releaser till och med 0.1.5 har den ikryssad.
public enum UpdateCheck {
    public struct Release: Equatable {
        public let version: String     // taggen utan "v"
        public let url: String         // releasens sida
        public init(version: String, url: String) { self.version = version; self.url = url }
    }

    /// a < b: -1, lika: 0, a > b: 1. "v0.2.0" och "0.2.0" är samma, en del som saknas räknas som 0
    /// ("0.2" == "0.2.0"). Ett suffix ("0.2.0-beta") kommer före den rena versionen.
    public static func compare(_ a: String, _ b: String) -> Int {
        func split(_ v: String) -> ([Int], String) {
            var v = v.trimmingCharacters(in: .whitespaces)
            if v.first == "v" || v.first == "V" { v.removeFirst() }
            var suffix = ""
            if let dash = v.firstIndex(of: "-") { suffix = String(v[v.index(after: dash)...]); v = String(v[..<dash]) }
            var parts = v.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
            while parts.count < 3 { parts.append(0) }
            return (parts, suffix)
        }
        let (pa, sa) = split(a), (pb, sb) = split(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        if sa.isEmpty != sb.isEmpty { return sa.isEmpty ? 1 : -1 }
        return sa < sb ? -1 : sa > sb ? 1 : 0
    }

    /// Ett versionsnummer som går att jämföra med en release: siffror med punkter, kanske ett
    /// suffix. Ett lokalt bygge (scripts/make-app.sh skriver "dev-ÅÅÅÅ.MM.DD", körd från repot
    /// finns ingen version) är inget sådant och jämförs inte.
    public static func isRelease(_ version: String?) -> Bool {
        guard var v = version?.trimmingCharacters(in: .whitespaces) else { return false }
        if v.first == "v" || v.first == "V" { v.removeFirst() }
        if let dash = v.firstIndex(of: "-") { v = String(v[..<dash]) }
        let parts = v.split(separator: ".", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.count <= 3 && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }
    }

    /// Mac-appen som en release bär den: OwlhTuck-mac.dmg, eller OwlhTuck-<version>.dmg som
    /// scripts/package.sh bygger.
    public static func isDmg(_ name: String) -> Bool {
        name.range(of: #"^OwlhTuck(-[^/\\]+)?\.dmg$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Ur GitHubs GET /repos/{owner}/{repo}/releases: den nyaste publicerade releasen med en dmg,
    /// efter version, inte efter datum eller ordning.
    public static func newestMac(_ releases: [[String: Any]]) -> Release? {
        var best: Release?
        for r in releases {
            if r["draft"] as? Bool == true { continue }
            guard var tag = r["tag_name"] as? String, !tag.isEmpty, !tag.contains("-") else { continue }
            let assets = r["assets"] as? [[String: Any]] ?? []
            guard assets.contains(where: { isDmg($0["name"] as? String ?? "") }) else { continue }
            if tag.first == "v" || tag.first == "V" { tag.removeFirst() }
            if let b = best, compare(tag, b.version) <= 0 { continue }
            best = Release(version: tag, url: r["html_url"] as? String ?? "")
        }
        return best
    }

    /// Svaret på en tryckning, ur GitHubs svar (JSON-data) och versionen som kör.
    public enum Answer: Equatable {
        case current(Release)              // senaste versionen
        case newer(Release)                // en nyare finns
        case local(Release)                // lokalt bygge: inget att jämföra, men den nyaste finns
        case failed(Failure)               // gick inte att kolla, och varför
    }

    /// Varför. Texten sätts av appen, på språket som gäller.
    public enum Failure: Equatable {
        case noConnection                  // inget svar alls
        case http(Int)                     // GitHub svarade med en annan status än 200
        case unreadable                    // svaret var inte en lista med releaser
        case noMacRelease                  // ingen release har en dmg
    }

    public static func answer(_ data: Data, running: String?) -> Answer {
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else {
            return .failed(.unreadable)
        }
        guard let newest = newestMac(list) else { return .failed(.noMacRelease) }
        guard isRelease(running), let running else { return .local(newest) }
        return compare(newest.version, running) > 0 ? .newer(newest) : .current(newest)
    }
}
