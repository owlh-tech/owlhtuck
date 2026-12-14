/// Var macOS inställning "Dra fönster till skärmkanter" och dess sparade värde ligger.
public protocol EdgeTilingStore: AnyObject {
    /// macOS värde. nil: nyckeln saknas, och då är kanttiling på.
    var system: Bool? { get set }
    /// Det som gällde innan OwlhTuck stängde av. nil: OwlhTuck håller den inte avstängd.
    var saved: EdgeTilingBefore? { get set }
}

/// Bara lägen där kanttiling var på: var den redan av finns inget att ge tillbaka.
public enum EdgeTilingBefore: String {
    case unset, on
}

/// Kanttiling är av medan läget är på, och kommer tillbaka efteråt.
public enum EdgeTiling {
    /// Det sparade värdet skrivs före avstängningen och aldrig över: efter en krasch är macOS värde
    /// OwlhTucks eget "av", inte användarens.
    public static func hold(_ s: EdgeTilingStore) {
        guard s.system != false else { return }
        if s.saved == nil { s.saved = s.system == nil ? .unset : .on }
        s.system = false
    }

    public static func release(_ s: EdgeTilingStore) {
        guard let before = s.saved else { return }
        s.system = before == .on ? true : nil
        s.saved = nil
    }
}
