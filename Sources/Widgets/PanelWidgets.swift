import AppKit
import IOKit
import IOKit.ps
import CoreAudio
import QuartzCore

// Full-width "expanded" views that open when you tap a widget (like tapping brightness on the stock
// Control Strip). Each one has a mini Agy on the left who reacts to what the panel shows.
//
//   tap Plan limits / Claude usage → usage panel      tap Clock / Date / Battery → time panel
//   tap Now playing / hold Volume → DJ board       tap CPU / Memory / Stats / Disk → system panel

class PanelWidget: Widget {
    override class var defaultWidth: CGFloat { 900 }
    override var wantsAnimation: Bool { true }
    let agy = Agy()
    private var lastAgy = 0.0
    private var lastSecond = -1

    /// Mood for the mini Agy on the left.
    var agyMood: Agy.Mood { .idle }
    /// Redraw every frame (true) or once a second.
    var smooth: Bool { false }

    override func animate(frame: Int) {
        let t = Clock.t()
        let sec = Int(Clock.date().timeIntervalSince1970)
        if Clock.isDemo || smooth || sec != lastSecond || t - lastAgy >= 1.0 / 12 {
            lastAgy = t; lastSecond = sec
            needsDisplay = true
        }
    }

    func drawAgy() {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        agy.mood = agyMood
        agy.draw(ctx: ctx, origin: CGPoint(x: 5, y: 5), p: 2)
    }

    /// Small caps label, e.g. "5-HOUR".
    func caption(_ s: String, x: CGFloat, y: CGFloat, w: CGFloat, color: NSColor = Theme.dim, align: NSTextAlignment = .left) {
        drawText(s, font: Theme.font(7.5, .bold), color: color, in: NSRect(x: x, y: y, width: w, height: 10), align: align)
    }

    func divider(at x: CGFloat) {
        Theme.faint.withAlphaComponent(0.35).setFill()
        NSRect(x: x, y: 5, width: 1, height: 20).fill()
    }

    /// Splits the width after Agy into columns with the given weights.
    func columns(_ weights: [CGFloat], start: CGFloat = 46) -> [NSRect] {
        let total = weights.reduce(0, +)
        let avail = bounds.width - start - 6
        var x = start
        return weights.map { w in
            let r = NSRect(x: x, y: 0, width: avail * w / total, height: 30)
            x += r.width
            return r
        }
    }
}

// MARK: - Usage & Quotas

final class UsagePanelWidget: PanelWidget {
    private var doneAt = -100.0
    override var agyMood: Agy.Mood {
        if env.antigravity.summary(now: Clock.date()).kind == .working { return .working }
        guard let p = Quota.status(env, group: env.prefs.quotaGroup).five.pct else { return .idle }
        return p >= 85 ? .worried : (p < 40 ? .happy : .idle)
    }

    private var cols: [NSRect] { columns([1.15, 1.15, 0.95]) }
    private static let timeFmt: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("jmm"); return f }()
    private static let dayTimeFmt: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE jmm"); return f }()

    override func defaultTap(at p: NSPoint) {
        guard !Clock.isDemo else { return }
        env.quota.refresh()
        env.usage.refresh(full: true) { [weak self] in self?.doneAt = Clock.t(); self?.env.lastTouch = Clock.t() }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        drawAgy()
        let q = env.quota.snapshot
        let snap = env.usage.snapshot
        let c = cols
        let tf = Self.timeFmt, wf = Self.dayTimeFmt

        func drawGroup(_ rect: NSRect, title: String, g: QuotaService.GroupQuota?) {
            let r = rect.insetBy(dx: 6, dy: 0)
            caption(title, x: r.minX, y: 1.5, w: 96)
            if let g {
                let p5 = g.fiveHour?.usedPct ?? 0
                let p7 = g.weekly?.usedPct ?? 0
                drawText("5h \(Int(p5.rounded()))%", font: Theme.mono(9.5, .bold), color: Theme.load(p5 / 100),
                         in: NSRect(x: r.minX + 86, y: 0, width: 52, height: 12))
                drawText("wk \(Int(p7.rounded()))%", font: Theme.mono(9.5, .bold), color: Theme.load(p7 / 100),
                         in: NSRect(x: r.maxX - 54, y: 0, width: 54, height: 12), align: .right)
                Bar.draw(NSRect(x: r.minX, y: 13.5, width: r.width / 2 - 4, height: 4), value: p5 / 100, color: Theme.load(p5 / 100))
                Bar.draw(NSRect(x: r.midX + 4, y: 13.5, width: r.width / 2 - 4, height: 4), value: p7 / 100, color: Theme.load(p7 / 100))
                let r5 = g.fiveHour?.resetAt.map { "5h " + tf.string(from: $0) } ?? ""
                let r7 = g.weekly?.resetAt.map { "wk " + wf.string(from: $0) } ?? ""
                let note = [r5, r7].filter { !$0.isEmpty }.joined(separator: " · ")
                drawText(note.isEmpty ? "tap to refresh" : note, font: Theme.font(7.5, .medium), color: Theme.dim,
                         in: NSRect(x: r.minX, y: 19.5, width: r.width, height: 10))
            } else {
                drawText(env.quota.refreshing ? "fetching agy usage…" : "tap to fetch agy usage", font: Theme.font(8.5, .medium),
                         color: Theme.dim, in: NSRect(x: r.minX, y: 14, width: r.width, height: 12))
            }
        }

        drawGroup(c[0], title: "GEMINI MODELS", g: q.gemini)
        divider(at: c[0].maxX)
        drawGroup(c[1], title: "CLAUDE & GPT", g: q.thirdParty)
        divider(at: c[1].maxX)

        let r = c[2].insetBy(dx: 8, dy: 0)
        caption("TODAY", x: r.minX, y: 2.5, w: 40)
        drawText("\(Fmt.tokens(snap.today.tokens)) · \(snap.today.prompts)⏎", font: Theme.font(9.5, .semibold),
                 color: Theme.text, in: NSRect(x: r.minX + 34, y: 1, width: r.width - 34, height: 13))
        let hour = Calendar.current.component(.hour, from: Clock.date())
        Sparkline.bars(snap.todayHours, in: NSRect(x: r.minX, y: 15, width: r.width, height: 13), highlight: hour)
    }
}

// MARK: - Time & battery

/// Battery details from the power system and the battery's own controller (IOKit, read-only).
enum BatteryInfo {
    struct Details { var health: Int?; var cycles: Int?; var adapterWatts: Int?; var temperature: Double?; var condition: String? }
    private static var cache: (Double, Details)?

