import AppKit

/// "Dynamic Island" mode for Macs without a Touch Bar (2021+ MacBooks with a notch, or any Mac).
///
///  • collapsed — hugs the notch; small "wings" show Agy + what Claude/music is doing
///  • peek      — drops down for a few seconds when a prompt finishes, Claude needs you, or the song changes
///  • expanded  — hover the notch: rows of regular AntigravityBar widgets you can click (configurable)
///
/// Uses the exact same widgets as the Touch Bar, driven by mouse instead of touch.
final class IslandController {
    enum State { case collapsed, peek, expanded, panel }
    enum PeekKind { case antigravity, music }

    let env: Env
    private let cfg: [String: Any]
    private let panel: NSPanel
    private let view: IslandView
    private let screen: NSScreen
    private(set) var notch: NSSize
    let realNotch: Bool

    private(set) var state = State.collapsed
    private var peekKind = PeekKind.antigravity
    private var peekUntil = 0.0
    private var hovering = false
    private var pendingHover: DispatchWorkItem?
    private var timer: Timer?
    private var frameCount = 0
    private var lastSecond = 0.0

    private var rows: [[Widget]] = []
    private var panelWidget: Widget?
    private(set) var panelKind = ""
    private var mouseNearPanel = false     // the pointer has been on/near the panel since it opened
    private var farSince: Double?
    private let peekAgy: Widget
    private let peekMusic: Widget

    static let ear: CGFloat = 8
    static let pad: CGFloat = 14
    static let gap: CGFloat = 8

    static var defaultRows: [[Any]] {
        [
            [["type": "antigravity", "width": 492]],
            [["type": "now-playing", "width": 232], ["type": "media-controls", "width": 104], ["type": "output-device", "width": 140]],
            [["type": "stats", "width": 100], ["type": "pomodoro", "width": 90], ["type": "battery", "width": 98],
             ["type": "caffeinate", "width": 60, "label": ""], ["type": "mic-mute", "width": 52, "label": ""],
             ["type": "dark-mode", "width": 52, "label": ""]],
        ]
    }

    init(env: Env, config: [String: Any], simulate: Bool = false) {
        self.env = env
        self.cfg = config
        if !simulate, let (s, size) = Self.findNotch() {
            screen = s; notch = size; realNotch = true
        } else {
            screen = NSScreen.main ?? NSScreen.screens[0]
            let menuBar = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            notch = NSSize(width: 190, height: menuBar)
            realNotch = false
        }

        view = IslandView(frame: .zero)
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = view

        let inner = 520 - 2 * Self.pad
        peekAgy = Registry.make(WidgetConfig(type: "antigravity", options: ["width": inner]), env: env)!
        peekMusic = Registry.make(WidgetConfig(type: "now-playing", options: ["width": inner]), env: env)!

        let rowSpec = (cfg["rows"] as? [[Any]]) ?? Self.defaultRows
        rows = rowSpec.map { $0.compactMap(WidgetConfig.init).compactMap { Registry.make($0, env: env) } }.filter { !$0.isEmpty }

        view.controller = self
        for w in [peekAgy, peekMusic] + rows.flatMap({ $0 }) {
            w.translatesAutoresizingMaskIntoConstraints = true
            w.isHidden = true
            view.addSubview(w)
        }
    }

    func setNotchForPreview(_ s: NSSize) { notch = s }

