import AppKit

// Command-line helpers (used to build the README assets):
//   AntigravityBar --list-widgets                         markdown table of every widget
//   AntigravityBar --render-preview <dir> [--config f]    one PNG per page, demo data
//   AntigravityBar --render-frames <dir> --page main --seconds 9 --fps 15 [--config f]
let args = CommandLine.arguments
func value(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

// Plan-limit estimate from local history: AntigravityBar --plan
if args.contains("--plan") {
    let u = UsageMonitor()
    let done = DispatchSemaphore(value: 0)
    u.onUpdate = { done.signal() }
    u.refresh(full: args.contains("--full"))   // --plan --full: recount everything from scratch
    while done.wait(timeout: .now() + 0.1) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let f = DateFormatter(); f.dateFormat = "EEE h:mm a"
    for (name, w) in [("5-hour", u.snapshot.five), ("week", u.snapshot.seven)] {
        print("\(name): active=\(w.active) pct=\(w.pct.map { String(format: "%.0f%%", $0) } ?? "n/a")\(w.approx ? " (approx)" : "") source=\(w.source)\(w.seen.map { " seen=" + Fmt.ago(Date().timeIntervalSince($0)) } ?? "") weighted=\(Fmt.tokens(Int64(w.tokens))) reset=\(w.reset.map { f.string(from: $0) } ?? "—")")
    }
    exit(0)
}

// What the Claude panel would show right now: AntigravityBar --sessions
if args.contains("--sessions") {
    let m = AntigravityMonitor()
    m.wantActivityUntil = Clock.t() + 10
    m.poll()
    for r in m.rows {
        print("[\(r.kind)] \(r.project) · \(r.name.isEmpty ? "-" : r.name) (pid \(r.pid), \(r.surface))")
        print("    asked: \(r.task.isEmpty ? "-" : r.task)")
        print("    now:   \(r.now.isEmpty ? "-" : r.now)")
    }
    print(m.summary(now: Date()).subtitle)
    exit(0)
}

// Exact quota from `agy usage --json`: AntigravityBar --quota
if args.contains("--quota") {
    let q = QuotaService()
    let done = DispatchSemaphore(value: 0)
    q.onUpdate = { done.signal() }
    q.refresh()
    while done.wait(timeout: .now() + 0.1) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let snap = q.snapshot
    let f = DateFormatter(); f.dateFormat = "EEE h:mm a"
    for g in [snap.gemini, snap.thirdParty].compactMap({ $0 }) {
        print("\(g.name):")
        if let b5 = g.fiveHour { print("  5h:     used=\(Int(b5.usedPct.rounded()))% (rem=\(Int(b5.remainingPct.rounded()))%) reset=\(b5.resetAt.map { f.string(from: $0) } ?? "—")") }
        if let b7 = g.weekly { print("  weekly: used=\(Int(b7.usedPct.rounded()))% (rem=\(Int(b7.remainingPct.rounded()))%) reset=\(b7.resetAt.map { f.string(from: $0) } ?? "—")") }
    }
    exit(snap.ready ? 0 : 1)
}

if args.contains("--selftest") {
    exit(SelfTest.run())
}

if args.contains("--list-widgets") {
    print("| Widget | What it does |\n|---|---|")
    for w in Registry.all { print("| `\(w.name)` | \(w.summary) |") }
    exit(0)
}

// App icon: Agy on a dark squircle.
if let out = value("--render-icon") {
    _ = NSApplication.shared
    let size: CGFloat = 1024
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)
    let ctx = g.cgContext
    ctx.translateBy(x: 0, y: size); ctx.scaleBy(x: 1, y: -1)
    let r = NSRect(x: 100, y: 100, width: 824, height: 824)
    NSGradient(colors: [Theme.rgb(0x152038), Theme.rgb(0x0B101C)])?.draw(in: NSBezierPath(roundedRect: r, xRadius: 185, yRadius: 185), angle: 90)
    let c = Agy()
    let p: CGFloat = 40
    c.draw(ctx: ctx, origin: CGPoint(x: (size - 16 * p) / 2, y: (size - 10 * p) / 2 + 20), p: p, t: 0)
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    exit(0)
}

