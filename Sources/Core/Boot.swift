import AppKit
import QuartzCore

/// The startup intro. Agy pops in wearing a hard hat, walks along *your* layout and hammers
/// each widget into place (scaffold outline → pop-in with sparks), a glow sweeps the finished bar,
/// then he tosses the hat and jumps into his seat in the Claude widget. If your layout has no
/// Claude widget, he tips his hat and walks off the edge instead. ~5–6 s; tap to skip.
final class BootWidget: Widget {
    struct Slot { let rect: NSRect; let image: NSImage; let isHome: Bool; let homeX: CGFloat }
    private enum Step { case pop, walk(from: CGFloat, to: CGFloat), hammer(slot: Int), glow, plop(from: CGFloat, to: CGFloat), leave(from: CGFloat) }
    private struct Segment { let t0: Double; let t1: Double; let step: Step }

    static var greeting: String?
    static func currentGreeting(now: Date = Date()) -> String {
        let h = Calendar.current.component(.hour, from: now)
        if (5..<12).contains(h) { return L10n.t("boot.morning") }
        if (12..<18).contains(h) { return L10n.t("boot.afternoon") }
        return L10n.t("boot.evening")
    }
    private(set) var total = 5.5
    /// Moments the hammer lands / the glow starts / Agy lands (for syncing sound in the promo video).
    private(set) var impacts: [Double] = []
    private(set) var glowAt = 0.0
    private(set) var landAt = 0.0
    private var slots: [Slot] = []
    private var segments: [Segment] = []
    private var built: [Int: Double] = [:]          // slot → time it finished
    private let agy = Agy()
    private var start = 0.0
    private var timer: Timer?
    var onFinish: (() -> Void)?

    static let p: CGFloat = 2.5
    static let walkY: CGFloat = 5          // a little lower than normal so the hard hat fits
    static let homeY: CGFloat = 2.5        // where Agy sits inside the Claude widget

    /// Snapshot the page's widgets (live data) at the positions the Touch Bar will put them, and plan the build.
    static func make(page: PageConfig, width: CGFloat, env: Env) -> BootWidget {
        let w = BootWidget(config: WidgetConfig(type: "boot", options: ["width": width]), env: env)
        var placed: [(Widget?, CGFloat)] = []
        for item in page.items {
            if item.type == "spacer", item.number("width") == nil { placed.append((nil, 0)); continue }
            guard let v = Registry.make(item, env: env) else { continue }
            placed.append((v, v.fixedWidth))
        }
        let gap: CGFloat = 8
        let used = placed.reduce(0) { $0 + $1.1 } + gap * CGFloat(max(0, placed.count - 1))
        let flexCount = placed.filter { $0.0 == nil }.count
        let flex = flexCount > 0 ? max(0, (width - used) / CGFloat(flexCount)) : 0
        var x: CGFloat = 0
        var foundHome = false
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        for (v, vw) in placed {
            guard let v else { x += flex + gap; continue }
            v.translatesAutoresizingMaskIntoConstraints = true
            v.frame = NSRect(x: 0, y: 0, width: vw, height: 30)
            holder.addSubview(v)
            v.update(); v.animate(frame: 1)
            let isAgySeat = v is AntigravityWidget || v is AgyWidget
            // Agy is the one building — his seat stays empty until he jumps into it
            if isAgySeat { v.subviews.forEach { $0.isHidden = true } }
            v.subviews.forEach { $0.needsDisplay = true }
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(vw * 2), pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = NSSize(width: vw, height: 30)
            v.cacheDisplay(in: v.bounds, to: rep)
            let img = NSImage(size: rep.size)
            img.addRepresentation(rep)
            // where Agy's sprite sits inside his seat (must match AgyView's layout exactly)
            let seatX: CGFloat = v is AntigravityWidget ? 1 + ((50 - 19 * p) / 2 * 2).rounded() / 2
                                                   : ((vw - 19 * p) / 2 * 2).rounded() / 2
            let home = isAgySeat && !foundHome
            if home { foundHome = true }
            w.slots.append(Slot(rect: NSRect(x: x, y: 0, width: vw, height: 30), image: img, isHome: home, homeX: x + seatX))
            v.removeFromSuperview()
            x += vw + gap
        }
        w.plan(width: width)
        return w
    }

