import AppKit

// MARK: - Button base

/// Icon + optional label button. Config: symbol (SF Symbol), label ("" hides it), emoji, color, activeColor.
class IconButtonWidget: Widget {
    override class var defaultWidth: CGFloat { 66 }
    var defaultSymbol: String { "circle" }
    var defaultLabel: String? { nil }
    var customImage: NSImage? { nil }
    var isActive: Bool { false }
    var activeColor: NSColor { config.color("activeColor") ?? Theme.accent }

    var label: String? {
        if let l = config.string("label") { return l.isEmpty ? nil : l }
        return defaultLabel
    }

    override func tapped(at p: NSPoint) {
        super.tapped(at: p)
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let active = isActive
        panel(color: active ? activeColor.withAlphaComponent(pressed ? 1 : 0.88) : nil)
        let fg = active ? Theme.ink : (config.color("color") ?? Theme.text)
        let labelFont = Theme.font(10.5, .semibold)
        let labelW = label.map { textWidth($0, font: labelFont) + 5 } ?? 0

        var glyphW: CGFloat = 0
        var drawGlyph: (CGFloat) -> Void = { _ in }
        if let emoji = config.string("emoji") {
            let f = Theme.font(14)
            glyphW = textWidth(emoji, font: f)
            drawGlyph = { x in drawText(emoji, font: f, color: .white, in: NSRect(x: x, y: 5.5, width: glyphW + 2, height: 20)) }
        } else if let img = customImage {
            glyphW = img.size.width
            drawGlyph = { x in self.image(img, in: NSRect(x: x, y: 15 - img.size.height / 2, width: img.size.width, height: img.size.height)) }
        } else if let img = Theme.symbol(config.string("symbol") ?? defaultSymbol, size: 12.5, weight: .semibold, color: fg) {
            glyphW = img.size.width
            drawGlyph = { x in self.image(img, in: NSRect(x: x, y: 15 - img.size.height / 2, width: img.size.width, height: img.size.height)) }
        }
        let x0 = ((bounds.width - glyphW - labelW) / 2).rounded()
        drawGlyph(x0)
        if let label {
            drawText(label, font: labelFont, color: fg, in: NSRect(x: x0 + glyphW + 5, y: 7.5, width: bounds.width, height: 15))
        }
    }
}

/// `button` — fully custom: { "type": "button", "symbol": "globe", "label": "Antigravity", "tap": "url:https://antigravity.google" }
final class ButtonWidget: IconButtonWidget {
    override var defaultSymbol: String { "star.fill" }
}

// MARK: - Sliders

/// Brightness / volume / keyboard light.
///  • "style": "slider"  — drag anywhere to set; tap the icon for the alt action (mute).
///  • "style": "compact" — like the stock Control Strip: TAP opens a full-width slider panel,
///    press-and-slide adjusts in place, HOLD runs the alt action (mute / Night Shift).
class SliderWidget: Widget {
    var value: Float = 0.5
    private var dragging = false
    private var moved = false
    private var held = false
    private var startX: CGFloat = 0
    private var startValue: Float = 0
    private var holdWork: DispatchWorkItem?
    private var lastWrite = -100.0
    var compact: Bool { config.string("style") == "compact" }
    override class var defaultWidth: CGFloat { 104 }

    // overrides
    var panelKind: String? { nil }               // which panel a compact tap opens
    func read() -> Float? { nil }
    func write(_ v: Float) {}
    func symbol(for v: Float) -> String { "circle" }
    var title: String { "" }
    var tint: NSColor { Theme.starlight }
    var muted: Bool { false }
    func altAction() {}                          // icon tap (slider) / hold (compact)
    var altActive: Bool { false }
    /// Compact style: what a tap and a hold do. Default: tap opens the full-width panel, hold runs the alt action.
    func compactTap() { guard let k = panelKind, env.app?.expand(k) == true else { altAction(); return } }   // no panel / no Touch Bar: alt action
    func compactHold() { altAction() }

