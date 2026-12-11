import AppKit
import EventKit

// MARK: - System

final class StatsWidget: Widget {
    override class var defaultWidth: CGFloat { 96 }
    override func defaultTap(at p: NSPoint) { if env.app?.expand("system") != true { SystemActions.openApp("/System/Applications/Utilities/Activity Monitor.app") } }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        row(3.5, "CPU", env.system.cpu)
        row(16, "MEM", env.system.memory)
    }
    private func row(_ y: CGFloat, _ label: String, _ v: Double) {
        drawText(label, font: Theme.font(8, .bold), color: Theme.dim, in: NSRect(x: 7, y: y, width: 24, height: 11))
        Bar.draw(NSRect(x: 30, y: y + 3.6, width: bounds.width - 64, height: 4), value: v, color: Theme.load(v))
        drawText("\(Int((v * 100).rounded()))%", font: Theme.mono(9, .semibold), color: Theme.text,
                 in: NSRect(x: bounds.width - 33, y: y - 0.5, width: 28, height: 12), align: .right)
    }
}

class GaugeWidget: Widget {
    override class var defaultWidth: CGFloat { 84 }
    var label: String { "" }
    var value: Double { 0 }
    var text: String { "\(Int((value * 100).rounded()))%" }
    override func defaultTap(at p: NSPoint) { if env.app?.expand("system") != true { SystemActions.openApp("/System/Applications/Utilities/Activity Monitor.app") } }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        Ring.draw(center: NSPoint(x: 17, y: 15), radius: 9.5, value: value, color: Theme.load(value))
        twoLine(text, label, x: 32)
    }
}

final class CPUWidget: GaugeWidget {
    // Name the busiest app only when the CPU is actually busy; otherwise just "CPU".
    override var label: String {
        guard value > 0.25, let p = topProcess, !p.isEmpty else { return "CPU" }
        return p.count > 10 ? String(p.prefix(9)) + "…" : p
    }
    override var value: Double { env.system.cpu }
    private var topProcess: String?
    private var lastCheck = -100.0

    /// Shows the busiest process under the percentage (refreshed every 5 s).
    override func update() {
        super.update()
        // the busiest process is only shown when the CPU is busy, so only ask ps then
        guard config.bool("topProcess") != false, Clock.t() - lastCheck > 5, Clock.isDemo || env.system.cpu > 0.2 else { return }
        lastCheck = Clock.t()
        if Clock.isDemo { topProcess = "Xcode"; return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-Aceo", "pcpu=,comm=", "-r"]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            try? p.run()
            let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            let first = out.split(separator: "\n").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            let name = first.split(separator: " ", maxSplits: 1).dropFirst().first.map(String.init)
            DispatchQueue.main.async { self?.topProcess = name }
        }
    }
}

final class MemoryWidget: GaugeWidget {
    override var label: String { "MEMORY" }
    override var value: Double { env.system.memory }
}

final class CPUGraphWidget: Widget {
    override class var defaultWidth: CGFloat { 120 }
    override func defaultTap(at p: NSPoint) { if env.app?.expand("system") != true { SystemActions.openApp("/System/Applications/Utilities/Activity Monitor.app") } }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        let h = env.system.cpuHistory
        Sparkline.line(h, in: NSRect(x: 4, y: 4, width: bounds.width - 8, height: 23), color: Theme.load(env.system.cpu), maxValue: 1)
        drawText("CPU \(Int((env.system.cpu * 100).rounded()))%", font: Theme.mono(8.5, .bold), color: Theme.text,
                 in: NSRect(x: 7, y: 2, width: 70, height: 11))
    }
}

final class NetworkWidget: Widget {
    override class var defaultWidth: CGFloat { 104 }
    private var showIP = false

    /// Tap toggles between speeds and your local IP; hold copies the IP.
    override func defaultTap(at p: NSPoint) { showIP.toggle(); needsDisplay = true }
    override func defaultHold() -> Bool {
        guard let ip = Self.localIP else { return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ip, forType: .string)
        return true
    }