    /// Lay out the choreography. Time per widget shrinks when there are many, so it always stays snappy.
    private var startX: CGFloat = 4

    private func plan(width: CGFloat) {
        var t = 0.0
        // He starts at the far right and works his way left, building his own seat last,
        // so the finish is a short hop home instead of a run across the whole bar.
        startX = width - 52
        var pos = startX
        segments.append(Segment(t0: 0, t1: 1.4, step: .pop)); t = 1.4
        let hammerTime = min(0.3, 2.6 / Double(max(1, slots.count)))
        let speed: CGFloat = 900
        let homeIndex = slots.firstIndex { $0.isHome }
        var order = slots.indices.filter { $0 != homeIndex }.sorted { slots[$0].rect.minX > slots[$1].rect.minX }
        if let h = homeIndex { order.append(h) }
        for i in order {
            let s = slots[i]
            let target = max(4, min(width - 52, s.rect.midX - 47))   // stand so the hammer lands mid-widget
            let walk = Double(abs(target - pos) / speed)
            if walk > 0.02 { segments.append(Segment(t0: t, t1: t + walk, step: .walk(from: pos, to: target))); t += walk }
            pos = target
            segments.append(Segment(t0: t, t1: t + hammerTime, step: .hammer(slot: i)))
            impacts += [t + hammerTime / 2 * 0.55, t + hammerTime / 2 * 1.55]
            t += hammerTime
            built[i] = t
        }
        glowAt = t
        segments.append(Segment(t0: t, t1: t + 0.6, step: .glow)); t += 0.6
        if let home = slots.first(where: { $0.isHome }) {
            segments.append(Segment(t0: t, t1: t + 0.75, step: .plop(from: pos, to: home.homeX))); t += 0.75
            landAt = t - 0.11
        } else {
            segments.append(Segment(t0: t, t1: t + 0.9, step: .leave(from: pos))); t += 0.9
        }
        total = t + 0.15
    }

    func run() {
        start = Clock.t()
        timer?.invalidate()
        let tm = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.needsDisplay = true
            if Clock.t() - self.start >= self.total {
                self.timer?.invalidate()
                self.onFinish?()
            }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    override func tapped(at p: NSPoint) { timer?.invalidate(); onFinish?() }   // tap to skip

    /// Elapsed time; previews drive it through the demo clock.
    var elapsed: Double { Clock.isDemo ? Clock.t() : Clock.t() - start }

    private func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c < 0.5 ? 2 * c * c : 1 - pow(-2 * c + 2, 2) / 2 }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let e = elapsed
        let p = Self.p
        let seg = segments.last { $0.t0 <= e } ?? segments[0]
        let k = min(1, max(0, (e - seg.t0) / max(0.001, seg.t1 - seg.t0)))