    required init(config: WidgetConfig, env: Env) {
        var c = config
        if c.number("width") == nil, c.string("style") == "compact" {
            var o = c.options; o["width"] = 50; c = WidgetConfig(type: c.type, options: o)
        }
        super.init(config: c, env: env)
        value = read() ?? 0.5
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func update() {
        guard !dragging, !Clock.isDemo, Clock.t() - lastWrite > 2.5, let v = read() else { needsDisplay = true; return }
        value = v
        needsDisplay = true
    }

    // The base class's tap/swipe/hold detection is replaced by slider-specific handling.
    override func touchDown(_ p: NSPoint) {
        startX = p.x; startValue = value; moved = false; held = false
        if compact {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.pressed, !self.moved else { return }
                self.held = true
                self.compactHold()
                self.needsDisplay = true
            }
            holdWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        } else if p.x > 28 {
            dragging = true
            setAbsolute(p.x)
        }
    }

    override func touchMoved(_ p: NSPoint) {
        if abs(p.x - startX) > 3 { moved = true; dragging = true; holdWork?.cancel() }
        guard dragging else { return }
        if compact { set(startValue + Float((p.x - startX) / 150)) } else { setAbsolute(p.x) }
    }

    override func touchUp(_ p: NSPoint?) {
        holdWork?.cancel()
        defer { dragging = false; needsDisplay = true }
        guard p != nil, !moved, !held else { return }
        if compact {
            compactTap()
        } else if startX <= 28 {
            altAction()
        }
    }

    override func tapped(at p: NSPoint) {}
    override func swiped(_ dx: CGFloat) {}
    override func longPressed() -> Bool { true }   // sliders handle their own touches

    private func setAbsolute(_ x: CGFloat) { set(Float((x - 28) / (bounds.width - 40))) }
    private func set(_ v: Float) {
        value = min(1, max(0, v))
        lastWrite = Clock.t()
        write(value)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        let shown: Float = muted ? 0 : value
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: bounds, xRadius: 6.5, yRadius: 6.5).addClip()
        if compact {
            tint.withAlphaComponent(dragging ? 0.45 : 0).setFill()
            NSRect(x: 0, y: 0, width: bounds.width * CGFloat(shown), height: 30).fill()
            tint.setFill()
            NSRect(x: 0, y: 27.5, width: bounds.width * CGFloat(shown), height: 2.5).fill()
        } else {
            let track = NSRect(x: 28, y: 0, width: bounds.width - 40, height: 30)
            tint.withAlphaComponent(dragging ? 0.5 : 0.3).setFill()
            NSRect(x: 0, y: 0, width: track.minX + track.width * CGFloat(shown), height: 30).fill()
            if shown > 0.005 {
                tint.setFill()
                NSRect(x: track.minX + track.width * CGFloat(shown) - 1.5, y: 0, width: 2, height: 30).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let sym = symbol(for: muted ? 0 : value)
        let iconColor = muted ? Theme.dim : (altActive ? Theme.amber : Theme.text)
        let pct = muted ? "mute" : "\(Int((value * 100).rounded()))%"
        if compact {
            if dragging {
                drawText(pct, font: Theme.mono(11.5, .bold), color: Theme.text, in: NSRect(x: 0, y: 7, width: bounds.width, height: 16), align: .center)
            } else {
                icon(sym, size: 13, color: iconColor, at: NSPoint(x: bounds.midX, y: 14))
            }
        } else {
            icon(sym, size: 12, color: iconColor, at: NSPoint(x: 15, y: 15))
            let wide = bounds.width > 240
            if wide, !title.isEmpty {
                drawText(title, font: Theme.font(10, .semibold), color: Theme.dim, in: NSRect(x: 32, y: 8.5, width: 120, height: 14))
            }
            drawText(pct, font: Theme.mono(wide ? 11 : 9.5, .semibold), color: dragging || wide ? Theme.text : Theme.dim,
                     in: NSRect(x: bounds.width - 48, y: wide ? 8 : 8.5, width: 41, height: 15), align: .right)
        }
    }
}

final class BrightnessWidget: SliderWidget {
    override var panelKind: String? { "brightness" }
    override var title: String { "Brightness" }
    override func read() -> Float? { Clock.isDemo ? 0.7 : Brightness.get() }
    override func write(_ v: Float) { Brightness.set(max(0.01, v)) }
    override func symbol(for v: Float) -> String { v < 0.35 ? "sun.min.fill" : "sun.max.fill" }
    override var tint: NSColor { Theme.amber }
    override func altAction() { if NightShift.available { NightShift.set(!NightShift.isOn) } }
    override var altActive: Bool { !Clock.isDemo && NightShift.isOn }
}

final class VolumeWidget: SliderWidget {
    override var panelKind: String? { "dj" }
    override var title: String { "Volume" }
    override func read() -> Float? { Clock.isDemo ? 0.45 : Volume.get() }
    override func write(_ v: Float) { Volume.set(v) }
    override var muted: Bool { !Clock.isDemo && Volume.isMuted }
    override func altAction() { Volume.setMuted(!Volume.isMuted); needsDisplay = true }
    /// Tap mutes / unmutes (like the mute key); hold (or slide) for the DJ deck with the full volume fader.
    override func compactTap() { altAction() }
    override func compactHold() { env.app?.expand("dj") }
    override func symbol(for v: Float) -> String {
        if v < 0.01 { return "speaker.slash.fill" }
        return v < 0.34 ? "speaker.wave.1.fill" : (v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill")
    }
}

final class KeyboardLightWidget: SliderWidget {
    override var title: String { "Keyboard light" }
    override func read() -> Float? { Clock.isDemo ? 0.4 : KeyboardLight.get() }
    override func write(_ v: Float) { KeyboardLight.set(v) }
    override func symbol(for v: Float) -> String { "keyboard" }
    override var tint: NSColor { Theme.blue }
    override func altAction() { value = value > 0.01 ? 0 : 0.5; KeyboardLight.set(value); needsDisplay = true }
}

/// Tap toggles Night Shift (warmer, less blue screen colors — easier on the eyes at night).
final class NightShiftWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 112 }
    override var defaultSymbol: String { isActive ? "moon.fill" : "moon" }
    override var defaultLabel: String? { "Night Shift" }
    override var isActive: Bool { Clock.isDemo ? Demo.nightShift : NightShift.isOn }
    override var activeColor: NSColor { Theme.amber }
    override func defaultTap(at p: NSPoint) { NightShift.set(!NightShift.isOn) }
}