    static func findNotch() -> (NSScreen, NSSize)? {
        for s in NSScreen.screens {
            if #available(macOS 12.0, *), s.safeAreaInsets.top > 0,
               let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
                return (s, NSSize(width: s.frame.width - l.width - r.width, height: s.safeAreaInsets.top))
            }
        }
        return nil
    }

    func show() {
        apply(.collapsed, animated: false)
        panel.orderFrontRegardless()
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 12, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func hide() {
        timer?.invalidate()
        panel.orderOut(nil)
    }

    // MARK: Events

    func peek(_ kind: PeekKind, seconds: Double = 4) {
        guard (cfg["peek"] as? Bool) != false, state != .expanded else { return }
        peekKind = kind
        peekUntil = Clock.t() + seconds
        apply(.peek)
    }

    /// "hover" (default) opens the rows when the pointer reaches the notch; "click" waits for a click.
    private var opensOnHover: Bool { (cfg["open"] as? String) != "click" }

    func setHover(_ inside: Bool) {
        hovering = inside
        pendingHover?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.hovering { if self.state != .panel, self.opensOnHover { self.apply(.expanded) } }
            else if self.state == .expanded { self.apply(Clock.t() < self.peekUntil ? .peek : .collapsed) }
            // .panel closes in tick(), once the pointer has really moved away (it often opens shorter than the rows it came from)
        }
        pendingHover = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (inside ? 0.08 : 0.6), execute: work)
    }

    /// Click on the island outside a widget: open it (click mode), or jump to the Claude session that needs you.
    func clicked() {
        if state == .expanded || state == .panel { return }          // a gap between widgets: nothing
        if !opensOnHover { apply(.expanded); return }
        let sum = env.antigravity.summary(now: Date()); SystemActions.activateOwner(of: sum.focusPid, surface: sum.focusSurface)
    }

    /// The same expanded views the Touch Bar opens (usage, every Claude session, DJ deck, clock, system),
    /// dropped down from the notch. Closes when the pointer leaves, or after a while untouched.
    func showPanel(_ kind: String) {
        guard let c = AppDelegate.panelItems(kind, escW: 0).first else { return }
        closePanel()
        var opts = c.options
        opts["width"] = panelWidth
        guard let w = Registry.make(WidgetConfig(type: c.type, options: opts), env: env) else { return }
        w.translatesAutoresizingMaskIntoConstraints = true
        view.addSubview(w)
        panelWidget = w
        panelKind = kind
        env.lastTouch = Clock.t()
        mouseNearPanel = false; farSince = nil
        apply(.panel)
    }

    private func closePanel() {
        panelWidget?.removeFromSuperview()
        panelWidget = nil
        panelKind = ""
    }

    private var panelWidth: CGFloat { min(900, screen.frame.width - 60 - 2 * Self.ear - 2 * Self.pad) }

    /// Offscreen render of the island in a given state (for README images and tests).
    func snapshot(_ s: State, peek kind: PeekKind = .antigravity) -> (NSImage, NSSize) {
        peekKind = kind
        state = s
        let sz = size(for: s)
        view.frame = NSRect(origin: .zero, size: sz)
        layoutWidgets(for: s, size: sz)
        for w in view.subviews.compactMap({ $0 as? Widget }) where !w.isHidden {
            w.update(); w.animate(frame: 1); w.needsDisplay = true; w.subviews.forEach { $0.needsDisplay = true }
        }
        view.needsDisplay = true
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        rep.size = sz
        let hi = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sz.width * 2), pixelsHigh: Int(sz.height * 2), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        hi.size = sz
        view.cacheDisplay(in: view.bounds, to: hi)
        let img = NSImage(size: sz)
        img.addRepresentation(hi)
        _ = rep
        return (img, sz)
    }

    /// Test hook: deliver a real mouse-down/up through AppKit's event system to a widget in the island.
    func testClick(widget type: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            guard let w = rows.flatMap({ $0 }).first(where: { $0.config.type == type }) else { return }
            let p = w.convert(NSPoint(x: w.bounds.midX, y: w.bounds.midY), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                    NSApp.sendEvent(e)
                }
            }
            // write what the island looks like now (works even if the display is asleep)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                let (img, _) = snapshot(.expanded)
                if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: NSTemporaryDirectory() + "antigravitybar-island-click.png"))
                }
            }
        }
    }

    /// For demos/tests: force a state.
    func force(_ s: State, peek kind: PeekKind = .antigravity) {
        if s == .peek { peekKind = kind; peekUntil = Clock.t() + 3600 } else { peekUntil = 0 }
        apply(s)
    }

    // MARK: Layout

    var wingsVisible: Bool {
        switch cfg["wings"] as? String {
        case "always": return true
        case "never": return false
        default:
            let k = env.antigravity.summary(now: Date()).kind
            return k != .idle || env.media.track?.playing == true
        }
    }

    private var wing: CGFloat { wingsVisible ? max(34, notch.height * 1.2) : 0 }

    func size(for s: State) -> NSSize {
        let e = Self.ear
        switch s {
        case .collapsed:
            // No hardware notch (older Mac, or the lid is closed): a slimmer black notch stands in for one.
            let base = realNotch ? notch.width : 150
            return NSSize(width: base + 2 * wing + 2 * e, height: notch.height)
        case .peek:
            return NSSize(width: 520 + 2 * e, height: notch.height + 30 + 16)
        case .expanded:
            let n = CGFloat(rows.count)
            return NSSize(width: 520 + 2 * e, height: notch.height + 10 + n * 30 + max(0, n - 1) * Self.gap + 14)
        case .panel:
            return NSSize(width: panelWidth + 2 * Self.pad + 2 * e, height: notch.height + 10 + 30 + 14)
        }
    }

    private func frame(for s: State) -> NSRect {
        let sz = size(for: s)
        let top = screen.frame.maxY
        let midX = realNotch ? screen.frame.minX + (screen.auxiliaryTopLeftArea?.width ?? 0) + notch.width / 2 : screen.frame.midX
        return NSRect(x: (midX - sz.width / 2).rounded(), y: top - sz.height, width: sz.width, height: sz.height)
    }

    private func apply(_ s: State, animated: Bool = true) {
        state = s
        let target = frame(for: s)
        layoutWidgets(for: s, size: target.size)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = s == .collapsed ? 0.22 : 0.3
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1.06)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
        view.needsDisplay = true
    }

    private func layoutWidgets(for s: State, size: NSSize) {
        let e = Self.ear, p = Self.pad
        let all = [peekAgy, peekMusic] + rows.flatMap { $0 }
        all.forEach { $0.isHidden = true }
        if s != .panel { closePanel() }
        switch s {
        case .collapsed:
            break
        case .panel:
            if let w = panelWidget {
                w.frame = NSRect(x: e + p, y: notch.height + 10, width: size.width - 2 * e - 2 * p, height: 30)
                w.isHidden = false
                w.update()
            }
        case .peek:
            let w = peekKind == .antigravity ? peekAgy : peekMusic
            w.frame = NSRect(x: e + p, y: notch.height + 6, width: size.width - 2 * e - 2 * p, height: 30)
            w.isHidden = false
            w.update()
        case .expanded:
            var y = notch.height + 10
            for row in rows {
                var x = e + p
                for w in row {
                    w.frame = NSRect(x: x, y: y, width: w.fixedWidth, height: 30)
                    w.isHidden = false
                    w.update()
                    x += w.fixedWidth + Self.gap
                }
                y += 30 + Self.gap
            }
        }
    }

    // MARK: Tick

    private func tick() {
        frameCount &+= 1
        let t = Clock.t()
        if state == .peek, t > peekUntil, !hovering { apply(.collapsed) }
        if state == .panel {
            let near = hovering || panel.frame.insetBy(dx: -40, dy: -90).contains(NSEvent.mouseLocation)
            if near { mouseNearPanel = true; farSince = nil } else if mouseNearPanel { farSince = farSince ?? t }
            let movedAway = farSince.map { t - $0 > 0.6 } ?? false
            let untouched = !near && t - env.lastTouch > env.prefs.panelSeconds && !env.recountingUsage
            if movedAway || untouched { apply(Clock.t() < peekUntil ? .peek : .collapsed) }
        }
        // keep the collapsed width in sync with whether the wings have something to show
        if state == .collapsed, abs(panel.frame.width - frame(for: .collapsed).width) > 0.5 { apply(.collapsed) }

        let visible = view.subviews.compactMap { $0 as? Widget }.filter { !$0.isHidden }
        let second = t - lastSecond >= 1
        if second { lastSecond = t; visible.forEach { $0.update() } }
        for w in visible where w.wantsAnimation { w.animate(frame: frameCount) }
        if state != .expanded, wingsVisible || state == .peek { view.needsDisplay = true }   // wings animate
    }
}