    static var localIP: String? {
        if Clock.isDemo { return "192.168.1.42" }
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return nil }
        defer { freeifaddrs(ifap) }
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let f = cur.pointee
            let name = String(cString: f.ifa_name)
            if let a = f.ifa_addr, a.pointee.sa_family == UInt8(AF_INET), name.hasPrefix("en") {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(a, socklen_t(a.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                return String(cString: host)
            }
            p = f.ifa_next
        }
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        if showIP {
            let ip = Self.localIP ?? "offline"
            drawText(ip, font: Theme.mono(ip.count > 12 ? 9.5 : 11.5, .semibold), color: Theme.text, in: NSRect(x: 7, y: 2.5, width: bounds.width - 11, height: 16))
            drawText("HOLD TO COPY IP", font: Theme.font(8, .medium), color: Theme.dim, in: NSRect(x: 7, y: 16.5, width: bounds.width - 11, height: 12))
            return
        }
        let n = env.network
        icon("arrow.down", size: 8, color: Theme.green, at: NSPoint(x: 11, y: 9))
        icon("arrow.up", size: 8, color: Theme.accent, at: NSPoint(x: 11, y: 21.5))
        drawText(NetworkMonitor.rate(n.down), font: Theme.mono(9.5, .semibold), color: Theme.text, in: NSRect(x: 19, y: 2.5, width: bounds.width - 24, height: 13))
        drawText(NetworkMonitor.rate(n.up), font: Theme.mono(9.5, .semibold), color: Theme.dim, in: NSRect(x: 19, y: 15, width: bounds.width - 24, height: 13))
    }
}

final class DiskWidget: GaugeWidget {
    private var cached: (Int64, Int64) = (0, 1)
    private var lastRead = -100.0
    override func update() {
        if Clock.t() - lastRead > 30 { cached = Clock.isDemo ? (212_000_000_000, 500_000_000_000) : SystemMonitor.disk; lastRead = Clock.t() }
        needsDisplay = true
    }
    override var label: String { "FREE" }
    override var value: Double { cached.1 > 0 ? 1 - Double(cached.0) / Double(cached.1) : 0 }
    override var text: String {   // "212GB" / "1.4TB": whole GB fit the gauge's narrow text slot
        let gb = Double(cached.0) / 1e9
        return gb >= 1000 ? String(format: "%.1fTB", gb / 1000) : (gb >= 10 ? "\(Int(gb))GB" : String(format: "%.1fGB", gb))
    }
    override func defaultTap(at p: NSPoint) { if env.app?.expand("system") != true { SystemActions.openApp("/System/Applications/Utilities/Disk Utility.app") } }
}

/// Says plainly what the battery is doing: "Charging", "Plugged in", "3h 12m left" or "Low".
final class BatteryWidget: Widget {
    override class var defaultWidth: CGFloat { 100 }
    override func defaultTap(at p: NSPoint) {
        if env.app?.expand("time") != true { Actions.perform("url:x-apple.systempreferences:com.apple.Battery-Settings.extension", env: env) }
    }

