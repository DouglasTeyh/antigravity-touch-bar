import AppKit
import QuartzCore

// MARK: - now-playing: spinning vinyl + scrolling title

/// The record spins and the title scrolls on Core Animation (smooth, ~0 CPU).
/// The rest of the widget redraws once a second for the progress bar.
final class NowPlayingWidget: Widget {
    override class var defaultWidth: CGFloat { 178 }
    override var wantsAnimation: Bool { Clock.isDemo || swipeFlash != nil }
    private var angle: CGFloat = 0
    private var lastT = Clock.t()
    private var swipeFlash: (String, Double)?

    private let disc = CALayer()
    private let titleClip = CALayer()
    private let titleLayer = CALayer()
    private var discKey = ""
    private var titleKey = ""
    private var spinning = false

    private let discRect = NSRect(x: 4, y: 2, width: 26, height: 26)
    private var titleRect: NSRect { NSRect(x: 38, y: 1.5, width: bounds.width - 45, height: 16) }

    override func animate(frame: Int) {
        let t = Clock.t()
        if Clock.isDemo, env.media.track?.playing == true { angle += CGFloat(t - lastT) * 1.9 }
        lastT = t
        needsDisplay = true
    }

    override func update() {
        syncLayers()
        needsDisplay = true
    }

    /// Tap the bar: the DJ deck. Tap the record: jump to what's playing (the exact browser tab for YouTube Music etc.).
    /// Hold: play / pause. Nothing playing: open the player you used last.
    override func defaultTap(at p: NSPoint) {
        if env.media.needsPermission != nil {
            Actions.perform("url:x-apple.systempreferences:com.apple.preference.security?Privacy_Automation", env: env)
        } else if env.media.track == nil {
            MediaMonitor.openPreferredPlayer(config.string("player"))
        } else if p.x < discRect.maxX + 6 {
            env.media.openPlayer()
        } else if env.app?.expand("dj") != true {
            env.media.openPlayer()          // no Touch Bar (notch island): there's no deck to open
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.update() }
    }
    override func defaultHold() -> Bool { env.media.playPause(); return true }
    override func swiped(_ dx: CGFloat) {
        if dx < 0 { env.media.next(); swipeFlash = ("forward.fill", Clock.t()) }
        else { env.media.previous(); swipeFlash = ("backward.fill", Clock.t()) }
    }

    // MARK: Core Animation layers (live only — previews draw by hand)

    private func flip(_ r: NSRect) -> CGRect {
        guard let root = layer, !root.isGeometryFlipped else { return r }
        return CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
    }

    private func syncLayers() {
        guard !Clock.isDemo, let root = layer else { return }
        if disc.superlayer == nil {
            root.addSublayer(disc)
            root.addSublayer(titleClip)
            titleClip.masksToBounds = true
            titleClip.addSublayer(titleLayer)
            disc.contentsScale = 2; titleLayer.contentsScale = 2
        }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        disc.frame = flip(discRect)
        let track = env.media.track
        // record image (re-rendered only when the artwork changes)
        let key = (track?.title ?? "") + "|\(env.media.artwork?.hashValue ?? 0)"
        if key != discKey {
            discKey = key
            disc.contents = Self.vinylImage(size: discRect.size, art: env.media.artwork)
        }
        // spin while playing
        let shouldSpin = track?.playing == true
        if shouldSpin != spinning {
            spinning = shouldSpin
            if shouldSpin {
                if disc.animation(forKey: "spin") == nil {
                    let r = CABasicAnimation(keyPath: "transform.rotation.z")
                    r.fromValue = 0; r.toValue = -2 * Double.pi; r.duration = 3.3; r.repeatCount = .infinity
                    disc.add(r, forKey: "spin")
                }
                let paused = disc.timeOffset
                disc.speed = 1; disc.timeOffset = 0; disc.beginTime = 0
                disc.beginTime = disc.convertTime(CACurrentMediaTime(), from: nil) - paused
            } else {
                disc.timeOffset = disc.convertTime(CACurrentMediaTime(), from: nil)
                disc.speed = 0
            }
        }
        // scrolling title (only when it doesn't fit)
        let tr = titleRect
        titleClip.frame = flip(tr)
        let font = Theme.font(11, .semibold)
        let title = track?.title ?? ""
        let w = textWidth(title, font: font)
        let overflow = track != nil && w > tr.width
        titleClip.isHidden = !overflow
        let tKey = overflow ? title + "\(Int(tr.width))" : ""
        if tKey != titleKey {
            titleKey = tKey
            titleLayer.removeAllAnimations()
            if overflow {
                let gap: CGFloat = 30
                let size = NSSize(width: (w + gap) * 2, height: tr.height)
                titleLayer.contents = NSImage(size: size, flipped: true) { _ in
                    for k in 0..<2 { drawText(title, font: font, color: Theme.text, in: NSRect(x: CGFloat(k) * (w + gap), y: 0.5, width: w + 4, height: 15)) }
                    return true
                }
                titleLayer.anchorPoint = .zero
                titleLayer.frame = CGRect(origin: .zero, size: size)
                let a = CAKeyframeAnimation(keyPath: "position.x")
                let travel = Double(w + gap) / 22
                a.values = [0, 0, -(w + gap)]
                a.keyTimes = [0, NSNumber(value: 1.5 / (1.5 + travel)), 1]
                a.duration = 1.5 + travel
                a.repeatCount = .infinity
                titleLayer.add(a, forKey: "marquee")
            }
        }
        CATransaction.commit()
    }