        // --- widgets: scaffold, then pop in ---
        for (i, s) in slots.enumerated() {
            guard let done = built[i] else { continue }
            let hammerStart = segments.first { if case .hammer(let j) = $0.step { return j == i }; return false }?.t0 ?? done
            if e < hammerStart { continue }
            let firstHit = hammerStart + (done - hammerStart) * 0.4
            if e < done {
                if e >= firstHit {   // dashed scaffold outline
                    let path = NSBezierPath(roundedRect: s.rect.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
                    path.setLineDash([3, 2.5], count: 2, phase: CGFloat(e * 20))
                    path.lineWidth = 1.2
                    Theme.accent.withAlphaComponent(0.8).setStroke()
                    path.stroke()
                }
                continue
            }
            let a = CGFloat(min(1, (e - done) / 0.18))
            let scale = 0.86 + 0.14 * (1 - pow(1 - a, 3))
            let r = NSRect(x: s.rect.midX - s.rect.width * scale / 2, y: 15 - 15 * scale, width: s.rect.width * scale, height: 30 * scale)
            s.image.draw(in: r, from: .zero, operation: .sourceOver, fraction: a, respectFlipped: true, hints: nil)
            if e - done < 0.35 { sparks(ctx, at: NSPoint(x: s.rect.midX, y: 15), age: e - done, spread: min(40, s.rect.width / 2)) }
        }

        // --- the finishing glow ---
        if case .glow = seg.step {
            let x = -120 + (bounds.width + 240) * CGFloat(ease(k))
            ctx.saveGState()
            ctx.setBlendMode(.plusLighter)
            NSGradient(colors: [NSColor(white: 1, alpha: 0), Theme.accent.withAlphaComponent(0.45), NSColor(white: 1, alpha: 0.35),
                                Theme.accent.withAlphaComponent(0.45), NSColor(white: 1, alpha: 0)])?
                .draw(in: NSRect(x: x - 90, y: 0, width: 180, height: 30), angle: 0)
            ctx.restoreGState()
        }

        // --- Agy ---
        agy.hardHat = true
        agy.hammer = 0
        agy.lookOverride = nil
        var origin = CGPoint(x: 4, y: Self.walkY)
        var alpha: CGFloat = 1
        var hatOff: (CGPoint, CGFloat)?
        switch seg.step {
        case .pop:
            agy.mood = .idle
            let pop = CGFloat(min(1, e / 0.3))
            origin = CGPoint(x: startX, y: Self.walkY - (1 - pop) * 12)
            alpha = pop
            if e > 0.1 {
                drawText(Self.greeting ?? Self.currentGreeting(), font: Theme.font(11.5, .semibold), color: Theme.starlight.withAlphaComponent(CGFloat(min(1, (e - 0.1) / 0.2))),
                         in: NSRect(x: startX - 328, y: 8.5, width: 320, height: 15), align: .right)
            }
        case .walk(let a, let b):
            agy.mood = .working
            origin.x = a + (b - a) * CGFloat(k)
            agy.lookOverride = b > a ? 1 : -1
        case .hammer:
            agy.mood = .idle
            agy.lookOverride = 1
            let swing = (e - seg.t0) / ((seg.t1 - seg.t0) / 2)
            agy.hammer = swing.truncatingRemainder(dividingBy: 1) < 0.55 ? 1 : 2
            origin.x = position(before: e)
        case .glow:
            agy.mood = .happy
            agy.hammer = 1
            origin.x = position(before: e)
        case .plop(let a, let b):
            agy.mood = k < 0.85 ? .happy : .idle
            agy.hardHat = false
            let kk = CGFloat(ease(k))
            origin.x = a + (b - a) * kk
            let arc = CGFloat(sin(Double.pi * min(1, k / 0.85))) * 4
            origin.y = Self.walkY + (Self.homeY - Self.walkY) * kk - arc
            if k > 0.85 { origin.y = Self.homeY + CGFloat(sin((k - 0.85) / 0.15 * .pi)) * 1.2 }   // little squash-bounce on landing
            hatOff = (CGPoint(x: a + 10 * CGFloat(k), y: Self.walkY - 6 - 30 * CGFloat(k)), CGFloat(1 - k))
        case .leave(let a):
            agy.mood = k < 0.35 ? .happy : .working
            agy.lookOverride = -1
            origin.x = a - CGFloat(max(0, k - 0.35) / 0.65) * 80
            alpha = CGFloat(min(1, (1 - k) / 0.25))
        }
        if let (hp, ha) = hatOff, ha > 0 { Agy.drawHat(ctx, origin: hp, p: p, alpha: ha) }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        agy.draw(ctx: ctx, origin: origin, p: p, t: Clock.t())
        ctx.restoreGState()
    }

    /// Where Agy is standing at time e (end of the last walk).
    private func position(before e: Double) -> CGFloat {
        var x: CGFloat = startX
        for s in segments where s.t0 <= e { if case .walk(_, let to) = s.step { x = to } }
        return x
    }

    private func sparks(_ ctx: CGContext, at c: NSPoint, age: Double, spread: CGFloat) {
        let a = CGFloat(max(0, 1 - age / 0.35))
        for i in 0..<6 {
            let ang = Double(i) / 6 * 2 * .pi + 0.4
            let d = CGFloat(age / 0.35) * spread * 0.7 + 4
            let x = c.x + CGFloat(cos(ang)) * d, y = c.y + CGFloat(sin(ang)) * d * 0.45
            ctx.setFillColor((i % 2 == 0 ? Theme.amber : Theme.accent).withAlphaComponent(a).cgColor)
            ctx.fill(CGRect(x: x - 0.75, y: y - 2, width: 1.5, height: 4))
            ctx.fill(CGRect(x: x - 2, y: y - 0.75, width: 4, height: 1.5))
        }
    }
}