    static func details() -> Details {
        if Clock.isDemo { return Details(health: 91, cycles: 214, adapterWatts: 96, temperature: 31.4, condition: nil) }
        if let (t, d) = cache, Clock.t() - t < 30 { return d }
        var d = Details()
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if svc != 0 {
            defer { IOObjectRelease(svc) }
            func num(_ k: String) -> Int? {
                (IORegistryEntryCreateCFProperty(svc, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
            }
            d.cycles = num("CycleCount")
            let design = num("DesignCapacity")
            let maxCap = num("AppleRawMaxCapacity") ?? num("MaxCapacity")
            if let m = maxCap, let dc = design, dc > 0, m > 100 { d.health = min(100, m * 100 / dc) }
            if let t = num("Temperature"), t > 0 { d.temperature = Double(t) / 100 }
        }
        if let a = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let w = (a[kIOPSPowerAdapterWattsKey] as? NSNumber)?.intValue { d.adapterWatts = w }
        cache = (Clock.t(), d)
        return d
    }
}

final class TimePanelWidget: PanelWidget {
    override var agyMood: Agy.Mood {
        let h = Calendar.current.component(.hour, from: Clock.date())
        if env.system.charging { return .charged }
        if h < 5 || h >= 23 { return .sleepy }
        if h < 10 { return .coffee }
        return .idle
    }
    private var cols: [NSRect] { columns([1.2, 1.05, 0.8, 1.55]) }
    private let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true

    override func defaultTap(at p: NSPoint) {
        let c = cols
        if c[3].contains(NSPoint(x: p.x, y: 15)) {
            Actions.perform("url:x-apple.systempreferences:com.apple.Battery-Settings.extension", env: env)
        } else if c[1].contains(NSPoint(x: p.x, y: 15)) || c[2].contains(NSPoint(x: p.x, y: 15)) {
            SystemActions.openApp("/System/Applications/Calendar.app")
        } else {
            SystemActions.openApp("/System/Applications/Clock.app")
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        drawAgy()
        let now = Clock.date()
        let cal = Calendar.current
        let c = cols

        // Big clock with live seconds
        var r = c[0].insetBy(dx: 6, dy: 0)
        let hm = DateFormatter(); hm.dateFormat = twelve ? "h:mm" : "HH:mm"
        let sec = cal.component(.second, from: now)
        let big = Theme.mono(19, .bold)
        let main = hm.string(from: now)
        let w1 = textWidth(main, font: big)
        drawText(main, font: big, color: Theme.text, in: NSRect(x: r.minX, y: -1, width: w1 + 2, height: 24))
        let secStr = String(format: ":%02d", sec)
        let w2 = textWidth(secStr, font: big)
        drawText(secStr, font: big, color: Theme.accent, in: NSRect(x: r.minX + w1, y: -1, width: w2 + 2, height: 24))
        if twelve {
            let ap = DateFormatter(); ap.dateFormat = "a"
            drawText(ap.string(from: now), font: Theme.font(9, .bold), color: Theme.dim, in: NSRect(x: r.minX + w1 + w2 + 4, y: 9, width: 30, height: 12))
        }
        // 60 ticks for the minute
        let tickW = r.width / 60
        for i in 0..<60 {
            (i <= sec ? (i % 15 == 0 ? Theme.starlight : Theme.accent) : Theme.faint.withAlphaComponent(0.35)).setFill()
            NSRect(x: r.minX + CGFloat(i) * tickW, y: i % 5 == 0 ? 24.5 : 25.5, width: max(1, tickW - 1.2), height: i % 5 == 0 ? 3 : 2).fill()
        }
        divider(at: c[0].maxX)

        // Date
        r = c[1].insetBy(dx: 8, dy: 0)
        let wd = DateFormatter(); wd.dateFormat = "EEEE"
        let full = DateFormatter(); full.setLocalizedDateFormatFromTemplate("MMMM d, y")
        let page = NSRect(x: r.minX, y: 2, width: 24, height: 26)
        panel(page, color: Theme.starlight, radius: 4.5)
        Theme.red.setFill()
        NSBezierPath(roundedRect: NSRect(x: page.minX, y: page.minY, width: page.width, height: 7), xRadius: 3, yRadius: 3).fill()
        NSRect(x: page.minX, y: page.minY + 4, width: page.width, height: 3).fill()
        drawText("\(cal.component(.day, from: now))", font: Theme.font(12, .bold), color: Theme.ink,
                 in: NSRect(x: page.minX, y: page.minY + 8.5, width: page.width, height: 16), align: .center)
        drawText(wd.string(from: now), font: Theme.font(12, .semibold), color: Theme.text, in: NSRect(x: r.minX + 31, y: 1.5, width: r.width - 31, height: 16))
        drawText(full.string(from: now), font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: r.minX + 31, y: 16.5, width: r.width - 31, height: 12))
        divider(at: c[1].maxX)

        // Year progress
        r = c[2].insetBy(dx: 8, dy: 0)
        let day = cal.ordinality(of: .day, in: .year, for: now) ?? 1
        let days = cal.range(of: .day, in: .year, for: now)?.count ?? 365
        let week = cal.component(.weekOfYear, from: now)
        drawText("Day \(day) · Week \(week)", font: Theme.font(9.5, .semibold), color: Theme.text, in: NSRect(x: r.minX, y: 2, width: r.width, height: 13))
        let yp = Double(day) / Double(days)
        Bar.draw(NSRect(x: r.minX, y: 17, width: r.width - 30, height: 4), value: yp, color: Theme.accent)
        drawText("\(Int(yp * 100))%", font: Theme.mono(8, .semibold), color: Theme.dim, in: NSRect(x: r.maxX - 28, y: 14, width: 28, height: 11), align: .right)
        caption("OF \(cal.component(.year, from: now)) DONE", x: r.minX, y: 21.5, w: r.width)
        divider(at: c[2].maxX)

        // Battery
        r = c[3].insetBy(dx: 8, dy: 0)
        let s = env.system
        guard let pct = s.battery else {
            twoLine("Power adapter", "This Mac has no battery", x: r.minX, width: r.width)
            return
        }
        let (label, color) = BatteryWidget.status(s)
        let b = NSRect(x: r.minX, y: 7, width: 34, height: 16)
        let body = NSBezierPath(roundedRect: b, xRadius: 4, yRadius: 4)
        body.lineWidth = 1.4
        (s.charging || s.onAC ? Theme.green : Theme.dim).setStroke(); body.stroke()
        Theme.dim.setFill()
        NSBezierPath(roundedRect: NSRect(x: b.maxX + 1.2, y: b.midY - 3, width: 2.2, height: 6), xRadius: 1, yRadius: 1).fill()
        let fillColor: NSColor = s.charging || s.onAC ? Theme.green : (pct <= 15 ? Theme.red : Theme.text)
        fillColor.setFill()
        var fw = (b.width - 4) * CGFloat(pct) / 100
        if s.charging, !Clock.isDemo || true {   // charging shimmer: the fill breathes toward full
            fw = max(fw, 2)
        }
        NSBezierPath(roundedRect: NSRect(x: b.minX + 2, y: b.minY + 2, width: max(2, fw), height: b.height - 4), xRadius: 2, yRadius: 2).fill()
        if s.charging {
            let ph = CGFloat((Clock.t() * 0.6).truncatingRemainder(dividingBy: 1))
            NSColor(white: 1, alpha: 0.35 * (1 - ph)).setFill()
            NSRect(x: b.minX + 2 + fw * ph, y: b.minY + 2, width: 3, height: b.height - 4).fill()
            icon("bolt.fill", size: 10, color: .white, at: NSPoint(x: b.midX, y: b.midY), weight: .heavy)
        }
        let tx = b.maxX + 9
        drawText("\(pct)%", font: Theme.mono(14, .bold), color: Theme.text, in: NSRect(x: tx, y: 0, width: 54, height: 18))
        var status = label
        if s.charging, let m = s.minutesLeft { status = "Charging · full in \(Fmt.countdown(Double(m * 60)))" }
        drawText((s.charging ? "⚡︎ " : "") + status, font: Theme.font(8.5, .semibold), color: color,
                 in: NSRect(x: tx, y: 17, width: r.maxX - tx - 110, height: 12))
        let d = BatteryInfo.details()
        var lines: [String] = []
        var top: [String] = []
        if let h = d.health { top.append("Health \(h)%") }
        if let cy = d.cycles { top.append("\(cy) cycles") }
        if !top.isEmpty { lines.append(top.joined(separator: " · ")) }
        var bottom: [String] = []
        if s.onAC, let w = d.adapterWatts { bottom.append("\(w) W adapter") }
        if let t = d.temperature { bottom.append(String(format: "%.0f°C", t)) }
        if !bottom.isEmpty { lines.append(bottom.joined(separator: " · ")) }
        for (i, l) in lines.enumerated() {
            drawText(l, font: Theme.font(8.5, .medium), color: i == 0 ? Theme.text : Theme.dim,
                     in: NSRect(x: r.maxX - 108, y: i == 0 ? 3 : 16.5, width: 108, height: 12), align: .right)
        }
    }
}

// MARK: - DJ board (tap Now playing, hold Volume)

/// Your sound, as a little DJ deck: the record spins with what's playing, transport buttons,
/// stereo VU meters, a master fader for the volume and the output you're playing to.
final class DJBoardWidget: PanelWidget {
    /// Audio device details are read once a second, not on every frame drawn.
    private var audio: (name: String, rate: Double, count: Int) = ("Speakers", 0, 1)
    private func readAudio() {
        guard !Clock.isDemo else { return }
        audio = (AudioDevices.current.map(AudioDevices.name) ?? "Speakers", AudioDevices.sampleRate, AudioDevices.outputs.count)
    }
    override var smooth: Bool { env.media.track?.playing == true }
    override var agyMood: Agy.Mood { env.media.track?.playing == true ? .jam : .idle }

    private var volume: Float = 0.5
    private var muted = false
    private var dragging = false
    private var gestureOnFader = false     // a fader drag must never also count as a swipe (skip track)
    private var lastWrite = -100.0
    private var pressedZone: Zone?
    private var peaks: [Double] = [0, 0]
    private var flashUntil = 0.0
    private var flashText = ""

    private let disc = CALayer()
    private var discKey = ""
    private var spinning = false

    enum Zone { case disc, track, prev, play, next, fader, mute, output }

    private struct Layout {
        var disc, track, time, prev, play, next, vu, fader, mute, output: NSRect
    }

    private var layoutRects: Layout {
        let x0: CGFloat = 52
        let W = bounds.width
        let disc = NSRect(x: x0, y: 1, width: 28, height: 28)
        let trackW = max(150, (W - 900) * 0.4 + 210)
        let track = NSRect(x: disc.maxX + 7, y: 0, width: trackW, height: 30)
        let time = NSRect(x: track.maxX + 2, y: 0, width: 54, height: 30)
        let prev = NSRect(x: time.maxX + 6, y: 2, width: 32, height: 26)
        let play = NSRect(x: prev.maxX + 2, y: 2, width: 36, height: 26)
        let next = NSRect(x: play.maxX + 2, y: 2, width: 32, height: 26)
        let vu = NSRect(x: next.maxX + 10, y: 4, width: 66, height: 22)
        let output = NSRect(x: W - 150, y: 2, width: 146, height: 26)
        let mute = NSRect(x: output.minX - 38, y: 2, width: 34, height: 26)
        let fader = NSRect(x: vu.maxX + 12, y: 0, width: mute.minX - vu.maxX - 18, height: 30)
        return Layout(disc: disc, track: track, time: time, prev: prev, play: play, next: next, vu: vu, fader: fader, mute: mute, output: output)
    }

    private func zone(_ p: NSPoint) -> Zone? {
        let l = layoutRects
        let q = NSPoint(x: p.x, y: 15)
        if l.disc.insetBy(dx: -3, dy: -2).contains(q) { return .disc }
        if l.track.contains(q) || l.time.contains(q) { return .track }
        if l.prev.contains(q) { return .prev }
        if l.play.contains(q) { return .play }
        if l.next.contains(q) { return .next }
        if l.fader.insetBy(dx: -4, dy: 0).contains(q) { return .fader }
        if l.mute.contains(q) { return .mute }
        if l.output.contains(q) { return .output }
        return nil
    }

    override func update() {
        readAudio()
        if Clock.isDemo { volume = 0.62; muted = false }
        else if !dragging, Clock.t() - lastWrite > 1.2 {
            volume = Volume.get() ?? volume
            muted = Volume.isMuted
        }
        syncDisc()
        needsDisplay = true
    }

    // MARK: Touch

    override func touchDown(_ p: NSPoint) {
        pressedZone = zone(p)
        gestureOnFader = pressedZone == .fader
        if gestureOnFader { dragging = true; setVolume(from: p) }
        needsDisplay = true
    }

    override func touchMoved(_ p: NSPoint) {
        if dragging { setVolume(from: p) }
    }

    override func touchUp(_ p: NSPoint?) {
        if dragging { dragging = false; lastWrite = Clock.t() }
        pressedZone = nil
        needsDisplay = true
    }

    private func setVolume(from p: NSPoint) {
        let f = layoutRects.fader.insetBy(dx: 10, dy: 0)
        let v = Float(min(1, max(0, (p.x - f.minX) / f.width)))
        volume = v
        lastWrite = Clock.t()
        if !Clock.isDemo {
            if muted, v > 0 { Volume.setMuted(false); muted = false }
            Volume.set(v)
        }
        needsDisplay = true
    }

    override func tapped(at p: NSPoint) {
        let media = env.media
        switch zone(p) {
        case .disc, .play: media.track == nil ? media.openPlayer() : media.playPause()
        case .track: media.openPlayer()
        case .prev: media.previous(); flash("⏮ previous")
        case .next: media.next(); flash("next ⏭")
        case .mute:
            if !Clock.isDemo { Volume.setMuted(!muted) }
            muted.toggle(); lastWrite = Clock.t()
        case .output:
            let outs = AudioDevices.outputs
            if let cur = AudioDevices.current, let i = outs.firstIndex(where: { $0.id == cur }), outs.count > 1 {
                let nextDev = outs[(i + 1) % outs.count]
                AudioDevices.setCurrent(nextDev.id)
                flash("→ \(nextDev.name)")
            }
        default: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.update() }
    }

    override func swiped(_ dx: CGFloat) {
        guard !dragging, !gestureOnFader else { return }
        if dx < 0 { env.media.next(); flash("next ⏭") } else { env.media.previous(); flash("⏮ previous") }
    }

    override func longPressed() -> Bool {
        if gestureOnFader || dragging { return true }
        env.media.openPlayer()
        return true
    }

    private func flash(_ s: String) { flashText = s; flashUntil = Clock.t() + 1.2 }

    // MARK: Record (Core Animation spin, like the now-playing widget)

    private func syncDisc() {
        guard !Clock.isDemo, let root = layer else { return }
        if disc.superlayer == nil { root.addSublayer(disc); disc.contentsScale = 2 }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let r = layoutRects.disc
        disc.frame = root.isGeometryFlipped ? r : CGRect(x: r.minX, y: bounds.height - r.maxY, width: r.width, height: r.height)
        let key = (env.media.track?.title ?? "") + "|\(env.media.artwork?.hashValue ?? 0)"
        if key != discKey { discKey = key; disc.contents = NowPlayingWidget.vinylImage(size: r.size, art: env.media.artwork) }
        let should = env.media.track?.playing == true
        if should != spinning {
            spinning = should
            if should {
                if disc.animation(forKey: "spin") == nil {
                    let a = CABasicAnimation(keyPath: "transform.rotation.z")
                    a.fromValue = 0; a.toValue = -2 * Double.pi; a.duration = 1.8; a.repeatCount = .infinity
                    disc.add(a, forKey: "spin")
                }
                let paused = disc.timeOffset
                disc.speed = 1; disc.timeOffset = 0; disc.beginTime = 0
                disc.beginTime = disc.convertTime(CACurrentMediaTime(), from: nil) - paused
            } else {
                disc.timeOffset = disc.convertTime(CACurrentMediaTime(), from: nil)
                disc.speed = 0
            }
        }
        CATransaction.commit()
    }

    // MARK: Draw

    override func draw(_ dirtyRect: NSRect) {
        panel(color: Theme.rgb(0x161210))
        drawAgy()
        let l = layoutRects
        let media = env.media
        let track = media.track
        let playing = track?.playing == true
        let t = Clock.t()

        // platter
        if Clock.isDemo || disc.superlayer == nil {
            NowPlayingWidget.vinylImage(size: l.disc.size, art: media.artwork).draw(in: l.disc)
        }
        // tone arm
        let arm = NSBezierPath()
        arm.move(to: NSPoint(x: l.disc.maxX + 2, y: l.disc.minY + 1))
        arm.line(to: NSPoint(x: l.disc.maxX - 4, y: playing ? l.disc.midY + 5 : l.disc.minY + 8))
        arm.lineWidth = 1.5; arm.lineCapStyle = .round
        Theme.starlight.withAlphaComponent(0.8).setStroke(); arm.stroke()

        // track info
        if let tr = track {
            drawText(tr.title, font: Theme.font(11, .semibold), color: Theme.text, in: NSRect(x: l.track.minX, y: 1.5, width: l.track.width, height: 15))
            let who = [tr.artist, tr.player].filter { !$0.isEmpty }.joined(separator: " — ")
            drawText(who, font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: l.track.minX, y: 15.5, width: l.track.width, height: 12))
            if tr.duration > 0 {
                let prog = tr.livePosition / tr.duration
                Bar.draw(NSRect(x: l.track.minX, y: 27, width: l.track.width + l.time.width, height: 2), value: prog, color: Theme.accent)
                drawText(Fmt.clock(tr.livePosition), font: Theme.mono(10.5, .semibold), color: Theme.text,
                         in: NSRect(x: l.time.minX, y: 2, width: l.time.width - 4, height: 14), align: .right)
                drawText("-" + Fmt.clock(tr.duration - tr.livePosition), font: Theme.mono(8.5, .medium), color: Theme.dim,
                         in: NSRect(x: l.time.minX, y: 15.5, width: l.time.width - 4, height: 12), align: .right)
            }
        } else {
            drawText("Nothing playing", font: Theme.font(11, .semibold), color: Theme.text, in: NSRect(x: l.track.minX, y: 1.5, width: l.track.width, height: 15))
            let last = MediaMonitor.lastPlayerName.map { "Tap the record to open \($0)" } ?? "Tap the record to start your music"
            drawText(last, font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: l.track.minX, y: 15.5, width: l.track.width + l.time.width, height: 12))
        }
        if t < flashUntil {
            drawText(flashText, font: Theme.font(8, .bold), color: Theme.accent,
                     in: NSRect(x: l.time.minX - 40, y: 15.5, width: l.time.width + 36, height: 12), align: .right)
        }

        // transport
        for (rect, sym, z) in [(l.prev, "backward.fill", Zone.prev), (l.play, playing ? "pause.fill" : "play.fill", Zone.play), (l.next, "forward.fill", Zone.next)] {
            panel(rect, color: pressedZone == z ? Theme.panelHi : Theme.panel, radius: 5)
            icon(sym, size: z == .play ? 13 : 11, color: z == .play ? Theme.accent : Theme.text, at: NSPoint(x: rect.midX, y: rect.midY))
        }

        // VU meters (L/R): lively while music plays, resting otherwise
        caption("L", x: l.vu.minX, y: l.vu.minY + 0.5, w: 8)
        caption("R", x: l.vu.minX, y: l.vu.minY + 11.5, w: 8)
        let segs = 12
        let segW = (l.vu.width - 10) / CGFloat(segs)
        for ch in 0..<2 {
            var level = 0.0
            if playing && !muted {
                let ph = Double(ch) * 1.7
                level = 0.55 + 0.22 * sin(t * 7.3 + ph) + 0.15 * sin(t * 13.1 + ph * 2) + 0.08 * sin(t * 23.7)
                level *= 0.5 + 0.5 * Double(volume)
            }
            peaks[ch] = max(level, peaks[ch] - 0.02)
            for i in 0..<segs {
                let f = Double(i + 1) / Double(segs)
                let on = f <= level
                let peak = abs(f - peaks[ch]) < 0.5 / Double(segs) && peaks[ch] > 0.05
                let col: NSColor = f > 0.83 ? Theme.red : (f > 0.6 ? Theme.amber : Theme.green)
                (on || peak ? col : col.withAlphaComponent(0.14)).setFill()
                NSRect(x: l.vu.minX + 10 + CGFloat(i) * segW, y: l.vu.minY + CGFloat(ch) * 11 + 1.5, width: segW - 1.3, height: 7).fill()
            }
        }

        // master fader
        let f = l.fader
        caption("MASTER", x: f.minX, y: 1.5, w: 60)
        drawText(muted ? "MUTED" : "\(Int((volume * 100).rounded()))%", font: Theme.mono(9, .bold), color: muted ? Theme.red : Theme.text,
                 in: NSRect(x: f.maxX - 50, y: 0.5, width: 50, height: 12), align: .right)
        let rail = NSRect(x: f.minX + 10, y: 18.5, width: f.width - 20, height: 3)
        Theme.faint.withAlphaComponent(0.4).setFill()
        NSBezierPath(roundedRect: rail, xRadius: 1.5, yRadius: 1.5).fill()
        (muted ? Theme.dim : Theme.accent).setFill()
        let capX = rail.minX + rail.width * CGFloat(volume)
        NSBezierPath(roundedRect: NSRect(x: rail.minX, y: rail.minY, width: capX - rail.minX, height: rail.height), xRadius: 1.5, yRadius: 1.5).fill()
        for i in 0...10 {   // scale ticks
            Theme.faint.withAlphaComponent(i % 5 == 0 ? 0.9 : 0.45).setFill()
            NSRect(x: rail.minX + rail.width * CGFloat(i) / 10 - 0.5, y: i % 5 == 0 ? 24 : 25, width: 1, height: i % 5 == 0 ? 4 : 3).fill()
        }
        let cap = NSRect(x: capX - 5, y: 11.5, width: 10, height: 17)
        (dragging ? Theme.starlight : Theme.rgb(0xD9D4CC)).setFill()
        NSBezierPath(roundedRect: cap, xRadius: 2, yRadius: 2).fill()
        Theme.ink.setFill()
        NSRect(x: cap.minX + 1.5, y: cap.midY - 0.6, width: cap.width - 3, height: 1.2).fill()

        // mute
        panel(l.mute, color: muted ? Theme.red.withAlphaComponent(0.35) : (pressedZone == .mute ? Theme.panelHi : Theme.panel), radius: 5)
        icon(muted ? "speaker.slash.fill" : "speaker.wave.2.fill", size: 11, color: muted ? Theme.red : Theme.text,
             at: NSPoint(x: l.mute.midX, y: l.mute.midY))

        // output
        let o = l.output
        panel(o, color: pressedZone == .output ? Theme.panelHi : Theme.panel, radius: 5)
        let name = Clock.isDemo ? "AirPods Pro" : audio.name
        icon(AudioDevices.symbol(for: name), size: 12, color: Theme.text, at: NSPoint(x: o.minX + 14, y: o.midY))
        drawText(name, font: Theme.font(9.5, .semibold), color: Theme.text, in: NSRect(x: o.minX + 26, y: 2.5, width: o.width - 30, height: 13))
        let rate = Clock.isDemo ? 48_000 : audio.rate
        let detail = (rate > 0 ? String(format: "%g kHz · ", rate / 1000) : "") + (audio.count > 1 || Clock.isDemo ? "tap to switch" : "output")
        drawText(detail, font: Theme.font(7.5, .medium), color: Theme.dim, in: NSRect(x: o.minX + 26, y: 15, width: o.width - 30, height: 10))
    }
}

