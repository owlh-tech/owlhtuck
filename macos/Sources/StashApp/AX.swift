import AppKit
import ApplicationServices
import StashCore

/// Privat men stabilt sedan 10.x (används av yabai, Rectangle m.fl.). Ger fönstrets CGWindowID,
/// som lever lika länge som fönstret och inte ändras med titeln.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ el: AXUIElement, _ id: inout CGWindowID) -> AXError

/// Tunn wrapper runt ett AXUIElement-fönster. Quartz-koordinater (origo uppe till vänster).
final class AXWindow: Hashable {
    let element: AXUIElement
    let pid: pid_t
    init(_ element: AXUIElement, pid: pid_t) { self.element = element; self.pid = pid }

    static func == (a: AXWindow, b: AXWindow) -> Bool { CFEqual(a.element, b.element) }
    func hash(into h: inout Hasher) { h.combine(CFHash(element)) }

    var app: NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }
    var appName: String { app?.localizedName ?? "?" }
    var bundleID: String? { app?.bundleIdentifier }

    private func attr<T>(_ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success else { return nil }
        return v as? T
    }
    var title: String { attr(kAXTitleAttribute) ?? "" }
    /// Fönstret är stängt. Andra fel (appen upptagen, skärmar som läggs om) är tillfälliga och räknas inte,
    /// utom när processen är borta: en avslutad app svarar inte alltid med "ogiltigt element".
    var isGone: Bool {
        var v: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &v) == .invalidUIElement { return true }
        return kill(pid, 0) == -1 && errno == ESRCH
    }
    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(element, &id) == .success && id != 0 ? id : nil
    }
    var subrole: String? { attr(kAXSubroleAttribute) }
    var role: String? { attr(kAXRoleAttribute) }
    var isMinimized: Bool { (attr(kAXMinimizedAttribute) as Bool?) ?? false }
    var isFullScreen: Bool { (attr("AXFullScreen") as Bool?) ?? false }

    var frame: Rect? {
        guard let pv: AXValue = attr(kAXPositionAttribute), let sv: AXValue = attr(kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv, .cgPoint, &p); AXValueGetValue(sv, .cgSize, &s)
        return Rect(x: p.x, y: p.y, w: s.width, h: s.height)
    }

    /// Sätter ramen och läser tillbaka vad fönstret faktiskt fick: appar vägrar storlekar.
    @discardableResult
    func place(_ r: Rect) -> Rect? {
        setFrame(r)
        return frame
    }

    @discardableResult
    func setFrame(_ r: Rect) -> Bool {
        var p = CGPoint(x: r.x, y: r.y), s = CGSize(width: r.w, height: r.h)
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else { return false }
        // Storlek först: annars kan macOS klippa positionen mot den gamla storleken.
        let a = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sv)
        let b = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, pv)
        let c = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sv)
        return a == .success && b == .success && c == .success
    }

    /// Går storleken att ändra, eller har fönstret en fast?
    var isResizable: Bool {
        var ok: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, kAXSizeAttribute as CFString, &ok) == .success && ok.boolValue
    }

    func setPosition(_ x: Double, _ y: Double) {
        var p = CGPoint(x: x, y: y)
        if let pv = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, pv) }
    }

    func setSize(_ w: Double, _ h: Double) {
        var s = CGSize(width: w, height: h)
        if let sv = AXValueCreate(.cgSize, &s) { AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, sv) }
    }

    /// Fokusera: AXRaise + aktivera appen. Det enda sättet att lyfta ett fönster över andra appar.
    func focus() {
        raise()
        app?.activate()
    }

    /// Lyft inom appen och gör till appens huvudfönster, utan att aktivera appen. Räcker när appen
    /// redan är aktiv; annars bestämmer det vilket fönster som kommer fram när den aktiveras.
    func raise() {
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
    }

    /// Är det här ett vanligt fönster, inte dialog, palett eller systemruta?
    /// Inställningsfönster (Outlooks "Regler", SwiftUI:s Settings). Vanliga standardfönster för AX,
    /// men de hör till stunden: de stashas inte, blir inte huvud och ska ligga över allt annat.
    /// Känns igen på AXIdentifier, som appen själv sätter.
    var isAuxiliary: Bool {
        guard let i = (attr("AXIdentifier") as String?)?.lowercased() else { return false }
        return i.contains("setting") || i.contains("preference")
    }

    /// Frågor som väntar på svar: dialoger (Finders "Ersätt?") och modala fönster.
    var isDialog: Bool {
        subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole || (attr(kAXModalAttribute) as Bool?) == true
    }

    /// Fönstret har en grön knapp som är avstängd: en fast liten ruta (Finders Visa info, Kalkylatorn),
    /// inte ett fönster att arbeta i. Saknas knappen helt (egen titelrad) går det inte att säga.
    var isFixedPanel: Bool {
        guard let b: AXUIElement = element(kAXZoomButtonAttribute) else { return false }
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(b, kAXEnabledAttribute as CFString, &v) == .success && (v as? Bool) == false
    }
    private func element(_ name: String) -> AXUIElement? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    func isEligible(minW: Double, minH: Double, ignoredApps: Set<String>) -> Bool {
        guard role == kAXWindowRole, subrole == kAXStandardWindowSubrole, !isAuxiliary, !isDialog else { return false }
        guard !isMinimized, !isFullScreen else { return false }
        guard !ignoredApps.contains(appName) else { return false }
        guard let f = frame, f.w >= minW, f.h >= minH else { return false }
        return true
    }
}

