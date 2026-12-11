import AppKit

/// Base class for every Touch Bar widget.
///
/// To make a new widget:
///   1. Subclass `Widget`, override `draw(_:)` (flipped coords, 30pt tall), and optionally
///      `update()` (1×/sec), `animate(frame:)` (every frame, if `wantsAnimation`), `tapped`, `swiped`, `longPressed`.
///   2. Add it to `Registry.all` with a type name and one-line description.
///   3. Use it in ~/.antigravitybar/config.json: { "type": "your-widget", "width": 120 }.
class Widget: NSView {
    let config: WidgetConfig
    unowned let env: Env
    private(set) var fixedWidth: CGFloat
    private var widthConstraint: NSLayoutConstraint?

    /// Width used when the config doesn't set one.
    class var defaultWidth: CGFloat { 80 }
    /// Override to receive `animate(frame:)` every frame.
    var wantsAnimation: Bool { false }

    var pressed = false { didSet { if pressed != oldValue { needsDisplay = true } } }
    private var touchStart = NSPoint.zero
    private var longPressWork: DispatchWorkItem?
    private var longPressFired = false

    required init(config: WidgetConfig, env: Env) {
        self.config = config
        self.env = env
        fixedWidth = CGFloat(config.number("width") ?? Double(Self.defaultWidth))
        super.init(frame: NSRect(x: 0, y: 0, width: fixedWidth, height: 30))
        wantsLayer = true
        allowedTouchTypes = [.direct]
        translatesAutoresizingMaskIntoConstraints = false
        widthConstraint = widthAnchor.constraint(equalToConstant: fixedWidth)
        widthConstraint?.isActive = true
        setup()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: fixedWidth, height: 30) }

    var priority: NSTouchBarItem.Priority {
        switch config.string("priority") {
        case "low": return .low
        case "high": return .high
        default: return .normal
        }
    }

    func setWidth(_ w: CGFloat) {
        fixedWidth = w
        widthConstraint?.constant = w
        setFrameSize(NSSize(width: w, height: 30))
        invalidateIntrinsicContentSize()
    }

    // MARK: Lifecycle hooks (override)

    func setup() {}
    func update() { needsDisplay = true }
    func animate(frame: Int) { needsDisplay = true }

    // MARK: Gestures — Touch Bar touches and (in the notch island) mouse clicks share one pipeline

    override func touchesBegan(with event: NSEvent) {
        guard let t = event.touches(matching: .began, in: self).first else { return }
        beginGesture(t.location(in: self))
    }

    override func touchesMoved(with event: NSEvent) {
        guard let t = event.touches(matching: .moved, in: self).first else { return }
        moveGesture(t.location(in: self))
    }

    override func touchesEnded(with event: NSEvent) {
        guard let t = event.touches(matching: .ended, in: self).first else { return }
        endGesture(t.location(in: self))
    }

    override func touchesCancelled(with event: NSEvent) { cancelGesture() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { beginGesture(convert(event.locationInWindow, from: nil)) }
    override func mouseDragged(with event: NSEvent) { moveGesture(convert(event.locationInWindow, from: nil)) }
    override func mouseUp(with event: NSEvent) { endGesture(convert(event.locationInWindow, from: nil)) }

    private func beginGesture(_ p: NSPoint) {
        env.lastTouch = Clock.t()
        pressed = true
        touchStart = p
        longPressFired = false
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pressed else { return }
            // only a hold that does something cancels the tap (so holding Esc or an F-key still presses it)
            self.longPressFired = self.longPressed()
        }
        longPressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
        touchDown(p)
    }

    private func moveGesture(_ p: NSPoint) {
        env.lastTouch = Clock.t()
        if abs(p.x - touchStart.x) > 10 { longPressWork?.cancel() }
        touchMoved(p)
    }

    private func endGesture(_ p: NSPoint) {
        env.lastTouch = Clock.t()
        pressed = false
        longPressWork?.cancel()
        touchUp(p)
        guard !longPressFired else { return }
        let dx = p.x - touchStart.x
        if abs(dx) > 16 { swiped(dx) } else { tapped(at: p) }
    }

    private func cancelGesture() {
        pressed = false
        longPressWork?.cancel()
        touchUp(nil)
    }

    func touchDown(_ p: NSPoint) {}
    func touchMoved(_ p: NSPoint) {}
    func touchUp(_ p: NSPoint?) {}

    /// Default tap: run the configured "tap" action, else `defaultTap()`.
    func tapped(at p: NSPoint) {
        if let a = config.string("tap") { Actions.perform(a, env: env) } else { defaultTap(at: p) }
    }
    func defaultTap(at p: NSPoint) {}
    func swiped(_ dx: CGFloat) {}
    /// Returns true if the hold did something (then releasing isn't also a tap).
    @discardableResult func longPressed() -> Bool {
        if let a = config.string("hold") { Actions.perform(a, env: env); return true }
        return defaultHold()
    }
    func defaultHold() -> Bool { false }

    // MARK: Drawing helpers

    var background: NSColor? { config.color("background") }

    func panel(_ rect: NSRect? = nil, color: NSColor? = nil, radius: CGFloat = 6.5) {
        let path = NSBezierPath(roundedRect: rect ?? bounds, xRadius: radius, yRadius: radius)
        (color ?? background ?? (pressed ? Theme.panelHi : Theme.panel)).setFill()
        path.fill()
    }

    func icon(_ name: String, size: CGFloat = 12.5, color: NSColor = Theme.text, at p: NSPoint, weight: NSFont.Weight = .semibold) {
        guard let img = Theme.symbol(name, size: size, weight: weight, color: color) else { return }
        let s = img.size
        img.draw(in: NSRect(x: p.x - s.width / 2, y: p.y - s.height / 2, width: s.width, height: s.height),
                 from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    func image(_ img: NSImage, in r: NSRect, fraction: CGFloat = 1) {
        img.draw(in: r, from: .zero, operation: .sourceOver, fraction: fraction, respectFlipped: true, hints: nil)
    }

    /// Two-line layout: big value on top, small caption below.
    func twoLine(_ top: String, _ bottom: String, x: CGFloat = 7, topColor: NSColor = Theme.text, width: CGFloat? = nil) {
        let w = width ?? (bounds.width - x - 6)
        drawText(top, font: Theme.mono(12, .semibold), color: topColor, in: NSRect(x: x, y: 2, width: w, height: 16))
        drawText(bottom, font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: x, y: 16.5, width: w, height: 12))
    }
}

