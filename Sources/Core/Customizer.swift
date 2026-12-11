import AppKit
import SwiftUI
import UniformTypeIdentifiers

// The "Customize…" window, designed for people who just want their bar to look great:
// iPhone-style widget editing (drag to reorder, − to remove, + from a gallery with live previews),
// one-tap starter looks, and a handful of plain-language switches. Changes apply instantly.

// MARK: - Model

struct EditableWidget: Identifiable, Equatable {
    let id = UUID()
    var type: String
    var options: [String: String]

    init(type: String, options: [String: String] = [:]) { self.type = type; self.options = options }

    init(_ c: WidgetConfig) {
        type = c.type
        var o: [String: String] = [:]
        for (k, v) in c.options where k != "type" {
            if let s = v as? String { o[k] = s }
            else if let n = v as? NSNumber { o[k] = CFGetTypeID(n) == CFBooleanGetTypeID() ? (n.boolValue ? "true" : "false") : n.stringValue }
            else if let d = try? JSONSerialization.data(withJSONObject: v), let s = String(data: d, encoding: .utf8) { o[k] = s }
        }
        options = o
    }

    var json: Any {
        if options.isEmpty { return type }
        var d: [String: Any] = ["type": type]
        for (k, v) in options where !v.isEmpty || k == "label" {
            if v == "true" { d[k] = true } else if v == "false" { d[k] = false }
            else if let n = Double(v), !["label", "text", "keys", "symbol", "command", "target", "format", "app", "dir"].contains(k) { d[k] = n }
            else if v.hasPrefix("[") || v.hasPrefix("{"), let o = try? JSONSerialization.jsonObject(with: Data(v.utf8)) { d[k] = o }
            else { d[k] = v }
        }
        return d
    }

    var config: WidgetConfig { WidgetConfig(json) ?? WidgetConfig(type: type) }
    var isFlexSpace: Bool { type == "spacer" && options["width"] == nil }

    var width: CGFloat {
        if let w = Double(options["width"] ?? "") { return CGFloat(w) }
        if isFlexSpace { return 0 }
        if options["style"] == "compact" { return 50 }
        return Registry.all.first { $0.name == type }?.type.defaultWidth ?? 80
    }
}

struct EditablePage: Identifiable {
    let id = UUID()
    var name: String
    var items: [EditableWidget]
    var isIslandRow = false

    var title: String {
        switch name {
        case "main": return "Main"
        case "tools": return "Tools"
        case "system": return "System"
        case "fkeys": return "F-Keys"
        default: return name.prefix(1).uppercased() + name.dropFirst()
        }
    }
}

// MARK: - Friendly catalog

enum Category: String, CaseIterable { case antigravity = "Antigravity", music = "Music", controls = "Controls", info = "Info", shortcuts = "Shortcuts" }

struct OptionSpec {
    enum Kind { case choice([(String, String)]), stepper(Int, Int, Int, String), text(String), toggle }
    let key: String
    let label: String
    let kind: Kind
}

struct CatalogEntry {
    let type: String
    let name: String
    let blurb: String
    let category: Category
    var options: [OptionSpec] = []
    var advanced = false
}

enum Catalog {
    static let sizes: [(String, String)] = [("Small", "0.8"), ("Medium", "1"), ("Large", "1.25")]
    static let cities: [(String, String)] = [
        ("London", "Europe/London"), ("New York", "America/New_York"), ("Los Angeles", "America/Los_Angeles"),
        ("Chicago", "America/Chicago"), ("Paris", "Europe/Paris"), ("Berlin", "Europe/Berlin"), ("Dubai", "Asia/Dubai"),
        ("Mumbai", "Asia/Kolkata"), ("Singapore", "Asia/Singapore"), ("Tokyo", "Asia/Tokyo"), ("Sydney", "Australia/Sydney"),
    ]