    static func status(_ s: SystemMonitor) -> (String, NSColor) {
        guard let pct = s.battery else { return ("Power adapter", Theme.dim) }
        if s.charging { return ("Charging", Theme.green) }
        if s.onAC { return (pct >= 95 ? "Fully charged" : "Plugged in", Theme.green) }
        if pct <= 15 { return ("Low battery", Theme.red) }
        if let m = s.minutesLeft { return (Fmt.countdown(Double(m * 60)) + " left", Theme.dim) }
        return ("On battery", Theme.dim)
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        let s = env.system
        guard let pct = s.battery else { twoLine("AC", "Power adapter"); return }
        let (label, color) = Self.status(s)
        let b = NSRect(x: 7, y: 9, width: 22, height: 12)
        let body = NSBezierPath(roundedRect: b, xRadius: 3, yRadius: 3)
        body.lineWidth = 1.2
        (s.charging || s.onAC ? Theme.green : Theme.dim).setStroke(); body.stroke()
        Theme.dim.setFill()
        NSBezierPath(roundedRect: NSRect(x: b.maxX + 1, y: b.midY - 2, width: 1.8, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
        let fill: NSColor = s.charging || s.onAC ? Theme.green : (pct <= 15 ? Theme.red : Theme.text)
        fill.setFill()
        NSBezierPath(roundedRect: NSRect(x: b.minX + 2, y: b.minY + 2, width: max(1.5, (b.width - 4) * CGFloat(pct) / 100), height: b.height - 4),
                     xRadius: 1.5, yRadius: 1.5).fill()
        if s.charging {
            icon("bolt.fill", size: 9, color: .white, at: NSPoint(x: b.midX, y: b.midY), weight: .heavy)
        }
        drawText("\(pct)%", font: Theme.mono(12, .semibold), color: Theme.text, in: NSRect(x: 36, y: 2, width: bounds.width - 40, height: 16))
        drawText((s.charging ? "⚡︎ " : "") + label, font: Theme.font(8.5, .semibold), color: color,
                 in: NSRect(x: 36, y: 16.5, width: bounds.width - 40, height: 12))
    }
}

final class UptimeWidget: Widget {
    override class var defaultWidth: CGFloat { 84 }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        let u = Clock.isDemo ? 3 * 86_400 + 4 * 3600 : SystemMonitor.uptime
        let d = Int(u) / 86_400, h = (Int(u) / 3600) % 24, m = (Int(u) / 60) % 60
        twoLine(d > 0 ? "\(d)d \(h)h" : "\(h)h \(m)m", "UPTIME")
    }
}

final class WiFiWidget: Widget {
    override class var defaultWidth: CGFloat { 44 }
    private var rssi: Int?
    override func update() { rssi = Clock.isDemo ? -52 : SystemMonitor.wifiRSSI; needsDisplay = true }
    override func defaultTap(at p: NSPoint) { Actions.perform("url:x-apple.systempreferences:com.apple.wifi-settings-extension", env: env) }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        guard let r = rssi else { icon("wifi.slash", size: 13, color: Theme.dim, at: NSPoint(x: bounds.midX, y: 15)); return }
        let q = min(1, max(0, Double(r + 90) / 40))
        if #available(macOS 13.0, *), let img = NSImage(systemSymbolName: "wifi", variableValue: q, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold).applying(.init(paletteColors: [Theme.text]))) {
            image(img, in: NSRect(x: bounds.midX - img.size.width / 2, y: 15 - img.size.height / 2, width: img.size.width, height: img.size.height))
        } else {
            icon("wifi", size: 13, color: q > 0.4 ? Theme.text : Theme.amber, at: NSPoint(x: bounds.midX, y: 15))
        }
    }
}

// MARK: - Time

final class ClockWidget: Widget {
    override class var defaultWidth: CGFloat { 82 }
    private lazy var timeFmt: DateFormatter = {
        let f = DateFormatter()
        if let custom = config.string("format") { f.dateFormat = custom } else {
            let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true
            f.dateFormat = twelve ? "h:mm" : "HH:mm"
        }
        return f
    }()
    private let dayFmt: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d"); return f }()
    private var seconds = false
    override func defaultTap(at p: NSPoint) { if env.app?.expand("time") != true { SystemActions.openApp("/System/Applications/Calendar.app") } }
    /// Hold to show seconds.
    override func defaultHold() -> Bool { seconds.toggle(); needsDisplay = true; return true }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        let now = Clock.date()
        var time = timeFmt.string(from: now)
        if seconds { time += String(format: ":%02d", Calendar.current.component(.second, from: now)) }
        drawText(time, font: Theme.mono(13, .semibold), color: Theme.text, in: NSRect(x: 7, y: 1.2, width: bounds.width - 12, height: 17))
        drawText(dayFmt.string(from: now), font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: 7, y: 16.5, width: 44, height: 12))
        if config.bool("battery") != false, let pct = env.system.battery {
            let plugged = env.system.charging || env.system.onAC
            let c: NSColor = plugged ? Theme.green : (pct <= 15 ? Theme.red : Theme.dim)
            drawText("\(pct)%", font: Theme.mono(8.5, .semibold), color: c, in: NSRect(x: bounds.width - 32, y: 16.5, width: 26, height: 12), align: .right)
            if env.system.charging {   // ⚡ = charging right now
                icon("bolt.fill", size: 7.5, color: Theme.green, at: NSPoint(x: bounds.width - 6 - textWidth("\(pct)%", font: Theme.mono(8.5, .semibold)) - 5, y: 22.5), weight: .heavy)
            }
        }
    }
}

