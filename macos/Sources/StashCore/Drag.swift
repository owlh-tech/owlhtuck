import Foundation

/// Var ett fönsterdrag landar om man släpper nu.
public enum Drop: Equatable {
    case none            // inget händer (stash: tillbaka på sin plats)
    case side(Side)      // stashas, eller flyttas, till den rännan
    case stage           // en stash lämnar rännan
}

/// Ett fönster som skakas medan det dras (spec 6.2): 4 vändningar i sidled inom 700 ms, varje
/// sträcka minst 60 px, mest i sidled (all lodrät rörelse under halva den vågräta), sedan 1 s
/// paus som räcker längre än draget. En kortare sträcka bryter kedjan. Samma som Windows
/// `ShakeDetector`.
public struct Shake {
    public static let reversals = 4, window = 0.7, minLeg = 60.0, cooldown = 1.0
    private struct Leg { let t: Double; let h: Double; let v: Double }
    private var px = 0.0, py = 0.0, dir = 0, legX = 0.0, legY = 0.0
    private var legs: [Leg] = []
    private var cooldownUntil = -Double.infinity
    public init() {}

    /// Ett nytt drag från (x, y). Pausen ligger kvar.
    public mutating func begin(_ x: Double, _ y: Double) { px = x; py = y; dir = 0; legs = [] }

    /// Pekaren nu (`t` i sekunder): true en gång, när det här provet fullbordar en skakning.
    public mutating func feed(_ x: Double, _ y: Double, at t: Double) -> Bool {
        let dx = x - px
        if abs(dx) >= 2 {
            let d = dx > 0 ? 1 : -1
            if dir == 0 {
                dir = d; legX = px; legY = py
            } else if d != dir {
                // förra provet var vändpunkten: sträckan slutar där
                let h = abs(px - legX), v = abs(py - legY)
                if h >= Self.minLeg { legs.append(Leg(t: t, h: h, v: v)) } else { legs = [] }
                dir = d; legX = px; legY = py
            }
        }
        px = x; py = y
        legs.removeAll { t - $0.t > Self.window }
        guard legs.count >= Self.reversals, t >= cooldownUntil else { return false }
        let sh = legs.reduce(0) { $0 + $1.h }, sv = legs.reduce(0) { $0 + $1.v }
        guard sv * 2 < sh else { return false }
        cooldownUntil = t + Self.cooldown
        legs = []
        return true
    }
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