    static let entries: [CatalogEntry] = [
        CatalogEntry(type: "antigravity", name: "Antigravity status", blurb: "Agy + what Antigravity is doing right now", category: .antigravity,
                     options: [OptionSpec(key: "size", label: "Size", kind: .choice(sizes))]),
        CatalogEntry(type: "agy-avatar", name: "Agy", blurb: "Just the little guy, reacting to Antigravity", category: .antigravity),
        CatalogEntry(type: "agy-limits", name: "Plan limits", blurb: "How much of your Antigravity plan is left", category: .antigravity),
        CatalogEntry(type: "agy-usage", name: "Antigravity usage", blurb: "Tokens and prompts with a mini chart", category: .antigravity,
                     options: [OptionSpec(key: "mode", label: "Show", kind: .choice([("Today", "today"), ("Last 5 hours", "5h"), ("This week", "week")]))]),
        CatalogEntry(type: "agy-sessions", name: "Sessions", blurb: "A dot for every open Antigravity session", category: .antigravity),
        CatalogEntry(type: "agy-app", name: "Open Antigravity", blurb: "Opens Antigravity 2.0 (hold for IDE)", category: .antigravity),
        CatalogEntry(type: "agy-ide", name: "Antigravity IDE", blurb: "Opens Antigravity IDE", category: .antigravity),
        CatalogEntry(type: "agy-new", name: "New agy CLI", blurb: "Starts `agy` CLI in Terminal", category: .antigravity, advanced: true),

        CatalogEntry(type: "now-playing", name: "Now playing", blurb: "Spinning record for any music app", category: .music,
                     options: [OptionSpec(key: "size", label: "Size", kind: .choice(sizes)), OptionSpec(key: "showApp", label: "Show app name", kind: .toggle)]),
        CatalogEntry(type: "media-controls", name: "Music controls", blurb: "Back · Play · Next", category: .music),
        CatalogEntry(type: "visualizer", name: "Equalizer", blurb: "Bars that dance to your music", category: .music),
        CatalogEntry(type: "output-device", name: "Sound output", blurb: "Switch speakers ↔ headphones", category: .music),

        CatalogEntry(type: "brightness", name: "Brightness", blurb: "Tap to open a big slider", category: .controls,
                     options: [OptionSpec(key: "style", label: "Look", kind: .choice([("Button", "compact"), ("Slider", "slider")]))]),
        CatalogEntry(type: "volume", name: "Volume", blurb: "Tap to mute, slide to adjust", category: .controls,
                     options: [OptionSpec(key: "style", label: "Look", kind: .choice([("Button", "compact"), ("Slider", "slider")]))]),
        CatalogEntry(type: "mic-mute", name: "Mic mute", blurb: "Mute your mic for calls", category: .controls),
        CatalogEntry(type: "mute", name: "Mute", blurb: "Silence your Mac", category: .controls),
        CatalogEntry(type: "night-shift", name: "Night Shift", blurb: "Warmer screen at night", category: .controls),
        CatalogEntry(type: "keyboard-light", name: "Keyboard light", blurb: "Backlight slider", category: .controls),
        CatalogEntry(type: "caffeinate", name: "Stay awake", blurb: "Stop your Mac from sleeping", category: .controls),
        CatalogEntry(type: "dark-mode", name: "Dark mode", blurb: "Switch light ↔ dark", category: .controls),
        CatalogEntry(type: "lock", name: "Lock", blurb: "Lock your screen", category: .controls),
        CatalogEntry(type: "screenshot", name: "Screenshot", blurb: "Open the screenshot tool", category: .controls),
        CatalogEntry(type: "sleep-display", name: "Screen off", blurb: "Turn the display off", category: .controls),

        CatalogEntry(type: "clock", name: "Clock", blurb: "Time, date and battery", category: .info,
                     options: [OptionSpec(key: "format", label: "Style", kind: .choice([("Auto", ""), ("12-hour", "h:mm"), ("24-hour", "HH:mm"), ("With seconds", "h:mm:ss")]))]),
        CatalogEntry(type: "battery", name: "Battery", blurb: "Charge, and whether it's charging", category: .info),
        CatalogEntry(type: "stats", name: "CPU & memory", blurb: "How hard your Mac is working", category: .info),
        CatalogEntry(type: "pomodoro", name: "Focus timer", blurb: "Tap to focus, hold to reset", category: .info,
                     options: [OptionSpec(key: "minutes", label: "Length", kind: .stepper(5, 90, 5, "min"))]),
        CatalogEntry(type: "world-clock", name: "World clock", blurb: "Time somewhere else", category: .info,
                     options: [OptionSpec(key: "timezone", label: "City", kind: .choice(cities))]),
        CatalogEntry(type: "calendar", name: "Next event", blurb: "Your next meeting, with a countdown", category: .info),
        CatalogEntry(type: "date", name: "Date", blurb: "A tiny calendar page", category: .info),
        CatalogEntry(type: "stopwatch", name: "Stopwatch", blurb: "Tap start / stop", category: .info),
        CatalogEntry(type: "network", name: "Internet speed", blurb: "Live download / upload", category: .info),
        CatalogEntry(type: "disk", name: "Storage", blurb: "Free space on your Mac", category: .info),
        CatalogEntry(type: "cpu-graph", name: "CPU graph", blurb: "Scrolling CPU history", category: .info),
        CatalogEntry(type: "wifi", name: "Wi-Fi", blurb: "Signal strength", category: .info),
        CatalogEntry(type: "uptime", name: "Uptime", blurb: "Time since restart", category: .info),

        CatalogEntry(type: "dock", name: "Open apps", blurb: "Switch apps from the bar", category: .shortcuts),
        CatalogEntry(type: "app", name: "App shortcut", blurb: "Open an app in one tap", category: .shortcuts,
                     options: [OptionSpec(key: "app", label: "App name", kind: .text("Safari"))]),
        CatalogEntry(type: "app-keys", name: "App controls", blurb: "Show the app's own buttons", category: .shortcuts),
        CatalogEntry(type: "esc", name: "Esc key", blurb: "An escape key", category: .shortcuts),
        CatalogEntry(type: "page", name: "Page switch", blurb: "Jump to another page", category: .shortcuts,
                     options: [OptionSpec(key: "target", label: "Goes to", kind: .text("tools"))]),
        CatalogEntry(type: "spacer", name: "Space", blurb: "Pushes things apart", category: .shortcuts),
        CatalogEntry(type: "text", name: "Text", blurb: "A word or emoji", category: .shortcuts,
                     options: [OptionSpec(key: "text", label: "Text", kind: .text("ship it 🚀"))]),
        CatalogEntry(type: "button", name: "Custom button", blurb: "Open a website or app", category: .shortcuts, advanced: true),
        CatalogEntry(type: "key", name: "Shortcut key", blurb: "Press any key combo", category: .shortcuts, advanced: true),
        CatalogEntry(type: "fkeys", name: "F-keys", blurb: "F1 – F12", category: .shortcuts, advanced: true),
        CatalogEntry(type: "script", name: "Script output", blurb: "Show a command's result", category: .shortcuts, advanced: true),
        CatalogEntry(type: "cpu", name: "CPU", blurb: "CPU ring", category: .info, advanced: true),
        CatalogEntry(type: "memory", name: "Memory", blurb: "Memory ring", category: .info, advanced: true),
    ]