extension AudioDevices {
    /// Sample rate of the current output (e.g. 48000), or 0 if unknown.
    static var sampleRate: Double {
        guard let id = current else { return 0 }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                              mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate) == noErr ? rate : 0
    }
}

// MARK: - System

final class SystemPanelWidget: PanelWidget {
    // disk space and the local IP change slowly: read them every few seconds, not per frame
    private var disk: (Int64, Int64) = (0, 1)
    private var ip: String?
    private var slowRead = -100.0
    private var top: [(String, Double)] = []
    private var lastTop = -100.0
    override var agyMood: Agy.Mood {
        let c = env.system.cpu
        return c > 0.8 ? .worried : (c > 0.5 ? .working : .idle)
    }
    private var cols: [NSRect] { columns([1.5, 0.95, 0.8, 1, 0.75]) }

    override func defaultTap(at p: NSPoint) {
        let c = cols
        if c[2].contains(NSPoint(x: p.x, y: 15)) { SystemActions.openApp("/System/Applications/Utilities/Disk Utility.app") }
        else { SystemActions.openApp("/System/Applications/Utilities/Activity Monitor.app") }
    }

    override func update() {
        super.update()
        if !Clock.isDemo, Clock.t() - slowRead >= 5 { slowRead = Clock.t(); disk = SystemMonitor.disk; ip = NetworkWidget.localIP }
        guard Clock.t() - lastTop > 3 else { return }
        lastTop = Clock.t()
        if Clock.isDemo { top = [("Xcode", 41), ("Antigravity", 12), ("Safari", 6)]; return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-Aceo", "pcpu=,comm=", "-r"]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            try? p.run()
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            let rows: [(String, Double)] = out.split(separator: "\n").prefix(3).compactMap { line in
                let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
                guard parts.count == 2, let v = Double(parts[0]) else { return nil }
                return (String(parts[1]), v)
            }
            DispatchQueue.main.async { self?.top = rows }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        drawAgy()
        let s = env.system
        let c = cols

        // CPU + graph + top apps
        var r = c[0].insetBy(dx: 6, dy: 0)
        caption("CPU", x: r.minX, y: 2.5, w: 30)
        drawText("\(Int(s.cpu * 100))%", font: Theme.mono(13, .bold), color: Theme.load(s.cpu), in: NSRect(x: r.minX + 24, y: -0.5, width: 50, height: 16))
        let topStr = top.map { "\($0.0.count > 12 ? String($0.0.prefix(11)) + "…" : $0.0) \(Int($0.1))%" }.joined(separator: "  ")
        drawText(topStr, font: Theme.font(8, .medium), color: Theme.dim, in: NSRect(x: r.minX + 72, y: 2.5, width: r.width - 72, height: 11))
        let g = NSRect(x: r.minX, y: 16, width: r.width, height: 12)
        let hist = s.cpuHistory
        let n = CGFloat(hist.count)
        let path = NSBezierPath()
        path.move(to: NSPoint(x: g.minX, y: g.maxY))
        for (i, v) in hist.enumerated() { path.line(to: NSPoint(x: g.minX + g.width * CGFloat(i) / (n - 1), y: g.maxY - g.height * CGFloat(min(1, v)))) }
        path.line(to: NSPoint(x: g.maxX, y: g.maxY)); path.close()
        Theme.accent.withAlphaComponent(0.3).setFill(); path.fill()
        divider(at: c[0].maxX)

        // Memory
        r = c[1].insetBy(dx: 8, dy: 0)
        let total = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        caption("MEMORY", x: r.minX, y: 2.5, w: 50)
        drawText("\(Int(s.memory * 100))%", font: Theme.mono(13, .bold), color: Theme.load(s.memory), in: NSRect(x: r.minX + 44, y: -0.5, width: 50, height: 16))
        Bar.draw(NSRect(x: r.minX, y: 17, width: r.width, height: 4), value: s.memory, color: Theme.load(s.memory))
        caption(String(format: "%.1f OF %.0f GB", total * s.memory, total), x: r.minX, y: 21.5, w: r.width)
        divider(at: c[1].maxX)

        // Disk
        r = c[2].insetBy(dx: 8, dy: 0)
        let (free, size) = Clock.isDemo ? (Int64(312e9), Int64(1e12)) : disk
        let used = size > 0 ? 1 - Double(free) / Double(size) : 0
        caption("STORAGE", x: r.minX, y: 2.5, w: 50)
        drawText(Fmt.bytes(free) + " free", font: Theme.font(9.5, .semibold), color: Theme.text, in: NSRect(x: r.minX, y: 10, width: r.width, height: 13))
        Bar.draw(NSRect(x: r.minX, y: 24, width: r.width, height: 3.5), value: used, color: Theme.load(used))
        divider(at: c[2].maxX)

        // Network
        r = c[3].insetBy(dx: 8, dy: 0)
        caption("NETWORK", x: r.minX, y: 2.5, w: 50)
        drawText("↓ " + NetworkMonitor.rate(env.network.down) + "   ↑ " + NetworkMonitor.rate(env.network.up), font: Theme.mono(9, .semibold),
                 color: Theme.text, in: NSRect(x: r.minX, y: 10, width: r.width, height: 12))
        caption(Clock.isDemo ? "192.168.1.24" : (ip ?? "OFFLINE"), x: r.minX, y: 21.5, w: r.width)
        divider(at: c[3].maxX)

        // Uptime
        r = c[4].insetBy(dx: 8, dy: 0)
        let u = Clock.isDemo ? 3 * 86_400 + 4 * 3600 : SystemMonitor.uptime
        let d = Int(u) / 86_400, h = (Int(u) / 3600) % 24, m = (Int(u) / 60) % 60
        caption("UP FOR", x: r.minX, y: 2.5, w: 50)
        drawText(d > 0 ? "\(d)d \(h)h" : "\(h)h \(m)m", font: Theme.mono(12, .semibold), color: Theme.text, in: NSRect(x: r.minX, y: 12, width: r.width, height: 16))
    }
}

// MARK: - Antigravity: every session at once

final class AntigravityPanelWidget: PanelWidget {
    override var smooth: Bool { true }
    private struct CardHit {
        let rect: NSRect
        let actionRect: NSRect
        let conversationId: String
        let pid: Int32
        let surface: String
        let isActive: Bool
    }
    private var cardHits: [CardHit] = []
    private var filterRect = NSRect.zero
    private var selectedId: String?
    private var actionButtons: [(NSRect, String)] = []
    private var lastTouchPoint = NSPoint.zero
    private var feedback: (String, Double)?
    private var lastDraw = 0.0
    private var offset = 0