/// Every widget type, by config name.
enum Registry {
    static let all: [(name: String, type: Widget.Type, summary: String)] = [
        // Antigravity
        ("antigravity", AntigravityWidget.self, "Pixel Agy + live status of your Antigravity sessions (CLI, Desktop App, IDE). Tap -> every session at once, hold -> jump to the active one"),
        ("agy-avatar", AgyWidget.self, "Just the animated pixel Agy, reacting to what Antigravity is doing"),
        ("agy-usage", AntigravityUsageWidget.self, "Tokens + prompts with sparkline and exact quota ring. Tap for the full quota & usage view, swipe for today / 5h / 7 days"),
        ("agy-limits", AntigravityLimitsWidget.self, "Real 5-hour and weekly quotas from `agy usage --json` (Gemini + Claude/GPT). Swipe to switch model group"),
        ("agy-sessions", AntigravitySessionsWidget.self, "One dot per open Antigravity session: blue = working, green = just finished, amber = needs you. Tap -> all sessions, hold -> jump"),
        ("agy-app", AntigravityAppWidget.self, "Open Antigravity 2.0 desktop app (hold to open Antigravity IDE)"),
        ("agy-ide", AntigravityIDEWidget.self, "Open Antigravity IDE"),
        ("agy-new", AntigravityNewWidget.self, "Start a new `agy` CLI session in Terminal or iTerm (options: dir, app, mode, model, command)"),
        // Media
        ("now-playing", NowPlayingWidget.self, "Spinning vinyl with album art, scrolling title, progress. Tap for the DJ board, tap the record to jump to what's playing, hold to play/pause, swipe to skip"),
        ("media-controls", MediaControlsWidget.self, "Previous / play-pause / next buttons"),
        ("visualizer", VisualizerWidget.self, "Animated equalizer bars that dance while music plays"),
        // System
        ("stats", StatsWidget.self, "CPU + memory bars. Tap for the full system view"),
        ("cpu", CPUWidget.self, "CPU load"),
        ("cpu-graph", CPUGraphWidget.self, "Scrolling CPU history graph"),
        ("memory", MemoryWidget.self, "Memory used"),
        ("network", NetworkWidget.self, "Live download / upload speed"),
        ("disk", DiskWidget.self, "Free disk space"),
        ("battery", BatteryWidget.self, "Battery %, time left, animated charging. Tap for health, cycles and charger details"),
        ("uptime", UptimeWidget.self, "Time since boot"),
        ("wifi", WiFiWidget.self, "Wi-Fi signal strength"),
        // Time
        ("clock", ClockWidget.self, "Time + date (option: format, e.g. \"HH:mm:ss\"). Tap for a big clock with seconds, date and battery"),
        ("date", DateWidget.self, "Calendar-page date"),
        ("world-clock", WorldClockWidget.self, "Time in another city (options: timezone, label)"),
        ("pomodoro", PomodoroWidget.self, "Focus timer with progress ring (option: minutes). Tap start/pause, hold reset"),
        ("stopwatch", StopwatchWidget.self, "Tap start/stop, hold reset"),
        ("calendar", CalendarWidget.self, "Your next calendar event with countdown"),
        // Controls
        ("brightness", BrightnessWidget.self, "Brightness. Compact: tap opens a full slider, slide to adjust, hold for Night Shift"),
        ("volume", VolumeWidget.self, "Volume. Compact: tap to mute / unmute, slide to adjust, hold for the DJ board (fader, deck, output)"),
        ("keyboard-light", KeyboardLightWidget.self, "Keyboard backlight slider (style: slider | compact)"),
        ("night-shift", NightShiftWidget.self, "Toggle Night Shift (warmer screen at night)"),
        ("fan", FanWidget.self, "MacBook fan speed control (Auto / 50% / 75% / Max)"),
        ("output-device", OutputDeviceWidget.self, "Current sound output — tap to switch speakers / headphones / AirPods"),
        ("mute", MuteWidget.self, "Mute toggle"),
        ("mic-mute", MicMuteWidget.self, "Microphone mute toggle — great for calls"),
        ("caffeinate", CaffeinateWidget.self, "Keep the Mac awake"),
        ("dark-mode", DarkModeWidget.self, "Toggle Dark Mode"),
        ("screenshot", ScreenshotWidget.self, "Open the screenshot tool"),
        ("lock", LockWidget.self, "Lock the screen"),
        ("sleep-display", SleepDisplayWidget.self, "Turn the display off"),
        ("esc", EscWidget.self, "Escape key (added automatically on Macs without one)"),
        ("fkeys", FKeysWidget.self, "F1–F12 keys"),
        ("key", KeyWidget.self, "Any key or shortcut (option: keys, e.g. \"cmd+shift+4\")"),
        ("app-keys", AppKeysWidget.self, "Show the current app's own Touch Bar until you switch apps"),
        // Launchers & custom
        ("dock", DockWidget.self, "Your running apps; tap to switch"),
        ("app", AppWidget.self, "Launch an app (option: app = path or bundle id)"),
        ("button", ButtonWidget.self, "Custom button (options: symbol, label, emoji, tap, color)"),
        ("script", ScriptWidget.self, "Show the output of any shell command (options: command, interval, symbol)"),
        ("text", TextWidget.self, "Static text / emoji"),
        ("page", PageWidget.self, "Switch pages (target: page name)"),
        ("spacer", SpacerWidget.self, "Empty space (flexible unless width is set)"),
    ]

    /// Full-width views that open when you tap a widget (not shown in the gallery).
    static let panels: [(name: String, type: Widget.Type)] = [
        ("usage-panel", UsagePanelWidget.self), ("time-panel", TimePanelWidget.self),
        ("dj-board", DJBoardWidget.self), ("system-panel", SystemPanelWidget.self), ("antigravity-panel", AntigravityPanelWidget.self),
        ("fan-panel", FanPanelWidget.self),
    ]

    static func make(_ c: WidgetConfig, env: Env) -> Widget? {
        guard let t = all.first(where: { $0.name == c.type })?.type ?? panels.first(where: { $0.name == c.type })?.type else { return nil }
        return t.init(config: c, env: env)
    }
}