enum AX {
    static var trusted: Bool { AXIsProcessTrusted() }

    static func requestTrust() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
    }

    static func focusedWindow() -> AXWindow? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXFocusedWindowAttribute as CFString, &v) == .success, let el = v else { return nil }
        return AXWindow(el as! AXUIElement, pid: app.processIdentifier)
    }

    static func windows(of app: NSRunningApplication) -> [AXWindow] {
        let ax = AXUIElementCreateApplication(app.processIdentifier)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success,
              let arr = v as? [AXUIElement] else { return [] }
        return arr.map { AXWindow($0, pid: app.processIdentifier) }
    }

    /// Alla fönster i alla vanliga appar. Dyrt; anropa sparsamt.
    static func allWindows() -> [AXWindow] {
        NSWorkspace.shared.runningApplications
            // Appar utan Dock-ikon (Owlhnote) kan också ha vanliga fönster; isEligible sållar.
            .filter { $0.activationPolicy != .prohibited }
            .flatMap { windows(of: $0) }
    }

    /// Fönstren som syns just nu. Bara appar med ett synligt fönster frågas: en bakgrundsprocess som aldrig
    /// svarar (Outlooks webbinnehåll) kostar annars hela tidsgränsen, och musen står still så länge.
    static func visibleWindows() -> [AXWindow] {
        let onScreen = zOrder()
        let shown = Set(onScreen.map(\.id))
        return Set(onScreen.map(\.pid))
            .compactMap { NSRunningApplication(processIdentifier: $0) }
            .filter { $0.activationPolicy != .prohibited }
            .flatMap { windows(of: $0) }
            .filter { $0.windowID.map(shown.contains) == true }
    }

    /// Synliga vanliga fönster framifrån och bakåt: (fönster-id, pid, ram i Quartz-koordinater).
    static func zOrder() -> [(id: CGWindowID, pid: pid_t, frame: Rect)] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard (d[kCGWindowLayer as String] as? Int) == 0, let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let pid = d[kCGWindowOwnerPID as String] as? pid_t,
                  let b = d[kCGWindowBounds as String] as? [String: Double] else { return nil }
            return (id, pid, Rect(x: b["X"] ?? 0, y: b["Y"] ?? 0, w: b["Width"] ?? 0, h: b["Height"] ?? 0))
        }
    }

    /// Fönsterlistan framifrån och bakåt, alla nivåer. Dyr: den som frågar flera gånger om samma
    /// ögonblick (pekarsamplern) hämtar den en gång och skickar med den.
    static func windowList() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    /// Fönster som syns just nu: inte minimerade, inte i gömda appar, inte på andra skrivbord.
    static func onScreenWindowIDs() -> Set<CGWindowID> { Set(zOrder().map(\.id)) }

    /// Fönstrets nivå, om det syns: 0 för vanliga, 8 för modala dialoger, 3 för flytande paneler.
    static func layer(of id: CGWindowID) -> Int? {
        windowList().first { $0[kCGWindowNumber as String] as? CGWindowID == id }?[kCGWindowLayer as String] as? Int
    }

    /// Översta vanliga fönstret (nivå 0) under punkten. Våra egna hoppas över, liksom högre nivåer:
    /// Docken lägger tillfälligt ett osynligt helskärmsfönster på nivå 20 (när den gömda Docken
    /// visas, Mission Control), och det skulle annars täcka alla stashar.
    static func topWindow(at x: Double, _ y: Double, in list: [[String: Any]]? = nil) -> (id: CGWindowID, pid: pid_t)? {
        let list = list ?? windowList()
        let me = ProcessInfo.processInfo.processIdentifier
        for d in list {
            guard let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let owner = d[kCGWindowOwnerPID as String] as? pid_t,
                  let b = d[kCGWindowBounds as String] as? [String: Double] else { continue }
            if owner == me || (d[kCGWindowAlpha as String] as? Double ?? 1) == 0 { continue }
            guard (d[kCGWindowLayer as String] as? Int) == 0 else { continue }
            if Rect(x: b["X"] ?? 0, y: b["Y"] ?? 0, w: b["Width"] ?? 0, h: b["Height"] ?? 0).contains(x, y) { return (id, owner) }
        }
        return nil
    }

    /// macOS egna inmatningsrutor (Emojier och symboler, accenter, kinesiska och japanska förslag). De hör till
    /// appen man skriver i men ägs av egna processer.
    private static func isInputMethod(_ pid: pid_t) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.bundleURL?.path.hasPrefix("/System/Library/Input Methods/") == true
    }

    /// Syns en inmatningsruta, och är punkten i den? Små fönster räknas inte: rutans pil ligger kvar när den stängts.
    static func inputPanel(at x: Double, _ y: Double, in list: [[String: Any]]) -> (open: Bool, hit: Bool) {
        var open = false
        for d in list {
            guard let layer = d[kCGWindowLayer as String] as? Int, layer > 0,
                  (d[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let b = d[kCGWindowBounds as String] as? [String: Double],
                  let w = b["Width"], let h = b["Height"], w > 40, h > 40,
                  let owner = d[kCGWindowOwnerPID as String] as? pid_t, isInputMethod(owner) else { continue }
            open = true
            if Rect(x: b["X"] ?? 0, y: b["Y"] ?? 0, w: w, h: h).contains(x, y) { return (true, true) }
        }
        return (open, false)
    }

    /// Ligger en meny, popover eller panel över vanliga fönster under punkten? Räknas: alla
    /// fönster över nivå 0 som den aktiva appen äger, macOS inmatningsrutor, och alla popup-menyer (även menyradsextras).
    /// Dockens osynliga helskärmsfönster (nivå 20) räknas inte, se `topWindow`.
    static func popupAt(_ x: Double, _ y: Double, in list: [[String: Any]]? = nil) -> Bool {
        let list = list ?? windowList()
        let me = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        for d in list {
            guard let owner = d[kCGWindowOwnerPID as String] as? pid_t,
                  let b = d[kCGWindowBounds as String] as? [String: Double],
                  let layer = d[kCGWindowLayer as String] as? Int else { continue }
            if owner == me || (d[kCGWindowAlpha as String] as? Double ?? 1) == 0 { continue }
            guard Rect(x: b["X"] ?? 0, y: b["Y"] ?? 0, w: b["Width"] ?? 0, h: b["Height"] ?? 0).contains(x, y) else { continue }
            if layer == 0 { return false }
            if layer == menuLevel || (layer > 0 && (owner == front || isInputMethod(owner))) { return true }
        }
        return false
    }

    /// Hör punkten till appen `pid`, i ett fönster som ligger framför `ref`? Gäller alla nivåer:
    /// menyer, popovers, paneler och nya små fönster (Visa info) som appen öppnar från den utfällda rutan.
    /// Det översta fönstret under punkten avgör; våra egna och osynliga hoppas över.
    /// macOS inmatningsrutor räknas till appen: de skriver i den som har fokus, och det har den utfällda.
    static func pointerOnApp(_ pid: pid_t, inFrontOf ref: CGWindowID, at x: Double, _ y: Double,
                             in list: [[String: Any]]? = nil) -> Bool {
        let list = list ?? windowList()
        let me = ProcessInfo.processInfo.processIdentifier
        for d in list {
            guard let id = d[kCGWindowNumber as String] as? CGWindowID,
                  let owner = d[kCGWindowOwnerPID as String] as? pid_t,
                  let b = d[kCGWindowBounds as String] as? [String: Double] else { continue }
            if id == ref { return false }
            if owner == me || (d[kCGWindowAlpha as String] as? Double ?? 1) == 0 { continue }
            let f = Rect(x: b["X"] ?? 0, y: b["Y"] ?? 0, w: b["Width"] ?? 0, h: b["Height"] ?? 0)
            if f.contains(x, y) { return owner == pid || ((d[kCGWindowLayer as String] as? Int ?? 0) > 0 && isInputMethod(owner)) }
        }
        return false
    }

    /// Så länge en app får på sig att svara. Apples standard är 6 s, och allt körs på huvudtråden.
    private static let normalTimeout: Float = 1.0
    /// Frågor om vad som ligger under pekaren, ställda vid varje tryck: en app som hänger får inte hålla upp musen.
    private static let pointerTimeout: Float = 0.05

    /// Tidsgräns satt på det systemomfattande elementet gäller alla AX-anrop i hela appen.
    static func useNormalTimeout() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), normalTimeout) }

    /// Kör `body` med den korta tidsgränsen och återställer sedan den vanliga. Utan återställningen
    /// får varje senare anrop i appen 50 ms, och tröga appars fönster verkar försvinna.
    private static func pointerQuery<T>(_ body: (AXUIElement) -> T) -> T {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, pointerTimeout)
        defer { useNormalTimeout() }
        return body(sys)
    }

    /// Fönstret under punkten, vilket element man än träffar i det. Frågan får högst 50 ms.
    static func windowAt(_ p: CGPoint) -> AXWindow? {
        pointerQuery { sys in
            var el: AXUIElement?
            guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el) == .success, let el else { return nil }
            var pid: pid_t = 0
            AXUIElementGetPid(el, &pid)
            var roleV: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleV)
            if roleV as? String == kAXWindowRole { return AXWindow(el, pid: pid) }
            return windowOf(el).map { AXWindow($0, pid: pid) }
        }
    }

    /// Fönstret elementet hör till. Teams (en webbvy) svarar på kAXWindow med ett fönsterobjekt som
    /// inte går att fråga något (ogiltigt element): då går vi uppåt i trädet till fönstret i stället.
    private static func windowOf(_ el: AXUIElement) -> AXUIElement? {
        func isWindow(_ e: AXUIElement) -> Bool {
            var r: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &r) == .success && r as? String == kAXWindowRole
        }
        var win: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXWindowAttribute as CFString, &win) == .success, let win,
           isWindow(win as! AXUIElement) { return (win as! AXUIElement) }
        var cur = el
        for _ in 0..<60 {
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(cur, kAXParentAttribute as CFString, &parent) == .success, let parent else { return nil }
            cur = parent as! AXUIElement
            if isWindow(cur) { return cur }
        }
        return nil
    }

    /// Fönstret vars titelrad (eller tomma flik-/verktygsrad) ligger under punkten, annars nil.
    /// Räknas: översta 52 px av fönstret utom de 6 px närmast kanten (där ändrar man storlek), och elementet där är inget man dubbelklickar i för
    /// att göra något annat (knapp, flik, text i en webbsida). Varje fråga får högst 50 ms.
    static func titleBarWindow(at p: CGPoint) -> AXWindow? {
        pointerQuery { sys in
            var el: AXUIElement?
            guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el) == .success, let el else { return nil }
            var pid: pid_t = 0
            AXUIElementGetPid(el, &pid)
            var roleV: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &roleV)
            let role = roleV as? String ?? ""
            let chrome: Set<String> = [kAXWindowRole, kAXToolbarRole, kAXGroupRole, kAXTabGroupRole, kAXStaticTextRole,
                                       kAXImageRole, kAXUnknownRole, "AXTitlebar"]
            guard chrome.contains(role) else { return nil }
            let w: AXWindow
            if role == kAXWindowRole { w = AXWindow(el, pid: pid) }
            else {
                guard let win = windowOf(el) else { return nil }
                w = AXWindow(win, pid: pid)
            }
            guard let f = w.frame, p.y >= f.y, p.y - f.y < 52 else { return nil }
            // Kanten och hörnen är till för att ändra storlek, inte för att flytta.
            let grip = 6.0
            guard p.y - f.y >= grip, p.x - f.x >= grip, f.maxX - p.x >= grip else { return nil }
            // Titeltexten och ikonen i en vanlig titelrad räknas, men inte innehåll i en webbsida
            // (Slack, VS Code, webbläsare): där markerar man ord med dubbelklick.
            if role == kAXStaticTextRole || role == kAXImageRole, isInWebContent(el) { return nil }
            return w
        }
    }

    /// Ligger elementet i en webbsida? Kan det inte avgöras räknas det som ja: då går klicket till appen.
    private static func isInWebContent(_ el: AXUIElement) -> Bool {
        var cur = el
        for _ in 0..<40 {
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(cur, kAXParentAttribute as CFString, &parent) == .success, let parent else { return true }
            cur = parent as! AXUIElement
            var role: CFTypeRef?
            AXUIElementCopyAttributeValue(cur, kAXRoleAttribute as CFString, &role)
            if role as? String == "AXWebArea" { return true }
            if role as? String == kAXWindowRole { return false }
        }
        return true
    }

    /// Bundle-id för appikonen i Docken under punkten (Quartz-koordinater), annars nil.
    static func dockApp(at p: CGPoint) -> String? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let dockPid = dock.processIdentifier
        // Frågan går till appen under punkten; en app som hänger får inte hålla upp oss.
        return pointerQuery { sys in
            var el: AXUIElement?
            guard AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el) == .success,
                  let el else { return nil }
            var pid: pid_t = 0
            AXUIElementGetPid(el, &pid)
            guard pid == dockPid else { return nil }
            var sub: CFTypeRef?, url: CFTypeRef?
            AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub)
            guard (sub as? String) == "AXApplicationDockItem" else { return nil }
            AXUIElementCopyAttributeValue(el, kAXURLAttribute as CFString, &url)
            return (url as? URL).flatMap { Bundle(url: $0)?.bundleIdentifier }
        }
    }

    /// Miniatyren under punkten i Mission Control: titel och ram. Docken visar varje fönster som en
    /// AXButton i gruppen "mc.windows". Träffsökning på punkten går igenom till fönstret under,
    /// så knapparna letas upp i trädet. Titeln kan vara förkortad med "…" i mitten.
    static func missionControlThumb(at x: Double, _ y: Double) -> (title: String, frame: Rect)? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.05)
        func attr<T>(_ e: AXUIElement, _ n: String) -> T? {
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v as? T : nil
        }
        func search(_ e: AXUIElement, depth: Int) -> (String, Rect)? {
            let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) ?? []
            if (attr(e, "AXIdentifier") as String?) == "mc.windows" {
                for b in kids {
                    guard let pv: AXValue = attr(b, kAXPositionAttribute), let sv: AXValue = attr(b, kAXSizeAttribute) else { continue }
                    var p = CGPoint.zero, s = CGSize.zero
                    AXValueGetValue(pv, .cgPoint, &p); AXValueGetValue(sv, .cgSize, &s)
                    let f = Rect(x: p.x, y: p.y, w: s.width, h: s.height)
                    if f.contains(x, y) { return ((attr(b, kAXTitleAttribute) as String?) ?? "", f) }
                }
                return nil
            }
            guard depth < 4 else { return nil }
            for k in kids { if let hit = search(k, depth: depth + 1) { return hit } }
            return nil
        }
        return search(app, depth: 0).map { (title: $0.0, frame: $0.1) }
    }

    /// Dock-badgar: Dockens AXList har en AXStatusLabel per ikon med badge-texten.
    static func dockBadges() -> [String: String] {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return [:] }
        let ax = AXUIElementCreateApplication(dock.processIdentifier)
        var out: [String: String] = [:]
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, kAXChildrenAttribute as CFString, &v) == .success,
              let lists = v as? [AXUIElement] else { return [:] }
        for list in lists {
            var c: CFTypeRef?
            guard AXUIElementCopyAttributeValue(list, kAXChildrenAttribute as CFString, &c) == .success,
                  let items = c as? [AXUIElement] else { continue }
            for it in items {
                var t: CFTypeRef?, b: CFTypeRef?
                AXUIElementCopyAttributeValue(it, kAXTitleAttribute as CFString, &t)
                AXUIElementCopyAttributeValue(it, "AXStatusLabel" as CFString, &b)
                if let title = t as? String, let badge = b as? String, !badge.isEmpty { out[title] = badge }
            }
        }
        return out
    }
}

