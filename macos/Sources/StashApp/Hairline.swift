import AppKit
import StashCore

/// Den tunna linjen runt scenen (`hairline`). Ligger ovanför skrivbordets ikoner men under alla fönster,
/// så den aldrig går över något man arbetar i. Klick går igenom.
final class Hairline {
    private var panels: [String: NSPanel] = [:]

    func render(_ zones: [String: Zones]) {
        for (id, p) in panels where zones[id]?.hairline == nil { p.orderOut(nil); panels[id] = nil }
        for (id, z) in zones {
            guard let line = z.hairline else { continue }
            let rect = Screen.appKit(line)
            if let p = panels[id] {
                if p.frame != rect { p.setFrame(rect, display: true) }
                continue
            }
            let p = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let v = NSView()
            v.wantsLayer = true
            v.layer?.borderColor = NSColor(white: 0.85, alpha: 0.45).cgColor
            v.layer?.borderWidth = 1
            v.layer?.cornerRadius = 12
            p.contentView = v
            p.orderFrontRegardless()
            panels[id] = p
        }
    }
}