// GitHub social preview (1280×640): AntigravityBar --render-social out.png --bar docs/img/main.png
if let out = value("--render-social") {
    _ = NSApplication.shared
    let W = 1280, H = 640
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = g.cgContext
    ctx.translateBy(x: 0, y: CGFloat(H)); ctx.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    NSGradient(colors: [Theme.rgb(0x121A2E), Theme.rgb(0x080C16)])?.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: 90)
    // Agy
    let c = Agy(); c.mood = .idle
    c.draw(ctx: ctx, origin: CGPoint(x: 100, y: 110), p: 16, t: 0)
    drawText("AntigravityBar", font: .systemFont(ofSize: 92, weight: .heavy), color: Theme.starlight, in: NSRect(x: 400, y: 96, width: 860, height: 110))
    drawText("Antigravity & agy CLI on your MacBook Touch Bar & notch", font: .systemFont(ofSize: 36, weight: .semibold), color: Theme.cosmicLight,
             in: NSRect(x: 404, y: 212, width: 860, height: 46))
    drawText("Agy · done alerts · plan limits · music · 48 widgets · 100% local", font: .systemFont(ofSize: 25, weight: .medium),
             color: Theme.dim, in: NSRect(x: 404, y: 268, width: 860, height: 34))
    // the bar itself, framed like the hardware
    if let barPath = value("--bar"), let bar = NSImage(contentsOfFile: barPath) {
        let r = NSRect(x: 40, y: 430, width: 1200, height: 1200 * 30 / 1004)
        NSColor.black.setFill()
        NSBezierPath(roundedRect: r.insetBy(dx: -14, dy: -14), xRadius: 18, yRadius: 18).fill()
        bar.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }
    drawText("Free & open source  ·  github.com/DouglasTeyh/antigravity-touch-bar", font: .systemFont(ofSize: 22, weight: .medium),
             color: Theme.faint.withAlphaComponent(0.6), in: NSRect(x: 0, y: 560, width: W, height: 30), align: .center)
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    exit(0)
}

// Notch-island previews over a fake MacBook menu bar: AntigravityBar --render-island <dir>
if let dir = value("--render-island") {
    _ = NSApplication.shared
    Clock.demoTime = 3.0
    let env = Env()
    env.system.demo(3); env.network.demo(3); env.media.demo()
    let island = IslandController(env: env, config: [:], simulate: true)
    let W: CGFloat = 900, notchW: CGFloat = 200, notchH: CGFloat = 32
    let shots: [(String, IslandController.State, IslandController.PeekKind, Double)] = [
        ("island-collapsed", .collapsed, .antigravity, 1.0), ("island-done", .peek, .antigravity, 4.5),
        ("island-attention", .peek, .antigravity, 7.5), ("island-music", .peek, .music, 1.0), ("island-expanded", .expanded, .antigravity, 1.0),
        ("island-panel-claude", .panel, .antigravity, 1.0), ("island-panel-usage", .panel, .antigravity, 1.0),
    ]
    for (name, st, kind, t) in shots {
        Clock.demoTime = t
        island.setNotchForPreview(NSSize(width: notchW, height: notchH))
        if st == .panel { island.showPanel(name.hasSuffix("usage") ? "usage" : "claude") }
        let (img, sz) = island.snapshot(st, peek: kind)
        let W: CGFloat = max(W, sz.width + 40)
        let H: CGFloat = max(230, sz.height + 40)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * 2), pixelsHigh: Int(H * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: W, height: H)
        NSGraphicsContext.saveGraphicsState()
        let g = NSGraphicsContext(bitmapImageRep: rep)!
        g.cgContext.translateBy(x: 0, y: H); g.cgContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)
        // wallpaper + menu bar
        NSGradient(colors: [Theme.rgb(0x3B2A5C), Theme.rgb(0x1E3A5F), Theme.rgb(0x0F2027)])?.draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -70)
        NSColor(white: 0, alpha: 0.35).setFill(); NSRect(x: 0, y: 0, width: W, height: notchH).fill()
        drawText("  Finder   File   Edit   View   Go   Window   Help", font: .systemFont(ofSize: 13, weight: .semibold), color: .white,
                 in: NSRect(x: 8, y: 7, width: 340, height: 18))
        drawText("Mon 9:41", font: .systemFont(ofSize: 13, weight: .medium), color: .white, in: NSRect(x: W - 90, y: 7, width: 80, height: 18), align: .right)
        for (i, sym) in ["magnifyingglass", "wifi", "battery.75"].enumerated() {
            if let im = Theme.symbol(sym, size: 13, weight: .medium, color: .white) {
                im.draw(in: NSRect(x: W - 200 + CGFloat(i) * 34, y: 16 - im.size.height / 2, width: im.size.width, height: im.size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
        }
        img.draw(in: NSRect(x: (W - sz.width) / 2, y: 0, width: sz.width, height: sz.height), from: .zero, operation: .sourceOver,
                 fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        print("wrote \(dir)/\(name).png")
    }
    exit(0)
}

// Intro animation frames: AntigravityBar --render-boot <dir> [--fps 20]
if let dir = value("--render-boot") {
    _ = NSApplication.shared
    Clock.demoTime = 0
    let env = Env()
    env.system.demo(0); env.network.demo(0); env.media.demo()
    let cfgData = value("--config").flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } ?? Data(AppConfig.defaultJSON.utf8)
    let cfg = try! AppConfig.parse(cfgData)
    let boot = BootWidget.make(page: cfg.pages[0], width: 1004, env: env)
    boot.translatesAutoresizingMaskIntoConstraints = true
    boot.frame = NSRect(x: 0, y: 0, width: 1004, height: 30)
    let fps = Double(value("--fps") ?? "20")!
    for i in 0..<Int(boot.total * fps) {
        Clock.demoTime = Double(i) / fps
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2008, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: 1004, height: 30)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.black.setFill(); NSRect(x: 0, y: 0, width: 1004, height: 30).fill()
        NSGraphicsContext.restoreGraphicsState()
        boot.cacheDisplay(in: boot.bounds, to: rep)
        PreviewBar.write(rep, to: String(format: "%@/frame_%04d.png", dir, i))
    }
    print("wrote boot frames")
    exit(0)
}