/// Draws the island shape (with the concave "ears" that make it look like it grows out of the notch)
/// and, when collapsed, the wings: mini Agy on the left, live status on the right.
final class IslandView: NSView {
    weak var controller: IslandController?
    private let agy = Agy()
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { controller?.setHover(true) }
    override func mouseExited(with event: NSEvent) { controller?.setHover(false) }

    /// Clicking the island itself (not a widget): open it, or jump to the Claude session that needs you.
    override func mouseUp(with event: NSEvent) { controller?.clicked() }

    static func shape(in r: NSRect, ear e: CGFloat, radius: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let w = r.width, h = r.height
        let rad = min(radius, (h) / 2, (w - 2 * e) / 2)
        p.move(to: NSPoint(x: 0, y: 0))
        p.curve(to: NSPoint(x: e, y: e), controlPoint1: NSPoint(x: e * 0.6, y: 0), controlPoint2: NSPoint(x: e, y: e * 0.4))
        p.line(to: NSPoint(x: e, y: h - rad))
        p.curve(to: NSPoint(x: e + rad, y: h), controlPoint1: NSPoint(x: e, y: h - rad * 0.45), controlPoint2: NSPoint(x: e + rad * 0.45, y: h))
        p.line(to: NSPoint(x: w - e - rad, y: h))
        p.curve(to: NSPoint(x: w - e, y: h - rad), controlPoint1: NSPoint(x: w - e - rad * 0.45, y: h), controlPoint2: NSPoint(x: w - e, y: h - rad * 0.45))
        p.line(to: NSPoint(x: w - e, y: e))
        p.curve(to: NSPoint(x: w, y: 0), controlPoint1: NSPoint(x: w - e, y: e * 0.4), controlPoint2: NSPoint(x: w - e * 0.6, y: 0))
        p.close()
        return p
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = controller, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let radius: CGFloat = c.state == .collapsed ? 10 : 22

        NSColor.black.setFill()
        Self.shape(in: bounds, ear: IslandController.ear, radius: radius).fill()
        guard c.state == .collapsed, c.wingsVisible else { return }

        // Left wing: Agy
        let s = c.env.antigravity.summary(now: Clock.date())
        switch s.kind {
        case .attention: agy.mood = .attention
        case .done: agy.mood = s.celebrate ? .happy : .idle
        case .working: agy.mood = .working
        case .idle: agy.mood = c.env.media.track?.playing == true ? .dance : (s.sleepy ? .sleepy : .idle)
        }
        let h = c.notch.height
        let p = max(1, (h * 0.6 / 10 * 2).rounded() / 2)
        agy.draw(ctx: ctx, origin: CGPoint(x: IslandController.ear + 8, y: ((h - 10 * p) / 2).rounded()), p: p)

        // Right wing: status
        let rightX = bounds.width - IslandController.ear - 8
        let mid = h / 2
        let t = Clock.t()
        switch s.kind {
        case .working:
            let glyphs = ["·", "✧", "✦", "❖", "✦", "✧"]
            let g = glyphs[Int(t * 8) % glyphs.count]
            drawText(g, font: Theme.font(h * 0.42, .bold), color: Theme.accent, in: NSRect(x: rightX - 14, y: mid - h * 0.32, width: 16, height: h * 0.7), align: .center)
        case .done:
            drawText("✓", font: Theme.font(h * 0.45, .heavy), color: Theme.green, in: NSRect(x: rightX - 16, y: mid - h * 0.3, width: 16, height: h * 0.7), align: .center)
        case .attention:
            let a = 0.6 + 0.4 * CGFloat(sin(t * 6))
            Theme.amber.withAlphaComponent(a).setFill()
            let d = h * 0.42
            NSBezierPath(ovalIn: NSRect(x: rightX - d, y: mid - d / 2, width: d, height: d)).fill()
            drawText("!", font: Theme.font(d * 0.8, .heavy), color: Theme.ink, in: NSRect(x: rightX - d, y: mid - d * 0.52, width: d, height: d), align: .center)
        case .idle:
            if c.env.media.track?.playing == true {
                for i in 0..<4 {
                    let lv = 0.3 + 0.7 * abs(sin(t * (3 + Double(i) * 0.7) + Double(i)))
                    let bh = CGFloat(lv) * h * 0.45
                    Theme.accent.setFill()
                    NSBezierPath(roundedRect: NSRect(x: rightX - 18 + CGFloat(i) * 4.5, y: mid + h * 0.22 - bh, width: 2.8, height: bh), xRadius: 1.2, yRadius: 1.2).fill()
                }
            }
        }
    }
}