/// Closing animation (~1.8s): Agy waves goodbye, widgets shrink/fade out in sequence, then Agy fades out.
final class ShutdownWidget: Widget {
    struct Slot { let rect: NSRect; let image: NSImage }
    private(set) var total = 1.8
    private var slots: [Slot] = []
    private let agy = Agy()
    private var start = 0.0
    private var timer: Timer?
    var onFinish: (() -> Void)?

    static func make(page: PageConfig, width: CGFloat, env: Env) -> ShutdownWidget {
        let w = ShutdownWidget(config: WidgetConfig(type: "shutdown", options: ["width": width]), env: env)
        var placed: [(Widget?, CGFloat)] = []
        for item in page.items {
            if item.type == "spacer", item.number("width") == nil { placed.append((nil, 0)); continue }
            if item.type == "fan", !FanControl.isSupported, !Clock.isDemo { continue }
            guard let v = Registry.make(item, env: env) else { continue }
            placed.append((v, v.fixedWidth))
        }
        let gap: CGFloat = 8
        let used = placed.reduce(0) { $0 + $1.1 } + gap * CGFloat(max(0, placed.count - 1))
        let flexCount = placed.filter { $0.0 == nil }.count
        let flex = flexCount > 0 ? max(0, (width - used) / CGFloat(flexCount)) : 0
        var x: CGFloat = 0
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 30))
        for (v, vw) in placed {
            guard let v else { x += flex + gap; continue }
            v.translatesAutoresizingMaskIntoConstraints = true
            v.frame = NSRect(x: 0, y: 0, width: vw, height: 30)
            holder.addSubview(v)
            v.update(); v.animate(frame: 1)
            v.subviews.forEach { $0.needsDisplay = true }
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(vw * 2), pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = NSSize(width: vw, height: 30)
            v.cacheDisplay(in: v.bounds, to: rep)
            let img = NSImage(size: rep.size)
            img.addRepresentation(rep)
            w.slots.append(Slot(rect: NSRect(x: x, y: 0, width: vw, height: 30), image: img))
            v.removeFromSuperview()
            x += vw + gap
        }
        return w
    }

    func run() {
        start = Clock.t()
        timer?.invalidate()
        let tm = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.needsDisplay = true
            if Clock.t() - self.start >= self.total {
                self.timer?.invalidate()
                self.onFinish?()
            }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    override func tapped(at p: NSPoint) { timer?.invalidate(); onFinish?() }

    override func draw(_ dirtyRect: NSRect) {
        let e = Clock.isDemo ? Clock.t() : Clock.t() - start
        let n = max(1, slots.count)
        for (i, s) in slots.enumerated() {
            let t0 = 0.15 + Double(i) / Double(n) * 0.7
            let p = max(0, min(1, (e - t0) / 0.35))
            let a = CGFloat(1 - p)
            if a <= 0.01 { continue }
            let scale = CGFloat(1 - 0.25 * p)
            let r = NSRect(x: s.rect.midX - s.rect.width * scale / 2, y: 15 - 15 * scale, width: s.rect.width * scale, height: 30 * scale)
            s.image.draw(in: r, from: .zero, operation: .sourceOver, fraction: a, respectFlipped: true, hints: nil)
        }
        let agyAlpha = CGFloat(e < 1.35 ? min(1, e / 0.25) : max(0, (1.8 - e) / 0.45))
        if agyAlpha > 0.01, let ctx = NSGraphicsContext.current?.cgContext {
            let bye = L10n.t("shutdown.bye")
            drawText(bye, font: Theme.font(12, .semibold), color: Theme.starlight.withAlphaComponent(agyAlpha),
                     in: NSRect(x: bounds.width - 310, y: 8.5, width: 240, height: 15), align: .right)
            agy.mood = .wave
            ctx.saveGState()
            ctx.setAlpha(agyAlpha)
            agy.draw(ctx: ctx, origin: CGPoint(x: bounds.width - 60, y: 3), p: 2.5, t: Clock.t())
            ctx.restoreGState()
        }
    }
}