// Every widget on one sheet, using LIVE data (or --demo): AntigravityBar --contact-sheet out.png [--demo] [--scale 2]
if let out = value("--contact-sheet") {
    _ = NSApplication.shared
    let demo = args.contains("--demo")
    let env = Env()
    if demo { Clock.demoTime = 2; env.system.demo(2); env.network.demo(2); env.media.demo() }
    else { env.antigravity.poll(); env.system.sample(); env.network.sample(); usleep(400_000); env.system.sample(); env.network.sample(); env.media.poll() }
    let items: [WidgetConfig] = Registry.all.map { w in
        var o: [String: Any] = [:]
        switch w.name {
        case "script": o = ["command": "echo hello", "symbol": "terminal"]
        case "app": o = ["app": "com.apple.finder"]
        case "page": o = ["target": "tools"]
        case "spacer": o = ["width": 20]
        case "brightness", "volume", "keyboard-light": o = ["width": 160]
        case "fkeys": o = ["width": 600]
        default: break
        }
        return WidgetConfig(type: w.name, options: o)
    }
    let widgets = items.compactMap { Registry.make($0, env: env) }
    // let async fetches (script/weather/crypto/adapter) land
    widgets.forEach { $0.update() }
    let until = Date().addingTimeInterval(demo ? 0 : 2.5)
    while Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let rowH: CGFloat = 38, labelW: CGFloat = 130
    let W = labelW + 620, H = CGFloat(widgets.count) * rowH + 10
    let scale: CGFloat = 2
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale), bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    let container = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
    NSGraphicsContext.saveGraphicsState()
    let g = NSGraphicsContext(bitmapImageRep: rep)!
    g.cgContext.translateBy(x: 0, y: H); g.cgContext.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g.cgContext, flipped: true)
    NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
    for (i, w) in widgets.enumerated() {
        let y = 5 + CGFloat(i) * rowH
        drawText(w.config.type, font: Theme.mono(11, .medium), color: Theme.dim, in: NSRect(x: 8, y: y + 9, width: labelW - 10, height: 15))
        w.translatesAutoresizingMaskIntoConstraints = true
        w.frame = NSRect(x: 0, y: 0, width: w.fixedWidth, height: 30)
        container.addSubview(w)
        w.update(); w.animate(frame: 1)
        let wr = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w.fixedWidth * scale), pixelsHigh: Int(30 * scale), bitsPerSample: 8,
                                  samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        wr.size = NSSize(width: w.fixedWidth, height: 30)
        w.subviews.forEach { $0.needsDisplay = true }
        w.cacheDisplay(in: w.bounds, to: wr)
        let img = NSImage(size: wr.size); img.addRepresentation(wr)
        img.draw(in: NSRect(x: labelW, y: y, width: w.fixedWidth, height: 30), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    print("wrote \(out) (\(widgets.count) widgets)")
    exit(0)
}