final class DateWidget: Widget {
    override class var defaultWidth: CGFloat { 40 }
    override func defaultTap(at p: NSPoint) { if env.app?.expand("time") != true { SystemActions.openApp("/System/Applications/Calendar.app") } }
    override func draw(_ dirtyRect: NSRect) {
        let now = Clock.date()
        let r = NSRect(x: bounds.midX - 14, y: 1.5, width: 28, height: 27)
        panel(r, color: Theme.starlight, radius: 5)
        let top = NSRect(x: r.minX, y: r.minY, width: r.width, height: 8)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5).addClip()
        Theme.red.setFill(); top.fill()
        NSGraphicsContext.restoreGraphicsState()
        let m = DateFormatter(); m.dateFormat = "MMM"
        drawText(m.string(from: now).uppercased(), font: Theme.font(6, .heavy), color: .white, in: NSRect(x: r.minX, y: r.minY + 0.5, width: r.width, height: 8), align: .center)
        drawText("\(Calendar.current.component(.day, from: now))", font: Theme.font(13, .bold), color: Theme.ink, in: NSRect(x: r.minX, y: r.minY + 8.5, width: r.width, height: 17), align: .center)
    }
}

final class WorldClockWidget: Widget {
    override class var defaultWidth: CGFloat { 84 }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        let tz = TimeZone(identifier: config.string("timezone") ?? "UTC") ?? TimeZone(secondsFromGMT: 0)!
        let f = DateFormatter()
        f.timeZone = tz
        let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? true
        f.dateFormat = twelve ? "h:mm a" : "HH:mm"
        let label = config.string("label") ?? tz.identifier.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? "UTC"
        let hour = Calendar.current.dateComponents(in: tz, from: Clock.date()).hour ?? 12
        icon((6..<19).contains(hour) ? "sun.max.fill" : "moon.fill", size: 10, color: (6..<19).contains(hour) ? Theme.amber : Theme.blue, at: NSPoint(x: bounds.width - 12, y: 22))
        twoLine(f.string(from: Clock.date()).replacingOccurrences(of: " ", with: "").lowercased(), label.uppercased())
    }
}

/// Timer state lives outside the widget, so it keeps running (and rings) while the widget is off-screen,
/// on another page, or rebuilt after a settings change. Widgets with the same length share one timer.
final class FocusTimer {
    static var shared: [Int: FocusTimer] = [:]
    static func get(minutes: Double) -> FocusTimer {
        let k = Int(minutes * 60)
        if let t = shared[k] { return t }
        let t = FocusTimer(total: Double(k)); shared[k] = t; return t
    }

    let total: Double
    private(set) var endAt: Date?
    private var paused: Double?
    private(set) var doneAt: Date?
    private var work: DispatchWorkItem?
    var onDone: (() -> Void)?

    init(total: Double) { self.total = total }
    var running: Bool { endAt != nil }
    var remaining: Double { endAt.map { max(0, $0.timeIntervalSinceNow) } ?? paused ?? total }

    func toggle() {
        doneAt = nil
        if let e = endAt {
            paused = max(0, e.timeIntervalSinceNow); endAt = nil; work?.cancel()
        } else {
            let left = paused ?? total
            paused = nil
            endAt = Date().addingTimeInterval(left)
            let w = DispatchWorkItem { [weak self] in self?.finish() }
            work = w
            DispatchQueue.main.asyncAfter(wallDeadline: .now() + left, execute: w)   // wall clock: still on time after sleep
        }
    }

    func reset() { work?.cancel(); endAt = nil; paused = nil; doneAt = nil }

    private func finish() {
        endAt = nil; paused = nil; doneAt = Date()
        onDone?()
    }
}

final class PomodoroWidget: Widget {
    override class var defaultWidth: CGFloat { 92 }
    override var wantsAnimation: Bool { timer.running }
    private var timer: FocusTimer { FocusTimer.get(minutes: config.number("minutes") ?? 25) }
    private var total: Double { timer.total }