    static func entry(_ type: String) -> CatalogEntry? { entries.first { $0.type == type } }
    static func name(_ type: String) -> String { entry(type)?.name ?? type }
}

/// Starter looks — one tap replaces the main page.
enum Presets {
    static let all: [(name: String, blurb: String, items: [Any])] = [
        ("Antigravity Focus", "Status, plan limits and a focus timer", [
            "page:tools", ["type": "antigravity", "width": 300], ["type": "agy-limits", "width": 150], ["type": "pomodoro", "width": 92],
            ["type": "clock", "width": 82], "spacer", ["type": "brightness", "style": "compact"], ["type": "volume", "style": "compact"]]),
        ("Music Lover", "Big now-playing, equalizer, controls", [
            "page:tools", "agy-avatar", ["type": "now-playing", "width": 270], "visualizer", "media-controls",
            ["type": "output-device", "width": 150], "spacer", ["type": "brightness", "style": "compact"], ["type": "volume", "style": "compact"]]),
        ("Minimal", "Just Antigravity, the time and your controls", [
            "page:tools", ["type": "antigravity", "width": 320], "spacer", ["type": "clock", "width": 82],
            ["type": "brightness", "style": "compact"], ["type": "volume", "style": "compact"]]),
        ("Everything", "Antigravity, usage, music, stats, clock", [
            "page:tools", ["type": "antigravity", "width": 286], ["type": "agy-usage", "width": 146], ["type": "now-playing", "width": 170],
            ["type": "stats", "width": 92, "priority": "low"], ["type": "clock", "width": 82], "spacer",
            ["type": "brightness", "style": "compact"], ["type": "volume", "style": "compact"]]),
    ]
}

/// Renders widget previews with demo data (cached), handing the clock back to the live app afterwards.
enum PreviewRenderer {
    private static var cache: [String: NSImage] = [:]
    private static let env = Env()

    static func image(_ w: EditableWidget, width: CGFloat? = nil) -> NSImage? {
        let width = width ?? w.width
        guard width > 0 else { return nil }
        let key = w.type + w.options.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined() + "\(width)"
        if let c = cache[key] { return c }
        let saved = Clock.demoTime
        Clock.demoTime = 2
        defer { Clock.demoTime = saved }
        env.system.demo(2); env.network.demo(2); env.media.demo()
        var c = w.config
        var o = c.options; o["width"] = width; c = WidgetConfig(type: c.type, options: o)
        guard let v = Registry.make(c, env: env) else { return nil }
        v.translatesAutoresizingMaskIntoConstraints = true
        v.frame = NSRect(x: 0, y: 0, width: width, height: 30)
        let holder = NSView(frame: v.frame); holder.addSubview(v)
        v.update(); for f in 1...6 { v.animate(frame: f) }
        v.subviews.forEach { $0.needsDisplay = true }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: width, height: 30)
        v.cacheDisplay(in: v.bounds, to: rep)
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        cache[key] = img
        return img
    }

    static func clear() { cache.removeAll() }
}

final class CustomizerModel: ObservableObject {
    @Published var pages: [EditablePage] = []
    @Published var selectedPage: UUID?
    @Published var tab = 0                        // 0 = Touch Bar, 1 = Notch
    @Published var accent: String = "#4C9BFF" { didSet { changed() } }
    @Published var keepAwake = false { didSet { changed() } }
    @Published var chime = false { didSet { changed() } }
    @Published var boot = true { didSet { changed() } }
    @Published var smooth = 20.0 { didSet { changed() } }
    @Published var escButton = "auto" { didSet { changed() } }
    @Published var islandMode = "auto" { didSet { changed() } }
    @Published var islandWings = "auto" { didSet { changed() } }
    @Published var islandPeek = true { didSet { changed() } }
    @Published var islandOpen = "hover" { didSet { changed() } }
    @Published var agyTap = "panel" { didSet { changed() } }
    @Published var showIdleSessions = true { didSet { changed() } }
    @Published var activityInStatus = true { didSet { changed() } }
    @Published var panelSeconds = 12.0 { didSet { changed() } }
    @Published var chimeSound = "Glass" { didSet { changed() } }
    @Published var usageRing = "auto" { didSet { changed() } }
    static let sounds = ["Glass", "Hero", "Ping", "Pop", "Purr", "Submarine", "Tink", "Funk", "Bottle", "Blow"]
    @Published var toast: String?
    private var islandExtra: [String: Any] = [:]
    private var loading = false
    private var saveWork: DispatchWorkItem?
    /// The settings file's modification date when we last loaded or saved it.
    private(set) var syncedMtime: Date?