/// Skärmar i Quartz-koordinater (AppKit har origo nere till vänster; AX uppe till vänster).
enum Screen {
    static func quartz(_ f: NSRect) -> Rect {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        return Rect(x: f.origin.x, y: primaryH - (f.origin.y + f.height), w: f.width, h: f.height)
    }

    /// Tillbaka till AppKits koordinater, för våra egna paneler.
    static func appKit(_ r: Rect) -> NSRect {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.x, y: primaryH - (r.y + r.h), width: r.w, height: r.h)
    }

    /// Stabilt id per skärm (display UUID om tillgängligt, annars NSScreen-hash).
    static func id(of s: NSScreen) -> String {
        if let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
           let uuid = CGDisplayCreateUUIDFromDisplayID(n.uint32Value)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return String(s.hash)
    }

    /// Alla skärmar: id, synlig ram (minus menyrad och Dock) och hela ramen i Quartz-koordinater.
    static func all() -> [(id: String, frame: Rect, full: Rect)] {
        NSScreen.screens.map { (id(of: $0), quartz($0.visibleFrame), quartz($0.frame)) }
    }

    /// Skärmen pekaren är på, menyrad och Dock inräknade.
    static func at(_ p: CGPoint) -> (id: String, frame: Rect, full: Rect)? {
        all().first { $0.full.contains(p.x, p.y) }
    }

    /// Alla skärmar för inställningarna: id, namn och hela ramen (Quartz), i macOS ordning.
    static func displays() -> [(id: String, name: String, frame: Rect)] {
        NSScreen.screens.map { (id(of: $0), $0.localizedName, quartz($0.frame)) }
    }

    /// Ligger punkten i någon skärms menyrad (mellan skärmens överkant och den synliga ramen)?
    static func inMenuBar(_ x: Double, _ y: Double) -> Bool {
        NSScreen.screens.contains { s in
            let full = quartz(s.frame), vis = quartz(s.visibleFrame)
            return x >= full.x && x < full.x + full.w && y >= full.y && y < vis.y
        }
    }

    static func mousePosition() -> (Double, Double) {
        guard let primary = NSScreen.screens.first else { return (0, 0) }
        let p = NSEvent.mouseLocation
        return (p.x, primary.frame.height - p.y)
    }

    /// Skärm-id för den skärm som innehåller mitten av ramen.
    static func idContaining(_ r: Rect) -> String? {
        let cx = r.x + r.w / 2, cy = r.y + r.h / 2
        return all().first { $0.frame.contains(cx, cy) }?.id
    }

    /// Skärmen med störst del av ramen, annars den vars mitt ligger närmast. Ett fönster som
    /// ligger kvar i en ränna hänger mest utanför skärmen, och då ligger dess mitt utanför alla.
    static func idNearest(_ r: Rect) -> String? {
        func overlap(_ f: Rect) -> Double {
            max(0, min(r.maxX, f.maxX) - max(r.x, f.x)) * max(0, min(r.maxY, f.maxY) - max(r.y, f.y))
        }
        func distance(_ f: Rect) -> Double { hypot(r.x + r.w / 2 - (f.x + f.w / 2), r.midY - f.midY) }
        let s = all()
        if let best = s.max(by: { overlap($0.frame) < overlap($1.frame) }), overlap(best.frame) > 0 { return best.id }
        return s.min { distance($0.frame) < distance($1.frame) }?.id
    }
}