    override func setup() {
        let app = env.app
        timer.onDone = { [weak app] in
            NSSound(named: "Glass")?.play()
            app?.notify("Focus done 🍅")
        }
    }
    override func animate(frame: Int) { if frame % 10 == 0 { needsDisplay = true } }
    override func defaultTap(at p: NSPoint) { timer.toggle(); needsDisplay = true }
    override func defaultHold() -> Bool { timer.reset(); needsDisplay = true; return true }
    override func draw(_ dirtyRect: NSRect) {
        if Clock.isDemo, let f = Demo.pomodoro, f >= 1 {
            panel(color: Theme.green.withAlphaComponent(0.35))
            twoLine("Done! 🎉", "FOCUS COMPLETE", topColor: Theme.green)
            return
        }
        if !Clock.isDemo, let d = timer.doneAt, Date().timeIntervalSince(d) < 15 {
            panel(color: Theme.green.withAlphaComponent(0.35))
            twoLine("Done! 🎉", "TAP FOR ANOTHER", topColor: Theme.green)
            return
        }
        panel()
        let running = timer.running
        let shown = Clock.isDemo ? total * (1 - (Demo.pomodoro ?? 0.38)) : timer.remaining
        let idle = !running && shown >= total && !Clock.isDemo
        let c = NSPoint(x: 17, y: 15)
        Ring.draw(center: c, radius: 9.5, value: idle ? 0 : 1 - shown / total, color: Theme.red)
        icon(running || Clock.isDemo ? "timer" : "play.fill", size: running || Clock.isDemo ? 9 : 8, color: Theme.red, at: c)
        if idle {
            twoLine("\(Int(total / 60)) min", "FOCUS", x: 32)
        } else {
            twoLine(Fmt.clock(shown), running || Clock.isDemo ? "FOCUSING" : "PAUSED", x: 32)
        }
    }
}

final class StopwatchWidget: Widget {
    override class var defaultWidth: CGFloat { 84 }
    override var wantsAnimation: Bool { Self.start != nil }
    // shared and outside the widget, so a settings change doesn't wipe a running stopwatch
    private static var start: Date?
    private static var accumulated: Double = 0
    private var elapsed: Double { Self.accumulated + (Self.start.map { Date().timeIntervalSince($0) } ?? 0) }
    override func animate(frame: Int) { if frame % 3 == 0 { needsDisplay = true } }
    override func defaultTap(at p: NSPoint) {
        if let s = Self.start { Self.accumulated += Date().timeIntervalSince(s); Self.start = nil } else { Self.start = Date() }
        needsDisplay = true
    }
    override func defaultHold() -> Bool { Self.start = nil; Self.accumulated = 0; needsDisplay = true; return true }
    override func draw(_ dirtyRect: NSRect) {
        panel()
        let e = elapsed
        twoLine(String(format: "%@.%d", Fmt.clock(e), Int(e * 10) % 10), Self.start != nil ? "RUNNING" : "STOPWATCH",
                topColor: Self.start != nil ? Theme.green : Theme.text)
    }
}

final class CalendarWidget: Widget {
    override class var defaultWidth: CGFloat { 170 }
    private let store = EKEventStore()
    private var next: EKEvent?
    private var granted = false
    private var lastFetch = -100.0

    override func setup() {
        guard !Clock.isDemo else { return }
        let done: (Bool, Error?) -> Void = { [weak self] ok, _ in DispatchQueue.main.async { self?.granted = ok; self?.fetch() } }
        if #available(macOS 14.0, *) { store.requestFullAccessToEvents(completion: done) } else { store.requestAccess(to: .event, completion: done) }
    }

    private func fetch() {
        guard granted else { return }
        lastFetch = Clock.t()
        let now = Date()
        let pred = store.predicateForEvents(withStart: now.addingTimeInterval(-600), end: now.addingTimeInterval(86_400 * 2), calendars: nil)
        next = store.events(matching: pred).filter { !$0.isAllDay && $0.endDate > now }.sorted { $0.startDate < $1.startDate }.first
    }

