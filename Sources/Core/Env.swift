import AppKit
import QuartzCore

/// Animation clock. In preview/demo rendering it is driven manually so GIFs are deterministic.
enum Clock {
    static var demoTime: Double?
    static var isDemo: Bool { demoTime != nil }
    static func t() -> Double { demoTime ?? CACurrentMediaTime() }
    /// Wall-clock date (pinned to 9:41 in demo mode, like Apple's screenshots).
    static func date() -> Date {
        guard let t = demoTime else { return Date() }
        if let n = Demo.now { return n }
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        c.hour = 9; c.minute = 41
        return (Calendar.current.date(from: c) ?? Date()).addingTimeInterval(t)
    }
}

/// Scripted values for previews and docs (only read while Clock.isDemo).
enum Demo {
    static var battery: (pct: Int, charging: Bool, onAC: Bool)?
    static var pomodoro: Double?          // 0…1 progress; ≥1 shows "Done!"
    static var nightShift = false
    static var summary: ((Double) -> AntigravityMonitor.Summary)?
    static var mood: String?              // forces Agy's mood in agy-avatar
    static var now: Date?                 // wall clock shown by clock widgets
}

/// Shared services. Each one is created lazily the first time a widget asks for it,
/// so unused features cost nothing.
final class Env {
    weak var app: AppDelegate?
    var lastTouch = 0.0
    var prefs = Prefs()
    private var pollers: [(Double, () -> Void)] = []   // (interval, fn)
    private var lastPoll: [Int: Double] = [:]

    lazy var antigravity: AntigravityMonitor = { let m = AntigravityMonitor(); register(1) { m.poll() }; return m }()
    /// True while a usage recount runs (without starting the usage monitor if nothing uses it).
    var recountingUsage: Bool { usageRef?.recounting == true }
    private var usageRef: UsageMonitor?
    lazy var usage: UsageMonitor = { let m = UsageMonitor(); usageRef = m; if !Clock.isDemo { m.refresh() }; register(45) { m.refresh() }; return m }()
    lazy var quota: QuotaService = { let q = QuotaService(); if !Clock.isDemo { q.refresh() }; register(180) { q.refresh() }; return q }()
    lazy var system: SystemMonitor = { let m = SystemMonitor(); m.sample(); register(1) { m.sample() }; return m }()
    lazy var network: NetworkMonitor = { let m = NetworkMonitor(); register(1) { m.sample() }; return m }()
    lazy var media: MediaMonitor = { let m = MediaMonitor(); m.poll(); register(1.5) { m.poll() }; return m }()
    lazy var caffeine = Caffeine()

    private func register(_ interval: Double, _ fn: @escaping () -> Void) {
        pollers.append((interval, fn))
    }

    /// Called once a second by the app.
    func tick() {
        guard !Clock.isDemo else { return }
        let now = CACurrentMediaTime()
        for (i, p) in pollers.enumerated() where now - (lastPoll[i] ?? 0) >= p.0 - 0.05 {
            lastPoll[i] = now
            p.1()
        }
    }
}

/// Actions any widget can be configured with via "tap" / "hold":
///   open:/Applications/Safari.app   url:https://antigravity.google   shell:say hello
///   keys:cmd+shift+4   page:tools   present   app-keys
enum Actions {
    static func perform(_ spec: String, env: Env) {
        let parts = spec.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts[0].lowercased()
        let arg = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "open":
            if arg.hasPrefix("/") || arg.hasPrefix("~") {
                let path = (arg as NSString).expandingTildeInPath
                if path.hasSuffix(".app") { SystemActions.openApp(path) } else { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: arg) {
                NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } else {
                SystemActions.run("/usr/bin/open", ["-a", arg])
            }
        case "url", "http", "https":
            let s = kind == "url" ? arg : spec
            if let u = URL(string: s) { NSWorkspace.shared.open(u) }
        case "shell":
            SystemActions.run("/bin/zsh", ["-lc", arg])
        case "keys":
            Keyboard.press(combo: arg)
        case "page":
            env.app?.showPage(arg)
        case "present":
            env.app?.present()
        case "app-keys":
            env.app?.minimize()
        default:
            NSLog("AntigravityBar: unknown action \(spec)")
        }
    }
}
