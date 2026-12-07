import Foundation

/// En utfälld ruta man valt något till i en av macOS inmatningsrutor (Emojier och symboler). Inmatningsrutan
/// sticker ut över scenen, så när den stängs står pekaren utanför. Rutan ligger därför kvar ute tills
/// pekaren varit tillbaka i den eller i en annan stash, eller man klickar utanför. Klicket som stänger
/// inmatningsrutan räknas inte: det gäller bara den.
public struct PanelHold {
    public enum Pointer { case panel, stash, outside }
    private var id: Int?            // den utfällda rutan inmatningsrutan hör till
    private var open = false        // inmatningsrutan syntes vid senaste provet
    private var closing = false     // klicket som stänger den har kommit
    public init() {}

    /// Ett prov av pekaren. Sant om `out` ska ligga kvar ute fast pekaren är utanför.
    public mutating func sample(out: Int?, pointer: Pointer, open: Bool) -> Bool {
        guard let out else { self = PanelHold(); return false }
        switch pointer {
        case .panel: id = out; closing = false
        case .stash: id = nil
        case .outside: break
        }
        self.open = open
        return pointer == .outside && id == out
    }

    /// Ett tryck utanför. Sant om det bara stänger inmatningsrutan; annars gäller det rutan som vanligt.
    public mutating func press(out: Int?) -> Bool {
        if let out, id == out, open, !closing { closing = true; return true }
        self = PanelHold()
        return false
    }
}