    override func update() {
        // access granted later in System Settings: notice it without a restart (3 = full access)
        if !granted, !Clock.isDemo, EKEventStore.authorizationStatus(for: .event).rawValue == 3 { granted = true; lastFetch = -100 }
        if Clock.t() - lastFetch > 60 { fetch() }
        needsDisplay = true
    }
    override func defaultTap(at p: NSPoint) {
        // Open the event itself (Calendar's own ical:// link), not just the Calendar app.
        if let e = next, let id = e.calendarItemIdentifier.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let u = URL(string: "ical://ekevent/\(id)?method=show&options=more"), !Clock.isDemo {
            NSWorkspace.shared.open(u)
        } else if granted || Clock.isDemo { SystemActions.openApp("/System/Applications/Calendar.app") }
        else { Actions.perform("url:x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars", env: env) }
    }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        let title: String, sub: String
        var color = Theme.text
        if Clock.isDemo {
            title = "Design review"; sub = "in 12m · Zoom"
        } else if let e = next {
            title = e.title ?? "Event"
            let d = e.startDate.timeIntervalSinceNow
            sub = d <= 0 ? "now · ends in \(Fmt.countdown(e.endDate.timeIntervalSinceNow))" : "in \(Fmt.countdown(d))" + (e.location.map { " · \($0)" } ?? "")
            if d < 300 { color = Theme.amber }
        } else {
            title = granted ? "No more events" : "Calendar"; sub = granted ? "You're free" : "Tap to allow access"
        }
        if let c = next?.calendar?.color { c.setFill() } else { Theme.accent.setFill() }
        NSBezierPath(roundedRect: NSRect(x: 6, y: 5, width: 3, height: 20), xRadius: 1.5, yRadius: 1.5).fill()
        drawText(title, font: Theme.font(11, .semibold), color: color, in: NSRect(x: 14, y: 2.2, width: bounds.width - 20, height: 15))
        drawText(sub, font: Theme.font(8.5, .medium), color: Theme.dim, in: NSRect(x: 14, y: 16.5, width: bounds.width - 20, height: 12))
    }
}

// MARK: - Custom

/// `script` — show the output of any command. { "type": "script", "command": "git -C ~/code/app branch --show-current", "interval": 10, "symbol": "arrow.triangle.branch" }
final class ScriptWidget: Widget {
    override class var defaultWidth: CGFloat { 120 }
    private var output = "…"
    private var lastRun = -1000.0
    private var running = false

    override func update() {
        let interval = config.number("interval") ?? 10
        if !running, Clock.t() - lastRun >= interval { run() }
        needsDisplay = true
    }

    private func run() {
        guard let cmd = config.string("command") else { output = "set \"command\""; return }
        running = true
        lastRun = Clock.t()
        let work = { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/zsh")
            p.arguments = ["-lc", cmd]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            try? p.run()
            // never let a stuck command freeze the widget: kill its children too (a pipeline keeps the pipe open),
            // and if output still never arrives, let the widget run again anyway
            let pid = p.processIdentifier
            let killer = DispatchWorkItem {
                guard p.isRunning else { return }
                let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill"); k.arguments = ["-KILL", "-P", "\(pid)"]
                try? k.run(); k.waitUntilExit()
                p.terminate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self?.running == true { self?.running = false; self?.output = "timed out" } }
            }
            // previews (Customize window) run inline, so give them a much shorter leash
            let limit = Clock.isDemo ? 1.5 : (self?.config.number("timeout") ?? 10)
            DispatchQueue.global().asyncAfter(deadline: .now() + limit, execute: killer)
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            killer.cancel()
            let out = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let apply = { self?.output = out.isEmpty ? "—" : out; self?.running = false; self?.needsDisplay = true }
            if Clock.isDemo { apply() } else { DispatchQueue.main.async(execute: apply) }
        }
        if Clock.isDemo { work() } else { DispatchQueue.global(qos: .utility).async(execute: work) }
    }

    override func defaultTap(at p: NSPoint) { lastRun = -1000; update() }

    override func draw(_ dirtyRect: NSRect) {
        panel()
        var x: CGFloat = 7
        if let sym = config.string("symbol") { icon(sym, size: 11, color: config.color("color") ?? Theme.accent, at: NSPoint(x: 15, y: 15)); x = 26 }
        let lines = output.split(separator: "\n", maxSplits: 1).map(String.init)
        if lines.count > 1 || config.string("label") != nil {
            twoLine(lines[0], config.string("label") ?? lines[1], x: x)
        } else {
            drawText(lines.first ?? "", font: Theme.mono(11, .semibold), color: config.color("color") ?? Theme.text,
                     in: NSRect(x: x, y: 8, width: bounds.width - x - 6, height: 15))
        }
    }
}

final class TextWidget: Widget {
    override class var defaultWidth: CGFloat { 90 }
    override func draw(_ dirtyRect: NSRect) {
        if config.bool("panel") != false { panel() }
        drawText(config.string("text") ?? "Hello ✦", font: Theme.font(CGFloat(config.number("size") ?? 12), .semibold),
                 color: config.color("color") ?? Theme.text, in: NSRect(x: 4, y: 7, width: bounds.width - 8, height: 17), align: .center)
    }
}