/// Säger till när den aktiva appen byter fokuserat fönster. macOS skickar ingen appaktivering när
/// man byter mellan fönster i samma app (Mission Control, ⌘`), så det kräver en AX-observatör.
final class FocusWatcher {
    private var observer: AXObserver?
    private var pid: pid_t = 0
    var onChange: () -> Void = {}

    /// Lyssna på appen `pid` i stället för den förra.
    func watch(_ pid: pid_t) {
        guard pid != self.pid else { return }
        stop()
        var obs: AXObserver?
        guard AXObserverCreate(pid, { _, _, _, refcon in
            Unmanaged<FocusWatcher>.fromOpaque(refcon!).takeUnretainedValue().onChange()
        }, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        // En app som just startat svarar inte alltid än. Då minns vi inte dess pid, så att nästa
        // aktivering försöker igen i stället för att tro att den redan bevakas.
        guard AXObserverAddNotification(obs, app, kAXFocusedWindowChangedNotification as CFString,
                                        Unmanaged.passUnretained(self).toOpaque()) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        self.pid = pid
    }

    private func stop() {
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        observer = nil; pid = 0
    }
}

/// Följer Mission Control via Dockens egna notiser: AXExposeShowAllWindows när det öppnas,
/// AXExposeExit när det stängt klart (efter stängningsanimationen). Dockens fönster duger inte
/// som tecken: Docken visar samma sorts helskärmsfönster när den gömda Docken fälls fram.
/// Docken kan startas om, så observatören byggs om när Dockens pid ändrats.
final class MissionControlWatcher {
    private var observer: AXObserver?
    private var pid: pid_t = 0
    private(set) var isOpen = false
    var onExit: () -> Void = {}