    static func fileMtime() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: AppConfig.url.path))?[.modificationDate] as? Date
    }

    /// Re-reads the file if someone (you, in a text editor) changed it since we last looked.
    func reloadIfChangedOnDisk() {
        guard saveWork == nil || saveWork!.isCancelled, Self.fileMtime() != syncedMtime else { return }
        load()
    }
    private var undoStack: [[EditablePage]] = []

    static let accents: [(String, String)] = [("Antigravity", "#4C9BFF"), ("Cosmic", "#4C9BFF"), ("Mint", "#3CCB8B"),
                                              ("Grape", "#A47CF3"), ("Rose", "#FF6B8B"), ("Graphite", "#9AA0A6")]

    init() { load() }

    func load() {
        loading = true
        defer { loading = false }
        let (c, err) = AppConfig.load()
        if err != nil {
            // The file has a typo. Keep a copy before anything here overwrites it.
            let bak = AppConfig.url.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: bak)
            try? FileManager.default.copyItem(at: AppConfig.url, to: bak)
            DispatchQueue.main.async { [weak self] in self?.flash("Your settings file had a typo. Saved a copy as config.json.bak") }
        }
        syncedMtime = Self.fileMtime()
        accent = c.accent.map { Self.hex($0) } ?? "#4C9BFF"
        keepAwake = c.keepAwake; chime = c.chime; boot = c.bootAnimation
        smooth = c.fps; escButton = c.escButton
        islandMode = c.island["mode"] as? String ?? "auto"
        islandWings = c.island["wings"] as? String ?? "auto"
        islandPeek = (c.island["peek"] as? Bool) ?? true
        islandOpen = c.island["open"] as? String ?? "hover"
        agyTap = c.prefs.agyTap; showIdleSessions = c.prefs.showIdleSessions; activityInStatus = c.prefs.activityInStatus
        panelSeconds = c.prefs.panelSeconds; chimeSound = c.prefs.chimeSound; usageRing = c.prefs.usageRing
        islandExtra = c.island
        var ps = c.pages.map { EditablePage(name: $0.name, items: $0.items.map(EditableWidget.init)) }
        let rows = (c.island["rows"] as? [[Any]]) ?? IslandController.defaultRows
        for (i, r) in rows.enumerated() {
            ps.append(EditablePage(name: "Row \(i + 1)", items: r.compactMap(WidgetConfig.init).map(EditableWidget.init), isIslandRow: true))
        }
        pages = ps
        selectedPage = pages.first?.id
    }

    static func hex(_ c: NSColor) -> String {
        guard let s = c.usingColorSpace(.sRGB) else { return "#4C9BFF" }
        return String(format: "#%02X%02X%02X", Int(s.redComponent * 255), Int(s.greenComponent * 255), Int(s.blueComponent * 255))
    }

    var visiblePages: [EditablePage] { pages.filter { $0.isIslandRow == (tab == 1) } }
    var pageIndex: Int? { pages.firstIndex { $0.id == selectedPage } }
    var capacity: CGFloat { (pageIndex.map { pages[$0].isIslandRow } ?? false) ? 492 : 1004 }

    var used: CGFloat {
        guard let i = pageIndex else { return 0 }
        let items = pages[i].items
        return items.reduce(0) { $0 + $1.width } + CGFloat(max(0, items.count - 1)) * 8
    }

    func fits(_ type: String) -> Bool {
        let w = EditableWidget(type: type, options: defaults(for: type)).width
        return used + w + 8 <= capacity + 0.5
    }

    private func defaults(for type: String) -> [String: String] {
        switch type {
        case "brightness", "volume": return ["style": "compact"]
        case "page": return ["target": "tools"]
        case "world-clock": return ["timezone": "Europe/London"]
        case "app": return ["app": "Safari"]
        default: return [:]
        }
    }

    // MARK: Edits (each one saves automatically)

    private func snapshot() { undoStack.append(pages); if undoStack.count > 30 { undoStack.removeFirst() } }

    func add(_ type: String) {
        guard let i = pageIndex else { return }
        snapshot()
        var w = EditableWidget(type: type, options: defaults(for: type))
        if pages[i].isIslandRow, w.width > 200 { w.options["width"] = "200" }
        // keep the right-hand group (brightness / volume) at the end
        let insertAt = pages[i].items.firstIndex { $0.isFlexSpace } ?? pages[i].items.count
        pages[i].items.insert(w, at: insertAt)
        flash("Added \(Catalog.name(type))")
        changed()
    }

    func remove(_ id: UUID) {
        guard let i = pageIndex, let w = pages[i].items.first(where: { $0.id == id }) else { return }
        snapshot()
        pages[i].items.removeAll { $0.id == id }
        flash("Removed \(Catalog.name(w.type))")
        changed()
    }

    func move(_ id: UUID, before target: UUID) {
        guard let i = pageIndex, let from = pages[i].items.firstIndex(where: { $0.id == id }),
              let to = pages[i].items.firstIndex(where: { $0.id == target }), from != to else { return }
        let item = pages[i].items.remove(at: from)
        pages[i].items.insert(item, at: to)
        changed()
    }

    func setOption(_ id: UUID, _ key: String, _ value: String?) {
        guard let i = pageIndex, let j = pages[i].items.firstIndex(where: { $0.id == id }) else { return }
        if key == "size" {
            let base = Registry.all.first { $0.name == pages[i].items[j].type }?.type.defaultWidth ?? 100
            pages[i].items[j].options["width"] = value.flatMap(Double.init).map { String(Int(Double(base) * $0)) }
        } else {
            pages[i].items[j].options[key] = (value?.isEmpty ?? true) ? nil : value
        }
        changed()
    }

    func applyPreset(_ items: [Any]) {
        guard let i = pages.firstIndex(where: { !$0.isIslandRow && $0.name == "main" }) ?? pages.firstIndex(where: { !$0.isIslandRow }) else { return }
        snapshot()
        pages[i].items = items.compactMap(WidgetConfig.init).map(EditableWidget.init)
        selectedPage = pages[i].id
        tab = 0
        flash("Applied — tap Undo to go back")
        changed()
    }

    func undo() {
        guard let prev = undoStack.popLast() else { return }
        let sel = selectedPage.flatMap { id in pages.firstIndex { $0.id == id } }
        pages = prev
        if let sel, sel < pages.count { selectedPage = pages[sel].id }
        changed()
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func resetAll() {
        snapshot()
        try? AppConfig.defaultJSON.write(to: AppConfig.url, atomically: true, encoding: .utf8)
        load()
        flash("Back to the original layout")
    }

    private func flash(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in if self?.toast == s { self?.toast = nil } }
    }

    func changed() {
        guard !loading else { return }
        objectWillChange.send()
        saveWork?.cancel()
        let target = AppConfig.url      // a delayed save must land in the file it was made for
        let w = DispatchWorkItem { [weak self] in self?.save(to: target); self?.saveWork = nil }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    /// Writes any change that's still waiting for its debounce right now.
    func flush() {
        guard let w = saveWork, !w.isCancelled else { return }
        w.cancel()
        save()
    }

    func save(to url: URL = AppConfig.url) {
        var root: [String: Any] = ["accent": accent, "escButton": escButton, "fps": Int(smooth),
                                   "keepAwake": keepAwake, "chime": chime, "bootAnimation": boot]
        root["pages"] = pages.filter { !$0.isIslandRow }.map { ["name": $0.name, "items": $0.items.map(\.json)] as [String: Any] }
        var prefs = Prefs()
        prefs.agyTap = agyTap; prefs.showIdleSessions = showIdleSessions; prefs.activityInStatus = activityInStatus
        prefs.panelSeconds = panelSeconds; prefs.chimeSound = chimeSound; prefs.usageRing = usageRing
        prefs.write(into: &root)
        var island = islandExtra
        island["mode"] = islandMode
        island["wings"] = islandWings
        island["peek"] = islandPeek
        island["open"] = islandOpen
        island["rows"] = pages.filter(\.isIslandRow).map { $0.items.map(\.json) }
        root["island"] = island
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]) else { return }
        let header = "// AntigravityBar settings — made with Customize…  (every option: https://github.com/DouglasTeyh/antigravity-touch-bar#customize)\n"
        try? (header + String(decoding: data, as: UTF8.self) + "\n").write(to: url, atomically: true, encoding: .utf8)
        if url == AppConfig.url { syncedMtime = Self.fileMtime() }
    }
}