// Expanded panels (what a tap opens): AntigravityBar --render-panel <dir>  → usage.png time.png dj.png system.png
if let dir = value("--render-panel") {
    _ = NSApplication.shared
    Clock.demoTime = 0
    for kind in ["usage", "time", "dj", "system", "antigravity"] {
        let items = [WidgetConfig(type: "page", options: ["target": "__back", "symbol": "xmark"])] + AppDelegate.panelItems(kind, escW: 0)
        let bar = PreviewBar(page: PageConfig(name: kind, items: items), env: Env())
        var rep = bar.render(at: 0)
        for i in 1...36 { rep = bar.render(at: Double(i) / 30) }
        PreviewBar.write(rep, to: "\(dir)/panel-\(kind).png")
        print("wrote \(dir)/panel-\(kind).png")
    }
    exit(0)
}

// Every Agy mood in a grid: AntigravityBar --render-moods out.png
if let out = value("--render-moods") {
    _ = NSApplication.shared
    let moods: [(String, Agy.Mood)] = [("idle", .idle), ("working", .working), ("happy", .happy), ("attention", .attention),
        ("sleepy", .sleepy), ("love", .love), ("worried", .worried), ("dance", .dance), ("cool", .cool), ("wave", .wave),
        ("dizzy", .dizzy), ("party", .party), ("jam", .jam), ("coffee", .coffee), ("charged", .charged)]
    let cell = NSSize(width: 150, height: 120), cols = 5
    let rows = (moods.count + cols - 1) / cols
    let size = NSSize(width: cell.width * CGFloat(cols), height: cell.height * CGFloat(rows))
    let img = NSImage(size: size, flipped: true) { _ in
        NSColor.black.setFill(); NSRect(origin: .zero, size: size).fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
        for (i, (name, m)) in moods.enumerated() {
            let x = CGFloat(i % cols) * cell.width, y = CGFloat(i / cols) * cell.height
            let c = Agy(); c.mood = m
            Clock.demoTime = 0
            c.draw(ctx: ctx, origin: CGPoint(x: x + 30, y: y + 26), p: 5, t: 0.9)
            drawText(name, font: Theme.font(14, .semibold), color: Theme.dim, in: NSRect(x: x, y: y + 92, width: cell.width, height: 20), align: .center)
        }
        return true
    }
    if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) { PreviewBar.write(rep, to: out) }
    print("wrote \(out)")
    exit(0)
}

if value("--render-preview") != nil || value("--render-frames") != nil {
    _ = NSApplication.shared
    Clock.demoTime = 0
    let cfgData = value("--config").flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } ?? Data(AppConfig.defaultJSON.utf8)
    let cfg = try! AppConfig.parse(cfgData)
    if let a = cfg.accent { Theme.accent = a }
    if let dir = value("--render-preview") {
        for page in cfg.pages {
            let bar = PreviewBar(page: page, env: Env())
            var rep = bar.render(at: 0)
            // advance a little so animations settle into a nice pose
            for i in 1...Int(Double(value("--at") ?? "1.2")! * 30) { rep = bar.render(at: Double(i) / 30) }
            PreviewBar.write(rep, to: "\(dir)/\(page.name).png")
            print("wrote \(dir)/\(page.name).png")
        }
    } else if let dir = value("--render-frames") {
        let name = value("--page") ?? cfg.pages[0].name
        guard let page = cfg.pages.first(where: { $0.name == name }) else { print("no page \(name)"); exit(1) }
        let seconds = Double(value("--seconds") ?? "9")!, fps = Double(value("--fps") ?? "15")!
        let bar = PreviewBar(page: page, env: Env())
        let n = Int(seconds * fps)
        for i in 0..<n {
            let rep = bar.render(at: Double(i) / fps)
            PreviewBar.write(rep, to: String(format: "%@/frame_%04d.png", dir, i))
        }
        print("wrote \(n) frames")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
