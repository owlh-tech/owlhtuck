import Foundation

/// Vad en stash gör just nu. Pekaren bestämmer, aldrig tangentbordsfokus.
public enum Pose: String, Codable {
    case rest, tucked, peek, held, landing
    public var isOut: Bool { self == .peek || self == .held }
}

/// Händelser från pekarsamplern, musen och fönstersystemet.
/// Riktade händelser (enter, press, release, landed) bär id; för alla andra records
/// läses de som ":other".
public enum Event: Equatable {
    case enter, leaveStage, leaveEdge, press, pressOut, release, stageFocused, landed, zonesChanged, fullscreenChanged
}

/// Övergångstabellen från specen, sektion 5.3. `targeted` säger om händelsen gällde just denna record.
public func transition(from pose: Pose, event: Event, targeted: Bool, clickHold: Bool = false) -> Pose? {
    switch (pose, event, targeted) {
    case (.rest, .enter, true):            return .peek
    case (.rest, .leaveStage, _):          return .tucked
    case (.rest, .stageFocused, _):        return .tucked
    case (.rest, .press, true):            return .held
    case (.rest, .fullscreenChanged, _):   return .tucked
    case (.rest, .landed, true):           return .landing

    case (.tucked, .enter, true):          return .peek
    case (.tucked, .press, true):          return .held
    case (.tucked, .landed, true):         return .landing

    case (.peek, .enter, false):           return .rest
    case (.peek, .leaveStage, _):          return .tucked
    case (.peek, .stageFocused, _):        return .tucked
    case (.peek, .press, true):            return .held
    case (.peek, .press, false):           return .rest
    case (.peek, .pressOut, _):            return .tucked
    case (.peek, .zonesChanged, _):        return .rest
    case (.peek, .fullscreenChanged, _):   return .tucked
    case (.peek, .landed, true):           return .landing

    case (.held, .release, true):          return clickHold ? nil : .peek
    case (.held, .press, false):           return .peek
    case (.held, .pressOut, _):            return .peek
    case (.held, .landed, true):           return .landing

    case (.landing, .enter, false):        return .rest
    case (.landing, .leaveEdge, _):        return .rest
    case (.landing, .leaveStage, _):       return .tucked
    case (.landing, .stageFocused, _):     return .tucked
    case (.landing, .press, true):         return .held
    case (.landing, .pressOut, _):         return .tucked
    case (.landing, .zonesChanged, _):     return .rest
    case (.landing, .fullscreenChanged, _): return .tucked
    default:                               return nil
    }
}

/// Dwell-filter för pekarsamplern: ett nytt läge måste hålla i `samples` samplingar innan det
/// rapporteras, och bara ändringar rapporteras. `reset()` tvingar omrapportering (när något
/// ändrades under pekaren utan att den rörde sig).
public struct Dwell<Key: Equatable> {
    public let samples: Int
    private var pending: Key?
    private var count = 0
    private var last: Key?
    public init(samples: Int) { self.samples = samples }
    public mutating func feed(_ key: Key) -> Key? {
        if key == pending { count += 1 } else { pending = key; count = 1 }
        guard count >= samples, key != last else { return nil }
        last = key
        return key
    }
    public mutating func reset() { last = nil }
}