    override var agyMood: Agy.Mood {
        let rows = env.antigravity.rows
        if rows.contains(where: { $0.kind == .attention }) { return .attention }
        if rows.contains(where: { $0.kind == .working }) { return .working }
        if rows.contains(where: { $0.kind == .done }) { return .happy }
        return .idle
    }

    override func animate(frame: Int) {
        env.antigravity.wantActivityUntil = Clock.t() + 2.5
        let t = Clock.t()
        if Clock.isDemo || t - lastDraw >= 1.0 / 10 { lastDraw = t; needsDisplay = true }
    }

    static func layout(count: Int, width: CGFloat, start: CGFloat) -> (Int, CGFloat) {
        let avail = width - start - 6, gap: CGFloat = 6
        guard count > 0 else { return (0, avail) }
        let fit = max(1, Int((avail + gap) / (168 + gap)))
        let n = min(count, fit)
        return (n, min(440, (avail - gap * CGFloat(n - 1)) / CGFloat(n)))
    }

    override func touchDown(_ p: NSPoint) {
        lastTouchPoint = p
    }

    override func defaultHold() -> Bool {
        guard selectedId == nil,
              let hit = cardHits.first(where: { $0.rect.contains(lastTouchPoint) && $0.conversationId != "__more" }) else {
            return false
        }
        selectedId = hit.conversationId
        needsDisplay = true
        return true
    }