// MARK: - Views

private extension Color {
    init(hex: String) { self = Color(nsColor: Theme.hex(hex) ?? Theme.cosmicBlue) }
    static let card = Color(nsColor: NSColor(white: 1, alpha: 0.06))
}

struct CustomizerView: View {
    @ObservedObject var model: CustomizerModel
    @State private var category: Category? = nil
    @State private var showAdvanced = false
    @State private var editing: UUID?
    @State private var dragging: UUID?
    @State private var hovered: UUID?

    var accent: Color { Color(hex: model.accent) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                barCard
                presets
                gallery
                settings
            }
            .padding(28)
        }
        .frame(minWidth: 940, minHeight: 680)
        .background(Color(nsColor: Theme.rgb(0x1A1816)))
        .overlay(alignment: .bottom) { toast }
        .preferredColorScheme(.dark)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(nsImage: Agy.icon(height: 34)).interpolation(.none)
            VStack(alignment: .leading, spacing: 3) {
                Text("Make it yours").font(.system(size: 26, weight: .bold, design: .serif))
                Text("Drag to rearrange · click − to remove · click a widget for options. Changes show up instantly.")
                    .font(.callout).foregroundColor(.secondary)
            }
            Spacer()
            if model.canUndo { Button("Undo") { model.undo() }.keyboardShortcut("z") }
            Button("Done") { NSApp.keyWindow?.close() }.keyboardShortcut(.defaultAction).tint(accent).buttonStyle(.borderedProminent)
        }
    }

    // MARK: Your bar

    private var barCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $model.tab) {
                    Text("Touch Bar").tag(0)
                    Text("Notch").tag(1)
                }
                .pickerStyle(.segmented).frame(width: 220).labelsHidden()
                .onChange(of: model.tab) { _ in model.selectedPage = model.visiblePages.first?.id }
                Spacer()
                HStack(spacing: 6) {
                    ForEach(model.visiblePages) { p in
                        Button(p.title) { model.selectedPage = p.id }
                            .buttonStyle(Pill(selected: model.selectedPage == p.id, accent: accent))
                    }
                }
            }
            if model.tab == 1 {
                Text("On Macs without a Touch Bar, these rows appear when you hover the notch.")
                    .font(.caption).foregroundColor(.secondary)
            }
            preview
            spaceMeter
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.card))
    }

    private var preview: some View {
        let scale: CGFloat = model.capacity > 600 ? 0.86 : 1.5
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 12).fill(Color.black)
                .frame(width: model.capacity * scale + 16, height: 30 * scale + 20)
            HStack(spacing: 8 * scale) {
                if let i = model.pageIndex {
                    ForEach(Array(model.pages[i].items.enumerated()), id: \.element.id) { idx, w in
                        tile(w, scale: scale, index: idx)
                    }
                }
            }
            .padding(.horizontal, 8)
            .frame(width: model.capacity * scale + 16, alignment: .leading)
        }
    }

    @ViewBuilder
    private func tile(_ w: EditableWidget, scale: CGFloat, index: Int) -> some View {
        if w.isFlexSpace {
            Spacer(minLength: 12 * scale)
                .frame(height: 30 * scale)
                .onDrop(of: [UTType.text], delegate: Reorder(target: w.id, model: model, dragging: $dragging))
        } else {
            ZStack(alignment: .topLeading) {
                Group {
                    if let img = PreviewRenderer.image(w) {
                        Image(nsImage: img).resizable().frame(width: w.width * scale, height: 30 * scale)
                    } else {
                        RoundedRectangle(cornerRadius: 6).fill(Color.card).frame(width: w.width * scale, height: 30 * scale)
                    }
                }
                .opacity(dragging == w.id ? 0.35 : 1)
                .scaleEffect(hovered == w.id ? 1.04 : 1)
                .shadow(color: hovered == w.id ? accent.opacity(0.6) : .clear, radius: 6)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: hovered)
                .onHover { inside in hovered = inside ? w.id : (hovered == w.id ? nil : hovered) }
                .onTapGesture { editing = w.id }
                .popover(isPresented: Binding(get: { editing == w.id }, set: { if !$0 { editing = nil } })) { optionsSheet(w) }
                .help(Catalog.name(w.type))

                Button { model.remove(w.id) } label: {
                    Image(systemName: "minus.circle.fill").font(.system(size: 15)).foregroundStyle(.white, Color(white: 0.35))
                }
                .buttonStyle(.plain)
                .offset(x: -6, y: -6)
            }
            .onDrag { dragging = w.id; return NSItemProvider(object: w.id.uuidString as NSString) }
            .onDrop(of: [UTType.text], delegate: Reorder(target: w.id, model: model, dragging: $dragging))
        }
    }

    private var spaceMeter: some View {
        let frac = min(1, model.used / model.capacity)
        return HStack(spacing: 10) {
            ProgressView(value: frac).tint(frac > 0.97 ? .orange : accent).frame(width: 160)
            Text(frac > 0.97 ? "Full — remove something to add more" : "\(Int((1 - frac) * 100))% space left")
                .font(.caption).foregroundColor(.secondary)
        }
    }

    // MARK: Options popover (plain language)

    private func optionsSheet(_ w: EditableWidget) -> some View {
        let entry = Catalog.entry(w.type)
        return VStack(alignment: .leading, spacing: 14) {
            Text(entry?.name ?? w.type).font(.headline)
            Text(entry?.blurb ?? "").font(.caption).foregroundColor(.secondary)
            ForEach(entry?.options ?? [], id: \.key) { opt in optionRow(w, opt) }
            if (entry?.options ?? []).isEmpty { Text("Nothing to set — it just works.").font(.caption).foregroundColor(.secondary) }
            Divider()
            Button(role: .destructive) { editing = nil; model.remove(w.id) } label: { Label("Remove", systemImage: "minus.circle") }
        }
        .padding(18)
        .frame(width: 270)
    }

    @ViewBuilder
    private func optionRow(_ w: EditableWidget, _ opt: OptionSpec) -> some View {
        let current: String = {
            if opt.key == "size" {
                let base = Registry.all.first { $0.name == w.type }?.type.defaultWidth ?? 100
                let ratio = Double(w.width / base)
                return Catalog.sizes.min { abs(Double($0.1)! - ratio) < abs(Double($1.1)! - ratio) }?.1 ?? "1"
            }
            return w.options[opt.key] ?? ""
        }()
        switch opt.kind {
        case .choice(let choices):
            Picker(opt.label, selection: Binding(get: { current }, set: { model.setOption(w.id, opt.key, $0) })) {
                ForEach(choices, id: \.1) { Text($0.0).tag($0.1) }
            }
        case .stepper(let lo, let hi, let step, let unit):
            let v = Int(current) ?? 25
            Stepper("\(opt.label): \(v) \(unit)", value: Binding(get: { v }, set: { model.setOption(w.id, opt.key, String($0)) }), in: lo...hi, step: step)
        case .text(let placeholder):
            TextField(opt.label, text: Binding(get: { current }, set: { model.setOption(w.id, opt.key, $0) }), prompt: Text(placeholder))
        case .toggle:
            Toggle(opt.label, isOn: Binding(get: { current == "true" }, set: { model.setOption(w.id, opt.key, $0 ? "true" : nil) }))
        }
    }

    // MARK: Starter looks

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Starter looks").font(.title3.bold())
            Text("One tap sets up your main page. You can still change anything after.").font(.callout).foregroundColor(.secondary)
            HStack(spacing: 12) {
                ForEach(Presets.all, id: \.name) { p in
                    Button { model.applyPreset(p.items) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            presetThumb(p.items)
                            Text(p.name).font(.headline)
                            Text(p.blurb).font(.caption).foregroundColor(.secondary).lineLimit(2)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.card))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func presetThumb(_ items: [Any]) -> some View {
        let ws = items.compactMap(WidgetConfig.init).map(EditableWidget.init)
        let s: CGFloat = 190 / 1004
        return HStack(spacing: 8 * s) {
            ForEach(ws) { w in
                if w.isFlexSpace { Spacer(minLength: 2) }
                else if let img = PreviewRenderer.image(w) { Image(nsImage: img).resizable().frame(width: w.width * s, height: 30 * s) }
            }
        }
        .frame(width: 190, height: 30 * s + 8, alignment: .leading)
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black))
    }

    // MARK: Gallery

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Add widgets").font(.title3.bold())
                Spacer()
                Button("All") { category = nil }.buttonStyle(Pill(selected: category == nil, accent: accent))
                ForEach(Category.allCases, id: \.self) { c in
                    Button(c.rawValue) { category = c }.buttonStyle(Pill(selected: category == c, accent: accent))
                }
            }
            let entries = Catalog.entries.filter { !$0.advanced && (category == nil || $0.category == category) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                ForEach(entries, id: \.type) { e in galleryCard(e) }
            }
        }
    }

    private func galleryCard(_ e: CatalogEntry) -> some View {
        let w = EditableWidget(type: e.type, options: e.type == "brightness" || e.type == "volume" ? ["style": "compact"] : [:])
        let fits = model.fits(e.type)
        let pw = min(w.width, 180)
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.black).frame(height: 44)
                if let img = PreviewRenderer.image(w, width: pw) {
                    Image(nsImage: img).resizable().frame(width: pw * 0.95, height: 28.5)
                }
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).font(.headline)
                    Text(e.blurb).font(.caption).foregroundColor(.secondary).lineLimit(2)
                }
                Spacer()
                Button { model.add(e.type) } label: {
                    Image(systemName: "plus.circle.fill").font(.system(size: 22)).foregroundStyle(.white, fits ? accent : .gray)
                }
                .buttonStyle(.plain)
                .disabled(!fits)
                .help(fits ? "Add to this page" : "No space left on this page")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.card))
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(.title3.bold()).padding(.bottom, 10)
            VStack(spacing: 0) {
                settingRow("sparkles", "Startup animation", "Agy builds your bar when your Mac starts") { Toggle("", isOn: $model.boot).labelsHidden() }
                Divider().padding(.leading, 52)
                settingRow("sun.max.fill", "Keep Touch Bar on", "Stops it dimming while you use your Mac") { Toggle("", isOn: $model.keepAwake).labelsHidden() }
                Divider().padding(.leading, 52)
                settingRow("bell.fill", "Sound when Antigravity finishes", "A soft chime when a reply is ready") {
                    HStack(spacing: 8) {
                        if model.chime {
                            Picker("", selection: $model.chimeSound) { ForEach(CustomizerModel.sounds, id: \.self) { Text($0).tag($0) } }
                                .labelsHidden().frame(width: 110)
                                .onChange(of: model.chimeSound) { v in NSSound(named: v)?.play() }
                        }
                        Toggle("", isOn: $model.chime).labelsHidden()
                    }
                }
                Divider().padding(.leading, 52)
                settingRow("rectangle.stack.fill", "Tapping the Antigravity status", "Show every session at once, or jump straight to the one that needs you") {
                    Picker("", selection: $model.agyTap) { Text("Show all sessions").tag("panel"); Text("Jump to session").tag("jump") }
                        .labelsHidden().frame(width: 170)
                }
                Divider().padding(.leading, 52)
                settingRow("text.alignleft", "Show what Antigravity is doing", "\"Editing Widget.swift\" next to the timer while it works") { Toggle("", isOn: $model.activityInStatus).labelsHidden() }
                Divider().padding(.leading, 52)
                settingRow("moon.zzz.fill", "List idle sessions too", "In the all-sessions view, not just the ones working or waiting") { Toggle("", isOn: $model.showIdleSessions).labelsHidden() }
                Divider().padding(.leading, 52)
                settingRow("gauge.with.dots.needle.50percent", "Usage ring shows", "The plan limit on the Antigravity usage widget") {
                    Picker("", selection: $model.usageRing) { Text("Automatic").tag("auto"); Text("5-hour").tag("5h"); Text("Weekly").tag("week") }
                        .labelsHidden().frame(width: 120)
                }
                Divider().padding(.leading, 52)
                settingRow("timer", "Expanded views close after", "Usage, sessions, DJ deck, clock… with no touch") {
                    Picker("", selection: $model.panelSeconds) {
                        Text("5 seconds").tag(5.0); Text("12 seconds").tag(12.0); Text("30 seconds").tag(30.0); Text("1 minute").tag(60.0)
                    }.labelsHidden().frame(width: 120)
                }
                Divider().padding(.leading, 52)
                settingRow("paintpalette.fill", "Color", "Used for highlights") {
                    HStack(spacing: 8) {
                        ForEach(CustomizerModel.accents, id: \.1) { name, hex in
                            Circle().fill(Color(hex: hex)).frame(width: 20, height: 20)
                                .overlay(Circle().stroke(Color.white, lineWidth: model.accent.uppercased() == hex ? 2 : 0))
                                .onTapGesture { model.accent = hex; PreviewRenderer.clear() }
                                .help(name)
                        }
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.card))

            DisclosureGroup(isExpanded: $showAdvanced) {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("On-screen Esc key", selection: $model.escButton) {
                        Text("Automatic").tag("auto"); Text("Always").tag("always"); Text("Never").tag("never")
                    }
                    Picker("Notch island", selection: $model.islandMode) {
                        Text("Automatic (no Touch Bar, or lid closed)").tag("auto"); Text("Always on").tag("on"); Text("Off").tag("off")
                    }
                    Picker("Notch opens on", selection: $model.islandOpen) { Text("Hover").tag("hover"); Text("Click").tag("click") }
                    Picker("Status beside the notch", selection: $model.islandWings) {
                        Text("While Antigravity works or music plays").tag("auto"); Text("Always").tag("always"); Text("Never").tag("never")
                    }
                    Toggle("Drop down when Antigravity finishes, needs you, or the song changes", isOn: $model.islandPeek)
                    HStack {
                        Text("Animation")
                        Text("Battery saver").font(.caption).foregroundColor(.secondary)
                        Slider(value: $model.smooth, in: 12...30, step: 2)
                        Text("Smoother").font(.caption).foregroundColor(.secondary)
                    }
                    Text("More widgets (shortcut keys, scripts, custom buttons) and every option live in the settings file.")
                        .font(.caption).foregroundColor(.secondary)
                    HStack {
                        Button("Open settings file") { NSWorkspace.shared.open(AppConfig.url) }
                        Button("Reset everything", role: .destructive) { model.resetAll(); PreviewRenderer.clear() }
                    }
                }
                .padding(.top, 10)
            } label: { Text("Advanced").font(.headline) }
            .padding(.top, 16)
        }
    }

    private func settingRow<C: View>(_ symbol: String, _ title: String, _ sub: String, @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 7).fill(accent))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(sub).font(.caption).foregroundColor(.secondary)
            }
            Spacer()
            control()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    private var toast: some View {
        Group {
            if let t = model.toast {
                Text(t).font(.callout.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Capsule().fill(Color(white: 0.18))).padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3), value: model.toast)
    }
}

/// Rounded "chip" buttons, like iOS filter pills.
struct Pill: ButtonStyle {
    let selected: Bool
    let accent: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 5)
            .background(Capsule().fill(selected ? accent : Color(nsColor: NSColor(white: 1, alpha: 0.06))))
            .foregroundColor(selected ? .white : .primary)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Drag-to-reorder for the preview tiles.
struct Reorder: DropDelegate {
    let target: UUID
    let model: CustomizerModel
    @Binding var dragging: UUID?
    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target else { return }
        withAnimation(.spring(response: 0.25)) { model.move(d, before: target) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { dragging = nil; return true }
}

final class CustomizerWindow {
    static var shared: NSWindow?
    static var model: CustomizerModel?
    private static var keyObserver: NSObjectProtocol?

    static func show() {
        if let w = shared {
            model?.reloadIfChangedOnDisk()
            w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return
        }
        let model = CustomizerModel()
        Self.model = model
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Customize AntigravityBar"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.contentView = NSHostingView(rootView: CustomizerView(model: model))
        w.center()
        w.isReleasedWhenClosed = false
        shared = w
        // Coming back from editing config.json by hand? Pick up those edits instead of saving over them.
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { _ in
            model.reloadIfChangedOnDisk()
        }
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
