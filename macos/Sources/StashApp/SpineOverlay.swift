import AppKit
import StashCore

/// Lodräta kapslar i gappet mellan remsa och scen: appnamn i fetstil, titel dämpad. En badge
/// ritas som en röd rund bricka över kapselns övre hörn, på sidan mot scenen.
/// Kapseln är precis så lång som texten och läses uppifrån och ner. Klick går igenom.
/// Kapseln ligger i vanlig fönsternivå, sorterad precis ovanför sitt eget fönster: det som
/// ligger över fönstret (utfälld ruta, scenfönster) ligger då över taggen också.
final class SpineOverlay {
    private var panels: [Int: NSPanel] = [:]

    func clear() {
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    func render(records: [Record], model: Model, badges: [String: String], zones: [String: Zones], settings s: Settings,
                windowIDs: [Int: CGWindowID], moving: Set<Int> = []) {
        // Taggar återanvänds: en tagg som inte ändrats rörs inte, annars blinkar och darrar den.
        var shown = Set<Int>()
        defer {
            for (id, p) in panels where !shown.contains(id) { p.orderOut(nil); panels[id] = nil }
        }
        for r in records {
            guard let z = zones[r.screen], z.compact else { continue }     // taggar bara på mindre skärmar
            let sf = z.screen
            let out = model.out(on: r.screen)
            if r.id == out?.id { continue }                          // den utfällda behöver ingen tagg
            if moving.contains(r.id) && panels[r.id] == nil { continue }   // ny tagg visas när rutan landat
            let covering = model.above(r).map { (y: $0.y, h: $0.h) }   // även den utfällda: taggarna står still
            var (len, y) = uncoveredRun(y: r.y, h: r.h, covering: covering)
            let y0 = max(y, sf.y), y1 = min(y + len, sf.maxY)
            len = y1 - y0; y = y0
            guard len >= 44 else { continue }

            let text = NSMutableAttributedString(string: r.app, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .bold),
                .foregroundColor: NSColor.white.withAlphaComponent(0.95)])
            if !r.title.isEmpty, r.title != r.app {
                text.append(NSAttributedString(string: "  " + r.title, attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.white.withAlphaComponent(0.6)]))
            }

            let padX = 10.0, padY = 3.0
            let maxText = len - 8 - 2 * padX
            let textW = min(text.size().width, maxText)
            let capLen = textW + 2 * padX

            let vis = min(z.visible(id: r.id), floor(r.w * z.narrowVisible))
            let pad = max(0, min(4, z.gutter - vis - s.spineWidth))   // tätt intill remsan
            let x = r.side == .left ? sf.x + vis + pad : sf.maxX - vis - pad - s.spineWidth

            // panelen växer med brickans överhäng uppåt och mot scenen; kapseln står still
            let badge = badges[r.app]
            let towardLeft = r.side == .right
            let over = badge.map { CapsuleView.badgeSize($0).width / 2 - 1 } ?? 0
            let frame = Rect(x: towardLeft ? x - over : x, y: y + 4 - over, w: s.spineWidth + over, h: capLen + over)
            let rect = Self.appKit(frame)
            let panel = panels[r.id] ?? makePanel(rect)
            if panel.frame != rect { panel.setFrame(rect, display: false) }
            let old = panel.contentView as? CapsuleView
            if old?.text != text || old?.badge != badge || old?.frame.size != rect.size {
                panel.contentView = CapsuleView(frame: NSRect(origin: .zero, size: rect.size), text: text, badge: badge,
                                                badgeLeft: towardLeft, thickness: s.spineWidth, padX: padX, padY: padY)
            }
            if let wid = windowIDs[r.id] { panel.order(.above, relativeTo: Int(wid)) } else { panel.orderFrontRegardless() }
            panels[r.id] = panel
            shown.insert(r.id)
        }
    }

    private static func appKit(_ r: Rect) -> NSRect {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.x, y: primaryH - (r.y + r.h), width: r.w, height: r.h)
    }

    private func makePanel(_ rect: NSRect) -> NSPanel {
        let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .normal
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        return p
    }
}

/// Ritar kapseln och texten roterad 90 grader (läses uppifrån och ner), och en eventuell badge.
final class CapsuleView: NSView {
    let text: NSAttributedString
    let badge: String?
    let badgeLeft: Bool
    let thickness: CGFloat, padX: CGFloat, padY: CGFloat
    init(frame: NSRect, text: NSAttributedString, badge: String?, badgeLeft: Bool,
         thickness: CGFloat, padX: CGFloat, padY: CGFloat) {
        self.text = text; self.badge = badge; self.badgeLeft = badgeLeft
        self.thickness = thickness; self.padX = padX; self.padY = padY
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let badgeFont = NSFont.systemFont(ofSize: 10, weight: .bold)

    /// Rund för en siffra, kapsel för fler.
    static func badgeSize(_ b: String) -> NSSize {
        let w = (b as NSString).size(withAttributes: [.font: badgeFont]).width
        return NSSize(width: max(16, ceil(w) + 8), height: 16)
    }

    override func draw(_ dirty: NSRect) {
        let over = badge.map { Self.badgeSize($0).width / 2 - 1 } ?? 0
        let cap = NSRect(x: badgeLeft ? over : 0, y: 0, width: thickness, height: bounds.height - over)
        let path = NSBezierPath(roundedRect: cap, xRadius: thickness / 2, yRadius: thickness / 2)
        NSColor(white: 0.11, alpha: 0.92).setFill()
        path.fill()
        // AppKit har y uppåt. Rotera 90 grader medurs runt kapselns övre vänstra hörn så texten
        // löper nedåt längs kapseln.
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.translateBy(x: cap.minX, y: cap.maxY)
        ctx.rotate(by: -.pi / 2)
        let textRect = NSRect(x: padX, y: padY, width: cap.height - 2 * padX, height: thickness - 2 * padY)
        let para = NSMutableParagraphStyle(); para.lineBreakMode = .byTruncatingTail
        let t = NSMutableAttributedString(attributedString: text)
        t.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: t.length))
        t.draw(in: textRect)
        ctx.restoreGState()

        guard let b = badge else { return }
        let sz = Self.badgeSize(b)
        let cx = badgeLeft ? cap.minX + 1 : cap.maxX - 1
        let r = NSRect(x: cx - sz.width / 2, y: cap.maxY - 1 - sz.height / 2, width: sz.width, height: sz.height)
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: r, xRadius: sz.height / 2, yRadius: sz.height / 2).fill()
        let label = NSAttributedString(string: b, attributes: [.font: Self.badgeFont, .foregroundColor: NSColor.white])
        let ls = label.size()
        label.draw(at: NSPoint(x: r.midX - ls.width / 2, y: r.midY - ls.height / 2))
    }
}