    static func vinylImage(size: NSSize, art: NSImage?) -> NSImage {
        NSImage(size: size, flipped: true) { r in
            Theme.rgb(0x111111).setFill(); NSBezierPath(ovalIn: r).fill()
            for (i, inset) in [2.0, 4.0, 6.0].enumerated() {
                let g = NSBezierPath(ovalIn: r.insetBy(dx: inset, dy: inset)); g.lineWidth = 0.5
                NSColor(white: 1, alpha: 0.10 + 0.03 * CGFloat(i)).setStroke(); g.stroke()
            }
            // sheen
            let c = NSPoint(x: r.midX, y: r.midY)
            NSColor(white: 1, alpha: 0.12).setFill()
            for start in [-12.0, 168.0] {
                let p = NSBezierPath(); p.move(to: c)
                p.appendArc(withCenter: c, radius: r.width / 2, startAngle: CGFloat(start), endAngle: CGFloat(start + 24)); p.close(); p.fill()
            }
            let label = NSRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(ovalIn: label).addClip()
            if let art { art.draw(in: label, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }
            else { Theme.accent.setFill(); label.fill() }
            NSGraphicsContext.restoreGraphicsState()
            Theme.rgb(0x111111).setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - 1.2, y: c.y - 1.2, width: 2.4, height: 2.4)).fill()
            return true
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        panel()
        let t = Clock.t()
        if Clock.isDemo {   // previews: draw the spinning record by hand
            ctx.saveGState()
            ctx.translateBy(x: discRect.midX, y: discRect.midY)
            ctx.rotate(by: angle)
            Self.vinylImage(size: discRect.size, art: env.media.artwork)
                .draw(in: NSRect(x: -13, y: -13, width: 26, height: 26), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            ctx.restoreGState()
        }

        if let player = env.media.needsPermission {
            twoLine("Allow access", "Settings › Privacy › Automation › \(player)", x: 36, topColor: Theme.amber)
            return
        }
        guard let track = env.media.track else {
            twoLine("Nothing playing", "Tap to play", x: 36)
            return
        }

        // tonearm rests on the record while playing
        ctx.saveGState()
        ctx.translateBy(x: discRect.maxX + 1, y: discRect.minY + 1)
        ctx.rotate(by: track.playing ? 0.55 : 0.15)
        Theme.faint.setStroke()
        let arm = NSBezierPath(); arm.move(to: .zero); arm.line(to: NSPoint(x: -3, y: 12)); arm.lineWidth = 1.2; arm.stroke()
        Theme.dim.setFill(); NSBezierPath(ovalIn: NSRect(x: -1.6, y: -1.6, width: 3.2, height: 3.2)).fill()
        ctx.restoreGState()

        let tr = titleRect
        let font = Theme.font(11, .semibold)
        let w = textWidth(track.title, font: font)
        if w <= tr.width {
            drawText(track.title, font: font, color: Theme.text, in: NSRect(x: tr.minX, y: 2, width: tr.width, height: 15))
        } else if Clock.isDemo {
            ctx.saveGState(); NSBezierPath(rect: NSRect(x: tr.minX, y: 0, width: tr.width, height: 18)).addClip()
            let gap: CGFloat = 30
            let shift = CGFloat(max(0, (t - env.media.trackChangedAt - 1.5) * 22).truncatingRemainder(dividingBy: Double(w + gap)))
            for k in 0..<2 { drawText(track.title, font: font, color: Theme.text, in: NSRect(x: tr.minX - shift + CGFloat(k) * (w + gap), y: 2, width: w + 4, height: 15)) }
            ctx.restoreGState()
        }
        let sub = track.artist.isEmpty ? track.player : (config.bool("showApp") == true ? "\(track.artist) · \(track.player)" : track.artist)
        drawText(track.playing ? sub : "Paused · " + sub, font: Theme.font(8.5, .medium), color: Theme.dim,
                 in: NSRect(x: tr.minX, y: 15.5, width: tr.width, height: 11))
        if track.duration > 0 {
            Bar.draw(NSRect(x: tr.minX, y: 27, width: tr.width, height: 1.5), value: track.livePosition / track.duration, color: Theme.accent)
        }

        if let (sym, at) = swipeFlash {
            let a = 1 - (t - at) / 0.6
            if a <= 0 { swipeFlash = nil } else {
                Theme.panelHi.withAlphaComponent(CGFloat(a)).setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 6.5, yRadius: 6.5).fill()
                icon(sym, size: 14, color: Theme.text.withAlphaComponent(CGFloat(a)), at: NSPoint(x: bounds.midX, y: 15))
            }
        }
    }
}

