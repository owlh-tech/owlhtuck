import AppKit

/// Vänsterklick globalt via CGEventTap: ⌘⌥+klick (swap), klick i Docken och fönsterdrag (bara tittar). Bara tappen kan äta upp klicket så att appen
/// under inte får det (en NSEvent-monitor kan bara titta).
final class MouseTap {
    private var tap: CFMachPort?
    private var swallowUp = false
    private var pendingDrag: CGPoint?       // senaste drag-punkten som inte hanterats än
    private let onSwapClick: () -> Bool
    private let onClick: (CGPoint) -> Void
    private let onDoubleClick: (CGPoint) -> Bool
    var onDown: (CGPoint) -> Void = { _ in }
    var onDrag: (CGPoint) -> Void = { _ in }
    var onUp: (CGPoint) -> Void = { _ in }
    var onCancel: () -> Void = {}            // tappen stängdes av: händelser kan ha tappats

    init(onSwapClick: @escaping () -> Bool, onClick: @escaping (CGPoint) -> Void,
         onDoubleClick: @escaping (CGPoint) -> Bool) {
        self.onSwapClick = onSwapClick; self.onClick = onClick; self.onDoubleClick = onDoubleClick
        let mask = CGEventMask(1 << CGEventType.leftMouseDown.rawValue) | CGEventMask(1 << CGEventType.leftMouseUp.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseDragged.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, user in
            let self_ = Unmanaged<MouseTap>.fromOpaque(user!).takeUnretainedValue()
            return self_.handle(type, event)
        }, userInfo: me)
        guard let tap else { NSLog("OwlhTuck: kunde inte skapa CGEventTap (Hjälpmedel-behörighet?)"); return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            pendingDrag = nil
            swallowUp = false       // släppet kan ha gått förbi; annars äts nästa klicks släpp
            DispatchQueue.main.async { [onCancel] in onCancel() }
        case .leftMouseDown:
            swallowUp = false       // ett nytt tryck: det förra släppet kommer inte
            let mods = event.flags.intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl])
            if mods == [.maskCommand, .maskAlternate], onSwapClick() { swallowUp = true; return nil }
            // vanligt klick: titta efter Dock-ikon efteråt, så tappen aldrig håller upp klicket
            let p = event.location
            let double = event.getIntegerValueField(.mouseEventClickState) == 2
            // dubbelklick på titelraden avgörs här, innan appen får det, så macOS aldrig zoomar
            if mods.isEmpty, double, onDoubleClick(p) { swallowUp = true; return nil }
            if mods.isEmpty, !double { DispatchQueue.main.async { [onClick] in onClick(p) } }
            DispatchQueue.main.async { [onDown] in onDown(p) }
        case .leftMouseDragged:
            // Slå ihop: hinner flera drag-händelser komma innan main tar dem räcker den senaste.
            guard !swallowUp else { break }
            let first = pendingDrag == nil
            pendingDrag = event.location
            if first {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let p = self.pendingDrag else { return }
                    self.pendingDrag = nil
                    self.onDrag(p)
                }
            }
        case .leftMouseUp:
            if swallowUp { swallowUp = false; return nil }
            let p = event.location
            pendingDrag = nil
            DispatchQueue.main.async { [onUp] in onUp(p) }
        default: break
        }
        return Unmanaged.passUnretained(event)
    }
}
