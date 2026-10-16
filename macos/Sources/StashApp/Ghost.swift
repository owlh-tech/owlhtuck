import AppKit
import StashCore

/// Skuggrutan under ett drag: visar var fönstret hamnar om man släpper nu.
/// Tonar in snabbt, glider när målet byts (ränna, scen) och tonar ut. Följer den pekaren
/// (ut på scenen) sätts ramen direkt: en ny animation per drag-händelse släpar efter. Klick går igenom.
final class Ghost {
    private var panel: NSPanel?
    private var shown = false

    func show(_ r: Rect, glide: Bool) {
        let rect = Self.appKit(r)
        let p = panel ?? make()
        if !shown {
            shown = true
            p.setFrame(rect, display: true)
            p.alphaValue = 0
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.12; p.animator().alphaValue = 1 }
        } else if p.frame != rect {
            // längd 0 via animator ersätter en pågående glidning i stället för att slåss med den
            NSAnimationContext.runAnimationGroup { c in c.duration = glide ? 0.1 : 0; p.animator().setFrame(rect, display: true) }
        }
    }

    func hide() {
        guard shown, let p = panel else { return }
        shown = false
        NSAnimationContext.runAnimationGroup({ c in c.duration = 0.12; p.animator().alphaValue = 0 },
                                            completionHandler: { [weak self] in if self?.shown == false { p.orderOut(nil) } })
    }

    private func make() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = NSView()
        v.wantsLayer = true
        // Svagt grå: syns på både ljus och mörk bakgrund utan att ta över.
        v.layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.16).cgColor
        v.layer?.borderColor = NSColor(white: 0.85, alpha: 0.35).cgColor
        v.layer?.borderWidth = 1
        v.layer?.cornerRadius = 10
        v.autoresizingMask = [.width, .height]
        p.contentView = v
        panel = p
        return p
    }

    private static func appKit(_ r: Rect) -> NSRect {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.x, y: primaryH - (r.y + r.h), width: r.w, height: r.h)
    }
}