    fileprivate func note(_ name: String) {
        if name == "AXExposeShowAllWindows" { isOpen = true }
        if name == "AXExposeExit" { isOpen = false; onExit() }
    }

    func watch() {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              dock.processIdentifier != pid else { return }
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        observer = nil
        pid = 0
        // Ny Dock: den gamla hann kanske aldrig säga att Mission Control stängde. Utan det här låg
        // `isOpen` kvar för alltid, och varje klick räknades som ett val i Mission Control.
        isOpen = false
        let dockPid = dock.processIdentifier
        var obs: AXObserver?
        guard AXObserverCreate(dockPid, { _, _, name, refcon in
            Unmanaged<MissionControlWatcher>.fromOpaque(refcon!).takeUnretainedValue().note(name as String)
        }, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(dockPid)
        // Docken som just startat om svarar inte alltid än: pid sätts först när båda notiserna tagits
        // emot, så att nästa klick försöker igen.
        for n in ["AXExposeShowAllWindows", "AXExposeExit"] {
            guard AXObserverAddNotification(obs, app, n as CFString, Unmanaged.passUnretained(self).toOpaque()) == .success
            else { return }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        pid = dockPid
    }
}

/// Säger till när en bevakad app skapar ett fönster eller byter titel på ett. För sparade stashar
/// vars fönster inte fanns vid start: appen startar efter OwlhTuck (inloggning) eller återställer
/// sina fönster sent, och titeln kan sättas först efter att fönstret skapats. En observatör per app.
final class NewWindowWatcher {
    private var observers: [pid_t: AXObserver] = [:]
    var onChange: () -> Void = {}

    func watch(_ pid: pid_t) {
        guard observers[pid] == nil else { return }
        var obs: AXObserver?
        guard AXObserverCreate(pid, { _, _, _, refcon in
            Unmanaged<NewWindowWatcher>.fromOpaque(refcon!).takeUnretainedValue().onChange()
        }, &obs) == .success, let obs else { return }
        let app = AXUIElementCreateApplication(pid)
        for n in [kAXWindowCreatedNotification, kAXTitleChangedNotification] {
            AXObserverAddNotification(obs, app, n as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observers[pid] = obs
    }

    func stopAll() {
        for o in observers.values { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        observers = [:]
    }
}

/// Säger till när någon app öppnar ett fönster, och vilket. En observatör per app.
final class OpenWatcher {
    private var observers: [pid_t: AXObserver] = [:]
    var onOpen: (AXWindow) -> Void = { _ in }

    /// True om appen började bevakas nu. En app som just startat svarar inte alltid än: då minns vi den
    /// inte, och nästa aktivering försöker igen.
    func watch(_ pid: pid_t) -> Bool {
        guard observers[pid] == nil, pid != getpid() else { return false }
        var obs: AXObserver?
        guard AXObserverCreate(pid, { _, el, _, refcon in
            var pid: pid_t = 0
            AXUIElementGetPid(el, &pid)
            Unmanaged<OpenWatcher>.fromOpaque(refcon!).takeUnretainedValue().onOpen(AXWindow(el, pid: pid))
        }, &obs) == .success, let obs,
              AXObserverAddNotification(obs, AXUIElementCreateApplication(pid), kAXWindowCreatedNotification as CFString,
                                        Unmanaged.passUnretained(self).toOpaque()) == .success else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observers[pid] = obs
        return true
    }

    func forget(_ pid: pid_t) {
        if let o = observers.removeValue(forKey: pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
        }
    }
}

/// Säger till när ett bevakat fönster stängs eller minimeras. Annars märks det först nästa gång
/// något läggs om, och taggen står kvar utan fönster. En observatör per app.
final class WindowWatcher {
    private var observers: [pid_t: AXObserver] = [:]
    private var watched = Set<AXWindow>()
    private let notifications: [String]
    var onChange: () -> Void = {}
    var onTitle: () -> Void = {}
    /// Om satt: anropas med fönstret notisen gällde, i stället för `onChange`.
    var onWindow: ((AXWindow) -> Void)?

    /// Stashade fönster: stängs, minimeras, byter titel.
    static let stashes = [kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXTitleChangedNotification]
    /// Fönster som minimerats som stash: tas upp igen, eller stängs i Docken.
    static let minimized = [kAXUIElementDestroyedNotification, kAXWindowDeminiaturizedNotification]
    /// Huvudfönster: flyttas, ändrar storlek, stängs, minimeras (ett tilat lämnar sin ruta).
    static let mains = [kAXUIElementDestroyedNotification, kAXMovedNotification, kAXResizedNotification,
                        kAXWindowMiniaturizedNotification]

    /// Stashar strax efter att skärmarna ändrats: macOS flyttar fönster själv en stund.
    static let moved = [kAXMovedNotification]

    init(_ notifications: [String]) { self.notifications = notifications }

    func watch(_ w: AXWindow) {
        guard !watched.contains(w) else { return }
        if observers[w.pid] == nil {
            var obs: AXObserver?
            guard AXObserverCreate(w.pid, { _, el, note, refcon in
                let me = Unmanaged<WindowWatcher>.fromOpaque(refcon!).takeUnretainedValue()
                if (note as String) == kAXTitleChangedNotification { me.onTitle(); return }
                if let f = me.onWindow {
                    var pid: pid_t = 0
                    AXUIElementGetPid(el, &pid)
                    f(AXWindow(el, pid: pid))
                } else { me.onChange() }
            }, &obs) == .success, let obs else { return }
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
            observers[w.pid] = obs
        }
        guard let obs = observers[w.pid] else { return }
        for n in notifications {
            AXObserverAddNotification(obs, w.element, n as CFString, Unmanaged.passUnretained(self).toOpaque())
        }
        watched.insert(w)
    }

    /// Glöm stängda fönster och avslutade appar.
    func prune(keeping live: Set<AXWindow>) {
        watched = watched.intersection(live)
        let pids = Set(watched.map(\.pid))
        for (pid, o) in observers where !pids.contains(pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
            observers[pid] = nil
        }
    }
}