    override func defaultTap(at p: NSPoint) {
        if let sid = selectedId {
            guard let btn = actionButtons.first(where: { $0.0.contains(p) }) else { return }
            switch btn.1 {
            case "back": selectedId = nil
            case "pin":
                env.antigravity.togglePin(sid)
                feedback = (env.antigravity.pinnedIds.contains(sid) ? "Pinned" : "Unpinned", Clock.t() + 1.5)
            case "left": env.antigravity.moveTask(sid, delta: -1)
            case "right": env.antigravity.moveTask(sid, delta: 1)
            case "stop":
                let msg = env.antigravity.interruptTask(sid)
                feedback = (msg, Clock.t() + 1.8)
            case "dismiss":
                env.antigravity.dismissTask(sid)
                selectedId = nil
            case "open":
                if let row = env.antigravity.rows.first(where: { $0.conversationId == sid }) {
                    SystemActions.activateOwner(of: row.pid, surface: row.surface)
                }
                selectedId = nil
            default: break
            }
            needsDisplay = true
            return
        }
        if filterRect.contains(p) {
            env.antigravity.cycleFilter()
            offset = 0
            needsDisplay = true
            return
        }
        guard let hit = cardHits.first(where: { $0.rect.contains(p) }) else { return }
        if hit.conversationId == "__more" { offset += max(1, cardHits.count - 1); needsDisplay = true; return }
        if hit.actionRect.contains(p) {
            if hit.isActive {
                let msg = env.antigravity.interruptTask(hit.conversationId)
                feedback = (msg, Clock.t() + 1.8)
            } else {
                env.antigravity.dismissTask(hit.conversationId)
            }
            needsDisplay = true
            return
        }
        SystemActions.activateOwner(of: hit.pid, surface: hit.surface)
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        drawAgy()
        let t = Clock.t()
        let now = Date()
        var rows = env.antigravity.rows
        if !env.prefs.showIdleSessions && env.antigravity.filterMode == .all { rows = rows.filter { $0.kind != .idle } }

        if let sid = selectedId, let row = rows.first(where: { $0.conversationId == sid }) {
            drawActionBar(for: row, now: now, t: t)
            return
        }
        selectedId = nil
        actionButtons = []

        let fMode = env.antigravity.filterMode
        filterRect = NSRect(x: 46, y: 1.5, width: 36, height: 27)
        panel(filterRect, color: fMode == .all ? Theme.panel : Theme.accent.withAlphaComponent(0.24), radius: 6)
        drawText(fMode.label, font: Theme.mono(9, .bold), color: fMode == .all ? Theme.dim : Theme.accent,
                 in: NSRect(x: filterRect.minX, y: 9, width: filterRect.width, height: 12), align: .center)

        if offset >= rows.count { offset = 0 }
        rows = Array(rows[offset...] + rows[..<offset])
        let start: CGFloat = 88
        cardHits = []
        guard !rows.isEmpty else {
            let emptyTitle = fMode == .all ? "No Antigravity sessions open" : "No \(fMode.label.lowercased()) tasks"
            let emptySub = fMode == .all ? "run `agy` in Terminal, or open Antigravity / Antigravity IDE" : "tap \(fMode.label) to switch filter"
            drawText(emptyTitle, font: Theme.font(11, .semibold), color: Theme.text,
                     in: NSRect(x: start + 4, y: 2.5, width: bounds.width - start - 10, height: 14))
            drawText(emptySub, font: Theme.font(8.5, .medium), color: Theme.dim,
                     in: NSRect(x: start + 4, y: 16, width: bounds.width - start - 10, height: 12))
            return
        }
        let (n, w) = Self.layout(count: rows.count, width: bounds.width, start: start)
        let spinner = ["·", "✧", "✦", "❖", "✦", "✧"]
        for i in 0..<n {
            let x = start + CGFloat(i) * (w + 6)
            let r = NSRect(x: x, y: 1.5, width: w, height: 27)
            let more = rows.count - n
            if i == n - 1, more > 0, n > 1 {
                panel(r, color: Theme.panel, radius: 6)
                drawText("+\(more + 1) more", font: Theme.font(11, .semibold), color: Theme.text, in: NSRect(x: x + 10, y: 3, width: w - 16, height: 14))
                let names = rows.suffix(more + 1).map(\.project).joined(separator: ", ")
                drawText(names, font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: x + 10, y: 16, width: w - 16, height: 12))
                cardHits.append(CardHit(rect: r, actionRect: .zero, conversationId: "__more", pid: -1, surface: "", isActive: false))
                continue
            }
            let row = rows[i]
            let color: NSColor
            var status: String
            switch row.kind {
            case .working: color = Theme.accent; status = Fmt.clock(now.timeIntervalSince(row.since))
            case .attention: color = Theme.amber; status = "needs you"
            case .done: color = Theme.green; status = "done"
            case .idle: color = Theme.faint; status = Fmt.ago(now.timeIntervalSince(row.since))
            }
            panel(r, color: row.kind == .attention ? Theme.amber.withAlphaComponent(0.16 + 0.08 * CGFloat(sin(t * 5))) : Theme.panel, radius: 6)
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: x + 3, y: 6, width: 2.5, height: 18), xRadius: 1.25, yRadius: 1.25).fill()