/// Shows the current sound output; tap cycles through outputs (speakers, headphones, AirPods, displays…).
final class OutputDeviceWidget: Widget {
    override class var defaultWidth: CGFloat { 160 }
    private var name = "Speakers"
    private var count = 1

    override func update() {
        if Clock.isDemo { name = "AirPods Pro"; count = 3; needsDisplay = true; return }
        if let cur = AudioDevices.current {
            // "MacBook Pro Speakers" → "Speakers": the Mac's own name doesn't fit and says nothing
            name = AudioDevices.name(cur)
            for pre in ["MacBook Pro ", "MacBook Air ", "MacBook ", "Mac mini ", "Mac Studio ", "iMac "] where name.hasPrefix(pre) { name = String(name.dropFirst(pre.count)); break }
        }
        count = AudioDevices.outputs.count
        needsDisplay = true
    }

    override func defaultTap(at p: NSPoint) {
        let outs = AudioDevices.outputs
        guard outs.count > 1 else { return }
        let i = outs.firstIndex { $0.id == AudioDevices.current } ?? -1
        AudioDevices.setCurrent(outs[(i + 1) % outs.count].id)
        update()
    }

    override func defaultHold() -> Bool { Actions.perform("url:x-apple.systempreferences:com.apple.Sound-Settings.extension", env: env); return true }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        icon(AudioDevices.symbol(for: name), size: 13, color: Theme.text, at: NSPoint(x: 17, y: 15))
        twoLine(name, count > 1 ? "Tap to switch" : "Sound output", x: 32)
    }
}

// MARK: - Toggles & actions

final class MuteWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 44 }
    override var defaultSymbol: String { isActive ? "speaker.slash.fill" : "speaker.wave.2.fill" }
    override var isActive: Bool { Volume.isMuted }
    override var activeColor: NSColor { Theme.red }
    override func defaultTap(at p: NSPoint) { Volume.setMuted(!Volume.isMuted) }
}

final class MicMuteWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 66 }
    override var defaultSymbol: String { isActive ? "mic.slash.fill" : "mic.fill" }
    override var defaultLabel: String? { "Mic" }
    override var isActive: Bool { !Clock.isDemo && Volume.micMuted }
    override var activeColor: NSColor { Theme.red }
    override func defaultTap(at p: NSPoint) { Volume.setMicMuted(!Volume.micMuted) }
}

