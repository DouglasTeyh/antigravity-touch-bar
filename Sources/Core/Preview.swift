import AppKit

/// Renders a page offscreen at Touch Bar resolution (2008×60) with demo data — used to make
/// the README screenshots/GIFs, and handy for designing widgets without touching the real bar.
final class PreviewBar {
    private final class Backdrop: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) { NSColor.black.setFill(); bounds.fill() }
    }

    static let size = NSSize(width: 1004, height: 30)
    let env: Env
    private let container = Backdrop(frame: NSRect(origin: .zero, size: PreviewBar.size))
    private var widgets: [Widget] = []
    private var frame = 0

    init(page: PageConfig, env: Env) {
        self.env = env
        Clock.demoTime = 0
        var fixed: [(Widget?, CGFloat)] = []   // nil = flexible space
        for item in page.items {
            if item.type == "spacer", item.number("width") == nil { fixed.append((nil, 0)); continue }
            guard let w = Registry.make(item, env: env) else { continue }
            fixed.append((w, w.fixedWidth))
        }
        let gap: CGFloat = 8
        let used = fixed.reduce(0) { $0 + $1.1 } + gap * CGFloat(max(0, fixed.count - 1))
        let flexCount = fixed.filter { $0.0 == nil }.count
        let flex = flexCount > 0 ? max(0, (Self.size.width - used) / CGFloat(flexCount)) : 0
        var x: CGFloat = 0
        for (w, width) in fixed {
            if let w {
                w.translatesAutoresizingMaskIntoConstraints = true
                w.frame = NSRect(x: x, y: 0, width: width, height: 30)
                container.addSubview(w)
                widgets.append(w)
                x += width + gap
            } else {
                x += flex + gap
            }
        }
    }

    func render(at t: Double, scale: CGFloat = 2) -> NSBitmapImageRep {
        Clock.demoTime = t
        env.system.demo(t)
        env.network.demo(t)
        env.media.demo()
        frame += 1
        for w in widgets {
            w.update()
            w.animate(frame: frame)
            w.needsDisplay = true
            w.subviews.forEach { $0.needsDisplay = true }
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(1004 * scale), pixelsHigh: Int(30 * scale), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = Self.size
        container.cacheDisplay(in: container.bounds, to: rep)
        return rep
    }

    static func write(_ rep: NSBitmapImageRep, to path: String) {
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