// MARK: - media-controls

final class MediaControlsWidget: Widget {
    override class var defaultWidth: CGFloat { 104 }
    private var down: Int?
    private func index(_ p: NSPoint) -> Int { min(2, max(0, Int(p.x / (bounds.width / 3)))) }
    override func touchDown(_ p: NSPoint) { down = index(p); needsDisplay = true }
    override func touchUp(_ p: NSPoint?) { down = nil; needsDisplay = true }
    override func tapped(at p: NSPoint) {
        switch index(p) {
        case 0: env.media.previous()
        case 1: env.media.playPause()
        default: env.media.next()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width / 3
        let playing = env.media.track?.playing == true
        for (i, sym) in ["backward.fill", playing ? "pause.fill" : "play.fill", "forward.fill"].enumerated() {
            let r = NSRect(x: CGFloat(i) * w + 1, y: 0, width: w - 2, height: 30)
            panel(r, color: down == i ? Theme.panelHi : Theme.panel)
            icon(sym, size: 12, at: NSPoint(x: r.midX, y: 15))
        }
    }
}

// MARK: - visualizer

/// Equalizer bars that dance while music plays (driven by Core Animation, ~0 CPU).
/// macOS doesn't share live audio levels without a recording permission, so the motion is stylised.
final class VisualizerWidget: Widget {
    override class var defaultWidth: CGFloat { 64 }
    override var wantsAnimation: Bool { Clock.isDemo }
    private var bars: [CALayer] = []
    private var dancing: Bool?

    override func defaultTap(at p: NSPoint) { env.media.playPause() }

    override func update() {
        guard !Clock.isDemo, let root = layer else { return }
        let n = 9, gap: CGFloat = 2
        let w = (bounds.width - 12 - gap * CGFloat(n - 1)) / CGFloat(n)
        if bars.isEmpty {
            for i in 0..<n {
                let b = CALayer()
                b.backgroundColor = (Theme.accent.blended(withFraction: CGFloat(i) / CGFloat(n) * 0.6, of: Theme.amber) ?? Theme.accent).cgColor
                b.cornerRadius = 1
                b.anchorPoint = CGPoint(x: 0.5, y: root.isGeometryFlipped ? 1 : 0)
                root.addSublayer(b)
                bars.append(b)
            }
        }
        let playing = env.media.track?.playing == true
        guard playing != dancing else { return }
        dancing = playing
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i, b) in bars.enumerated() {
            let baseY: CGFloat = root.isGeometryFlipped ? 25 : 5
            b.bounds = CGRect(x: 0, y: 0, width: w, height: 20)
            b.position = CGPoint(x: 6 + CGFloat(i) * (w + gap) + w / 2, y: baseY)
            b.removeAllAnimations()
            if playing {
                let a = CABasicAnimation(keyPath: "transform.scale.y")
                a.fromValue = 0.15 + 0.1 * Double(i % 3)
                a.toValue = 0.55 + 0.45 * Double((i * 7) % 5) / 4
                a.duration = 0.28 + 0.06 * Double((i * 5) % 7)
                a.autoreverses = true; a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                b.add(a, forKey: "eq")
            } else {
                b.transform = CATransform3DMakeScale(1, 0.08, 1)
            }
        }
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        guard Clock.isDemo else { return }
        let t = Clock.t(), n = 9, gap: CGFloat = 2
        let w = (bounds.width - 12 - gap * CGFloat(n - 1)) / CGFloat(n)
        for i in 0..<n {
            let lv = CGFloat(0.25 + 0.75 * abs(sin(t * (2.1 + Double(i) * 0.37) + Double(i) * 1.3)))
            let h = max(1.5, lv * 20)
            (Theme.accent.blended(withFraction: CGFloat(i) / CGFloat(n) * 0.6, of: Theme.amber) ?? Theme.accent).setFill()
            NSBezierPath(roundedRect: NSRect(x: 6 + CGFloat(i) * (w + gap), y: 25 - h, width: w, height: h), xRadius: 1, yRadius: 1).fill()
        }
    }
}