            let isActive = row.kind == .working || row.kind == .attention
            let actionRect = NSRect(x: x + w - 24, y: 4, width: 20, height: 22)
            panel(actionRect, color: isActive ? Theme.red.withAlphaComponent(0.22) : Theme.faint.withAlphaComponent(0.18), radius: 4)
            drawText(isActive ? "■" : "✕", font: Theme.font(9, .bold), color: isActive ? Theme.red : Theme.dim,
                     in: NSRect(x: actionRect.minX, y: 8.5, width: actionRect.width, height: 13), align: .center)

            let tx = x + 10, tw = w - 36
            let statusFont = Theme.mono(8.5, .semibold)
            let sw = min(60, (status as NSString).size(withAttributes: [.font: statusFont]).width + 2)
            drawText(status, font: statusFont, color: row.kind == .idle ? Theme.dim : color, in: NSRect(x: actionRect.minX - sw - 4, y: 3.5, width: sw, height: 12), align: .right)
            let badge = row.surface.uppercased()
            let title = NSMutableAttributedString()
            if row.isPinned {
                title.append(NSAttributedString(string: "★ ", attributes: [.font: Theme.font(9, .bold), .foregroundColor: Theme.amber]))
            }
            title.append(NSAttributedString(string: "[\(badge)] ", attributes: [.font: Theme.mono(8, .bold), .foregroundColor: Theme.cosmicLight]))
            title.append(NSAttributedString(string: row.project, attributes: [.font: Theme.font(10.5, .bold), .foregroundColor: Theme.starlight]))
            drawAttributed(title, in: NSRect(x: tx, y: 2, width: tw - sw - 6, height: 14))

