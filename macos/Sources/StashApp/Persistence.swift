import Foundation
import CoreGraphics
import StashCore

/// Sparas i UserDefaults så en omstart av appen återtar stasharna.
/// AXUIElement överlever inte en omstart. Fönster matchas i första hand på CGWindowID (ändras inte
/// med titeln), sedan pid + ram, sist titel.
enum Persistence {
    struct Key: Codable {
        var id: Int; var bundleID: String?; var title: String; var pid: pid_t
        var windowID: CGWindowID?; var frame: Rect?
    }
    struct Snapshot: Codable { var model: Model; var keys: [Key] }

    private static let key = "owlhtuck.snapshot.v1"
    private static let oldKeys = ["owlhtuc.snapshot.v1", "owlhstash.snapshot.v1", "sidestash.snapshot.v1"]     // innan appen bytte namn

    static func save(_ c: StashController) {
        if let data = try? JSONEncoder().encode(c.snapshot()) { UserDefaults.standard.set(data, forKey: key) }
    }
    static func restore(into c: StashController) {
        guard let data = ([key] + oldKeys).lazy.compactMap({ UserDefaults.standard.data(forKey: $0) }).first,
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        c.adopt(snap)
    }
    static func clear() { ([key] + oldKeys).forEach(UserDefaults.standard.removeObject(forKey:)) }
}