/// Tap: stay awake until turned off. Hold: stay awake for 1 hour (shows the countdown).
final class CaffeinateWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 78 }
    override var defaultSymbol: String { "cup.and.saucer.fill" }
    override var defaultLabel: String? {
        if let until = env.caffeine.until, env.caffeine.isOn { return Fmt.countdown(until.timeIntervalSinceNow) }
        return "Awake"
    }
    override var isActive: Bool { env.caffeine.isOn }
    override func defaultTap(at p: NSPoint) { env.caffeine.toggle() }
    override func defaultHold() -> Bool { env.caffeine.start(for: (config.number("holdMinutes") ?? 60) * 60); needsDisplay = true; return true }
}

final class DarkModeWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 68 }
    override var defaultSymbol: String { "circle.lefthalf.filled" }
    override var defaultLabel: String? { "Dark" }
    override var isActive: Bool { SystemActions.isDarkMode }
    override var activeColor: NSColor { Theme.starlight }
    override func defaultTap(at p: NSPoint) { SystemActions.toggleDarkMode() }
}

final class ScreenshotWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 68 }
    override var defaultSymbol: String { "camera.viewfinder" }
    override var defaultLabel: String? { "Shot" }
    override func defaultTap(at p: NSPoint) { SystemActions.screenshot() }
}

final class LockWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 64 }
    override var defaultSymbol: String { "lock.fill" }
    override var defaultLabel: String? { "Lock" }
    override func defaultTap(at p: NSPoint) { SystemActions.lockScreen() }
}

final class SleepDisplayWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 44 }
    override var defaultSymbol: String { "moon.zzz.fill" }
    override func defaultTap(at p: NSPoint) { SystemActions.sleepDisplay() }
}

final class AppKeysWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 88 }
    override var defaultSymbol: String { "rectangle.topthird.inset.filled" }
    override var defaultLabel: String? { "App keys" }
    override func defaultTap(at p: NSPoint) { env.app?.minimize() }
}

// MARK: - Keys

class KeyWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 56 }
    var keys: String { config.string("keys") ?? "esc" }
    override var defaultLabel: String? { config.string("symbol") == nil && config.string("emoji") == nil ? keys : nil }
    override var customImage: NSImage? { config.string("symbol") == nil && config.string("emoji") == nil ? NSImage(size: .zero) : nil }
    override func defaultTap(at p: NSPoint) { Keyboard.press(combo: keys) }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if !Clock.isDemo, !AXIsProcessTrusted() { // needs Accessibility to send keys
            Theme.amber.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.width - 7, y: 3, width: 4, height: 4)).fill()
        }
    }
}

final class EscWidget: KeyWidget {
    override class var defaultWidth: CGFloat { 52 }
    override var keys: String { "esc" }
}

final class FKeysWidget: Widget {
    override class var defaultWidth: CGFloat { 900 }
    private var down: Int?
    private var count: Int { max(1, min(20, Int(config.number("count") ?? 12))) }

    private func index(_ p: NSPoint) -> Int { min(count - 1, max(0, Int(p.x / (bounds.width / CGFloat(count))))) }
    override func touchDown(_ p: NSPoint) { down = index(p); needsDisplay = true }
    override func touchUp(_ p: NSPoint?) { down = nil; needsDisplay = true }
    override func tapped(at p: NSPoint) {
        if let a = config.string("tap") { Actions.perform(a, env: env); return }
        if !AXIsProcessTrusted() { Keyboard.ensureTrusted(); return }
        Keyboard.press(combo: "f\(index(p) + 1)")
    }
    override func swiped(_ dx: CGFloat) {}

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width / CGFloat(count)
        if !Clock.isDemo, !AXIsProcessTrusted() {
            panel()
            drawText("F-keys need Accessibility: tap to allow", font: Theme.font(11, .semibold), color: Theme.amber,
                     in: NSRect(x: 0, y: 8, width: bounds.width, height: 15), align: .center)
            return
        }
        for i in 0..<count {
            let r = NSRect(x: CGFloat(i) * w + 2, y: 0, width: w - 4, height: 30)
            panel(r, color: down == i ? Theme.panelHi : Theme.panel)
            drawText("F\(i + 1)", font: Theme.font(11, .semibold), color: Theme.text, in: NSRect(x: r.minX, y: 8, width: r.width, height: 15), align: .center)
        }
    }
}

