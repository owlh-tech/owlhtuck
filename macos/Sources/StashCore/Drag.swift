import Foundation

/// Var ett fönsterdrag landar om man släpper nu.
public enum Drop: Equatable {
    case none            // inget händer (stash: tillbaka på sin plats)
    case side(Side)      // stashas, eller flyttas, till den rännan
    case stage           // en stash lämnar rännan
}

/// Pekaren avgör, även för ett fönster som kommer in (spec 6.2 tar fönstrets mitt på bred skärm;
/// pekaren är förutsägbar och samma överallt). Fäster gör det bara när pekaren är inom `edge` px
/// från skärmkanten, lika brett på alla skärmar. En stash lämnar rännan först efter `minTravel` px,
/// så att ett litet ryck inte avstashar.
public func dropTarget(px: Double, py: Double, zones z: Zones, stashed: Bool, travel: Double, minTravel: Double,
                       edge: Double) -> Drop {
    if z.left && px < z.screen.x + edge { return .side(.left) }
    if z.right && px >= z.screen.maxX - edge { return .side(.right) }
    return stashed && travel >= minTravel ? .stage : .none
}