            var line = row.now.isEmpty ? (row.task.isEmpty ? "—" : row.task) : row.now
            var lineColor = Theme.dim
            if row.kind == .working {
                line = spinner[Int(t * 8) % spinner.count] + " " + line
                lineColor = NSColor(white: 1, alpha: 0.62)
            } else if row.kind == .idle, !row.now.isEmpty {
                line = "last: " + line
            }
            drawText(line, font: Theme.font(8.5, .medium), color: lineColor, in: NSRect(x: tx, y: 15.5, width: tw, height: 12))
            cardHits.append(CardHit(rect: r, actionRect: actionRect, conversationId: row.conversationId, pid: row.pid, surface: row.surface, isActive: isActive))
        }

        if let fb = feedback, t < fb.1 {
            let fr = NSRect(x: bounds.width - 94, y: 3, width: 88, height: 24)
            panel(fr, color: Theme.ink.withAlphaComponent(0.92), radius: 5)
            drawText(fb.0, font: Theme.font(9, .bold), color: Theme.starlight, in: NSRect(x: fr.minX, y: 8, width: fr.width, height: 12), align: .center)
        }
    }

    private func drawActionBar(for row: AntigravityMonitor.Row, now: Date, t: Double) {
        actionButtons = []
        let back = NSRect(x: 46, y: 2, width: 32, height: 26)
        panel(back, color: Theme.panel, radius: 6)
        drawText("←", font: Theme.font(12, .bold), color: Theme.text, in: NSRect(x: back.minX, y: 7, width: back.width, height: 15), align: .center)
        actionButtons.append((back, "back"))

        let isActive = row.kind == .working || row.kind == .attention
        let specs: [(String, String, CGFloat, NSColor, NSColor)] = [
            ("pin", row.isPinned ? "★" : "☆", 32, row.isPinned ? Theme.amber.withAlphaComponent(0.24) : Theme.panel, row.isPinned ? Theme.amber : Theme.text),
            ("left", "◀", 30, Theme.panel, Theme.text),
            ("right", "▶", 30, Theme.panel, Theme.text),
            (isActive ? "stop" : "dismiss", isActive ? "■ Stop" : "✕ Hide", 62,
             isActive ? Theme.red.withAlphaComponent(0.25) : Theme.panel, isActive ? Theme.red : Theme.dim),
            ("open", "↗ Open", 64, Theme.accent.withAlphaComponent(0.24), Theme.accent),
        ]

        var rx = bounds.width - 6
        for (id, label, w, bg, fg) in specs.reversed() {
            rx -= w
            let r = NSRect(x: rx, y: 2, width: w, height: 26)
            panel(r, color: bg, radius: 6)
            drawText(label, font: Theme.font(10, .bold), color: fg, in: NSRect(x: r.minX, y: 8, width: r.width, height: 13), align: .center)
            actionButtons.append((r, id))
            rx -= 5
        }

        let infoX: CGFloat = 86
        let infoW = max(60, rx - infoX - 6)
        let badge = row.surface.uppercased()
        drawText("[\(badge)] \(row.project)", font: Theme.font(10.5, .bold), color: Theme.starlight, in: NSRect(x: infoX, y: 2, width: infoW, height: 14))
        let sub = (feedback != nil && t < feedback!.1) ? feedback!.0 : (row.now.isEmpty ? row.task : row.now)
        drawText(sub.isEmpty ? "hold action" : sub, font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: infoX, y: 16, width: infoW, height: 12))
    }

    private func drawAttributed(_ s: NSAttributedString, in r: NSRect) {
        let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
        let m = NSMutableAttributedString(attributedString: s)
        m.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: m.length))
        m.draw(with: r, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

// MARK: - Fan Control Panel

final class FanPanelWidget: PanelWidget {
    private var fans: [FanControl.FanInfo] = []
    private var targetPct: Float = 0.5
    private var manualMode = false
    private var permError = false
    private var hitButtons: [(NSRect, Float?)] = [] // nil = Auto, else 0..1

    override var agyMood: Agy.Mood { manualMode ? .cool : .idle }

    override func update() {
        fans = FanControl.readFans()
        if let f = fans.first {
            manualMode = f.isManual
            if !manualMode {
                let span = max(1, f.maxRPM - f.minRPM)
                targetPct = max(0, min(1, Float(f.currentRPM - f.minRPM) / Float(span)))
            }
        }
        needsDisplay = true
    }

    override func tapped(at p: NSPoint) {
        env.lastTouch = Clock.t()
        for (r, pct) in hitButtons where r.contains(p) {
            let ok: Bool
            if let pct {
                targetPct = pct
                manualMode = true
                ok = FanControl.setSpeed(percent: pct)
            } else {
                manualMode = false
                ok = FanControl.setAuto()
            }
            permError = !ok && FanControl.isSupported
            update()
            return
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawAgy()
        hitButtons.removeAll()
        let rpm = fans.first?.currentRPM ?? (Clock.isDemo ? 2450 : 0)
        let modeText = permError ? L10n.t("fan.perm_hint") : (manualMode ? L10n.t("fan.manual") : L10n.t("fan.auto"))
        caption(L10n.t("fan.title").uppercased(), x: 46, y: 2, w: 120)
        drawText("\(rpm) RPM", font: Theme.mono(11, .bold), color: manualMode ? Theme.amber : Theme.starlight, in: NSRect(x: 46, y: 12, width: 85, height: 15))
        drawText(modeText, font: Theme.font(8.5, .medium), color: permError ? Theme.amber : Theme.dim, in: NSRect(x: 132, y: 14, width: 110, height: 12))

        let specs: [(String, Float?)] = [
            (L10n.t("fan.auto"), nil),
            ("50%", 0.5),
            ("75%", 0.75),
            (L10n.t("fan.max"), 1.0),
        ]
        let btnW: CGFloat = 68, gap: CGFloat = 6
        var x = bounds.width - CGFloat(specs.count) * (btnW + gap)
        for (title, pct) in specs {
            let r = NSRect(x: x, y: 3, width: btnW, height: 24)
            let active = (pct == nil && !manualMode) || (pct != nil && manualMode && abs(targetPct - pct!) < 0.08)
            panel(r, color: active ? Theme.amber.withAlphaComponent(0.9) : Theme.panel, radius: 6)
            drawText(title, font: Theme.font(10.5, .semibold), color: active ? Theme.ink : Theme.text, in: NSRect(x: r.minX, y: 8.5, width: r.width, height: 14), align: .center)
            hitButtons.append((r, pct))
            x += btnW + gap
        }
    }
}