// MARK: - Navigation

final class PageWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 32 }
    var target: String { config.string("target") ?? "main" }
    override var defaultSymbol: String {
        switch target {
        case "main": return "chevron.left"
        case "tools": return "square.grid.2x2.fill"
        case "system": return "gauge.medium"
        case "fkeys": return "keyboard"
        case "next": return "chevron.right"
        default: return "ellipsis"
        }
    }
    override func defaultTap(at p: NSPoint) { env.app?.showPage(target) }
}

final class SpacerWidget: Widget {
    override class var defaultWidth: CGFloat { 12 }
    override func draw(_ dirtyRect: NSRect) {}
}

// MARK: - Launchers

final class AppWidget: Widget {
    override class var defaultWidth: CGFloat { 40 }
    private lazy var appURL: URL? = {
        guard let a = config.string("app") else { return nil }
        if a.hasPrefix("/") { return URL(fileURLWithPath: a) }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: a)
            ?? ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
                .map { URL(fileURLWithPath: "\($0)/\(a).app") }
                .first { FileManager.default.fileExists(atPath: $0.path) }
    }()
    private lazy var appIcon: NSImage? = appURL.map { NSWorkspace.shared.icon(forFile: $0.path) }

    override func defaultTap(at p: NSPoint) {
        if let appURL { NSWorkspace.shared.openApplication(at: appURL, configuration: .init()) }
    }

    override func draw(_ dirtyRect: NSRect) {
        if pressed { panel() }
        if let appIcon { image(appIcon, in: NSRect(x: bounds.midX - 12, y: 2, width: 24, height: 24)) }
        if let path = appURL?.path, NSWorkspace.shared.runningApplications.contains(where: { $0.bundleURL?.path == path }) {
            Theme.text.setFill()
            NSBezierPath(ovalIn: NSRect(x: bounds.midX - 1.3, y: 27, width: 2.6, height: 2.6)).fill()
        }
        if appIcon == nil { drawText("?", font: Theme.font(12, .bold), color: Theme.dim, in: bounds.insetBy(dx: 0, dy: 7), align: .center) }
    }
}

final class DockWidget: Widget {
    override class var defaultWidth: CGFloat { 260 }
    private var apps: [NSRunningApplication] = []
    private let slot: CGFloat = 32

    override func update() {
        let me = NSRunningApplication.current
        apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0 != me && $0.icon != nil }
        needsDisplay = true
    }

    override func defaultTap(at p: NSPoint) {
        let i = Int((p.x - 4) / slot)
        guard apps.indices.contains(i), p.x >= 4, 4 + CGFloat(i + 1) * slot <= bounds.width else { return }   // only icons you can see
        apps[i].unhide()
        apps[i].activate()
    }

    override func draw(_ dirtyRect: NSRect) {
        let front = NSWorkspace.shared.frontmostApplication
        for (i, app) in apps.enumerated() {
            let x = 4 + CGFloat(i) * slot
            guard x + slot <= bounds.width, let ic = app.icon else { break }
            image(ic, in: NSRect(x: x + 3, y: 1.5, width: 25, height: 25))
            if app == front {
                Theme.text.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + slot / 2 - 1.3, y: 27, width: 2.6, height: 2.6)).fill()
            }
        }
    }
}

// MARK: - Fan control

/// Compact MacBook fan button; tap opens the full fan-control panel.
final class FanWidget: IconButtonWidget {
    override class var defaultWidth: CGFloat { 50 }
    override var defaultSymbol: String { "fanblades.fill" }
    override var isActive: Bool { FanControl.readFans().contains { $0.isManual } }
    override var activeColor: NSColor { Theme.amber }

    override func defaultTap(at p: NSPoint) {
        if env.app?.expand("fan") == true { return }
        if isActive { _ = FanControl.setAuto() } else { _ = FanControl.setSpeed(percent: 0.75) }
    }
}
