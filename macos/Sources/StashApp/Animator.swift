import AppKit
import StashCore

/// Mjuk flytt av stashade fönster: positionen sätts bild för bild med ease-out.
/// Accessibility saknar animation, så det här är enda sättet. Klockan går bara medan något rör sig.
/// Ägs av StashController; storlek sätts aldrig här (den sätts direkt och läses tillbaka av ägaren).
/// Storlek bild för bild hackar: tunga appar (Outlook) hinner bara lägga om var 40:e ms.
final class Animator {
    private struct Anim { let w: AXWindow; let from: Rect; let to: Rect; let start: CFTimeInterval; let done: () -> Void }
    private var anims: [Int: Anim] = [:]
    private var at: [Int: Rect] = [:]          // senast satta position per fönster under animation
    private var clock: Timer?
    var duration: Double

    init(duration: Double) { self.duration = duration }

    /// Målet för en pågående animation, om någon.
    func target(_ id: Int) -> Rect? { anims[id]?.to }
    var moving: Set<Int> { Set(anims.keys) }

    func move(_ id: Int, _ w: AXWindow, from: Rect, to: Rect, done: @escaping () -> Void) {
        let start = at[id] ?? from        // avbruten mitt i: fortsätt därifrån den är
        // Animationstid 0, eller redan på plats (bara storleken ändrades): sätt direkt. Annars
        // skickas samma position till appen 120 gånger i sekunden utan att något rör sig.
        guard duration > 0, abs(start.x - to.x) >= 1 || abs(start.y - to.y) >= 1 else {
            anims[id] = nil; at[id] = nil
            w.setPosition(to.x, to.y)
            done()
            return
        }
        anims[id] = Anim(w: w, from: start, to: to, start: CACurrentMediaTime(), done: done)
        guard clock == nil else { return }
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        clock = t
    }

    /// Någon annan sätter ramen direkt (avstash, swap): sluta flytta fönstret.
    func cancel(_ id: Int) { anims[id] = nil; at[id] = nil }

    private func tick() {
        let now = CACurrentMediaTime()
        // Färdiga körs efter loopen: en `done` som startar en ny flytt för ett annat fönster
        // får inte bli raderad av en gammal kopia av det fönstrets animation längre fram i loopen.
        var finished: [() -> Void] = []
        for (id, a) in anims {
            let t = min((now - a.start) / duration, 1)
            let e = 1 - pow(1 - t, 3)
            let p = Rect(x: (a.from.x + (a.to.x - a.from.x) * e).rounded(), y: (a.from.y + (a.to.y - a.from.y) * e).rounded(),
                         w: a.to.w, h: a.to.h)
            a.w.setPosition(p.x, p.y)
            at[id] = p
            if t >= 1 { anims[id] = nil; at[id] = nil; finished.append(a.done) }
        }
        finished.forEach { $0() }
        if anims.isEmpty { clock?.invalidate(); clock = nil }
    }
}
