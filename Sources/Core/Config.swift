import AppKit

/// One widget entry from config.json. Either a string ("clock", "page:tools")
/// or an object ({ "type": "clock", "width": 90, ... }).
struct WidgetConfig {
    let type: String
    let options: [String: Any]

    init(type: String, options: [String: Any] = [:]) {
        self.type = type
        self.options = options
    }

    init?(_ any: Any) {
        if let s = any as? String {
            let parts = s.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                self.init(type: parts[0], options: ["target": parts[1]])
            } else {
                self.init(type: s)
            }
        } else if let d = any as? [String: Any], let t = d["type"] as? String {
            self.init(type: t, options: d)
        } else {
            return nil
        }
    }

    func string(_ k: String) -> String? {
        if let s = options[k] as? String { return s }
        return (options[k] as? NSNumber)?.stringValue
    }

    func number(_ k: String) -> Double? {
        if let n = options[k] as? NSNumber { return n.doubleValue }
        return (options[k] as? String).flatMap(Double.init)
    }

    func bool(_ k: String) -> Bool? { (options[k] as? NSNumber)?.boolValue }
    func color(_ k: String) -> NSColor? { string(k).flatMap(Theme.hex) }
    func strings(_ k: String) -> [String]? { options[k] as? [String] }
}

struct PageConfig {
    let name: String
    let items: [WidgetConfig]
}

/// Smaller behaviour settings (all optional in config.json; Customize… edits them).
struct Prefs {
    var agyTap = "panel"           // tapping Antigravity status: "panel" (every session) | "jump" (active session)
    var showIdleSessions = true    // Antigravity panel: also list idle sessions
    var panelSeconds: Double = 12  // expanded views close after this long without a touch
    var chimeSound = "Glass"       // macOS sound played when Antigravity finishes (if chime is on)
    var activityInStatus = true    // Antigravity status: show what the agent is doing ("Editing Foo.swift")
    var usageRing = "auto"         // agy-usage ring: "auto" | "5h" | "week"
    var quotaGroup = "auto"        // agy-limits / ring group: "auto" | "gemini" | "3p"

    init() {}
    init(_ root: [String: Any]) {
        agyTap = root["agyTap"] as? String ?? agyTap
        showIdleSessions = (root["showIdleSessions"] as? NSNumber)?.boolValue ?? showIdleSessions
        panelSeconds = min(120, max(3, (root["panelSeconds"] as? NSNumber)?.doubleValue ?? panelSeconds))
        chimeSound = root["chimeSound"] as? String ?? chimeSound
        activityInStatus = (root["activityInStatus"] as? NSNumber)?.boolValue ?? activityInStatus
        usageRing = root["usageRing"] as? String ?? usageRing
        quotaGroup = root["quotaGroup"] as? String ?? quotaGroup
    }
    func write(into root: inout [String: Any]) {
        root["agyTap"] = agyTap; root["showIdleSessions"] = showIdleSessions; root["panelSeconds"] = panelSeconds
        root["chimeSound"] = chimeSound; root["activityInStatus"] = activityInStatus; root["usageRing"] = usageRing
        root["quotaGroup"] = quotaGroup
    }
}

struct AppConfig {
    var pages: [PageConfig] = []
    var accent: NSColor?
    var escButton = "auto"        // auto | always | never
    var fps: Double = 20
    var chime = false
    var keepAwake = false          // stop macOS dimming the Touch Bar while you're using the Mac
    var bootAnimation = true       // 5-second intro where Agy builds the bar
    var onlyWhenAntigravityOpen = false // only activate Touch Bar when Antigravity Desktop, IDE, or CLI is open
    var island: [String: Any] = [:] // Dynamic-Island mode for notch Macs
    var prefs = Prefs()

    static var dir: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".antigravitybar") }
    /// Tests point this at a scratch copy so they never touch your real settings.
    static var overrideURL: URL?
    static var url: URL { overrideURL ?? dir.appendingPathComponent("config.json") }

    /// Loads ~/.antigravitybar/config.json, creating it from the default on first run.
    /// Returns the default config plus an error message if the user's file can't be parsed.
    static func load() -> (AppConfig, String?) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? defaultJSON.write(to: url, atomically: true, encoding: .utf8)
        }
        guard let data = try? Data(contentsOf: url) else { return (try! parse(Data(defaultJSON.utf8)), nil) }
        do {
            return (try parse(data), nil)
        } catch {
            return (try! parse(Data(defaultJSON.utf8)), "config.json: \(error.localizedDescription)")
        }
    }

    static func parse(_ data: Data) throws -> AppConfig {
        let cleaned = relaxJSON(String(decoding: data, as: UTF8.self))
        guard let root = try JSONSerialization.jsonObject(with: Data(cleaned.utf8)) as? [String: Any] else {
            throw NSError(domain: "AntigravityBar", code: 1, userInfo: [NSLocalizedDescriptionKey: "top level must be an object"])
        }
        var c = AppConfig()
        c.accent = (root["accent"] as? String).flatMap(Theme.hex)
        c.escButton = root["escButton"] as? String ?? "auto"
        c.fps = min(60, max(5, (root["fps"] as? NSNumber)?.doubleValue ?? 20))
        c.chime = (root["chime"] as? NSNumber)?.boolValue ?? false
        c.keepAwake = (root["keepAwake"] as? NSNumber)?.boolValue ?? false
        c.bootAnimation = (root["bootAnimation"] as? NSNumber)?.boolValue ?? true
        c.onlyWhenAntigravityOpen = (root["onlyWhenAntigravityOpen"] as? NSNumber)?.boolValue ?? false
        c.island = root["island"] as? [String: Any] ?? [:]
        c.prefs = Prefs(root)
        for p in root["pages"] as? [[String: Any]] ?? [] {
            let items = (p["items"] as? [Any] ?? []).compactMap(WidgetConfig.init)
            c.pages.append(PageConfig(name: p["name"] as? String ?? "page\(c.pages.count + 1)", items: items))
        }
        if c.pages.isEmpty {
            throw NSError(domain: "AntigravityBar", code: 2, userInfo: [NSLocalizedDescriptionKey: "no pages defined"])
        }
        return c
    }

    /// Lets config.json contain // comments and trailing commas.
    static func relaxJSON(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var inString = false, escaped = false
        var it = Array(s)
        var i = 0
        while i < it.count {
            let ch = it[i]
            if inString {
                out.append(ch)
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                i += 1
                continue
            }
            if ch == "\"" { inString = true; out.append(ch); i += 1; continue }
            if ch == "/", i + 1 < it.count, it[i + 1] == "/" {
                while i < it.count, it[i] != "\n" { i += 1 }
                continue
            }
            if ch == "," {
                var j = i + 1
                while j < it.count, it[j].isWhitespace { j += 1 }
                if j < it.count, it[j] == "}" || it[j] == "]" { i += 1; continue }
            }
            out.append(ch)
            i += 1
        }
        it.removeAll()
        return out
    }

    // MARK: Default config (written to ~/.antigravitybar/config.json on first launch)

    static let defaultJSON = """
    // AntigravityBar config. Save this file and the Touch Bar reloads instantly.
    // Each item is a widget name ("clock") or an object ({ "type": "clock", "width": 90 }).
    // Every widget accepts: "width", "tap", "hold" (actions like "open:/Applications/Safari.app",
    // "url:https://…", "shell:say hi", "keys:cmd+shift+4", "page:tools").
    // All widgets + options: https://github.com/DouglasTeyh/antigravity-touch-bar#all-49-widgets
    {
      "accent": "#4C9BFF",
      "escButton": "auto",      // "auto" adds an Esc key on Macs without a physical one
      "fps": 20,                // animation frame rate (12 = lightest, 30 = silkiest)
      "keepAwake": false,       // true = never let macOS dim/turn off the Touch Bar while you use the Mac
      "onlyWhenAntigravityOpen": false, // true = only show Touch Bar when Antigravity Desktop, IDE, or CLI is open
      "pages": [
        {
          "name": "main",
          "items": [
            "page:tools",
            { "type": "antigravity", "width": 286 },
            { "type": "agy-usage", "width": 146 },
            { "type": "now-playing", "width": 170 },
            { "type": "stats", "width": 92, "priority": "low" },
            { "type": "clock", "width": 82 },
            "spacer",
            { "type": "brightness", "style": "compact" },
            { "type": "volume", "style": "compact" },
            { "type": "fan", "style": "compact" }
          ]
        },
        {
          "name": "tools",
          "items": [
            "page:main",
            "caffeinate", "dark-mode", "night-shift", "mic-mute", "screenshot", "lock",
            "agy-new", "agy-ide", "app-keys", "page:system",
            "spacer",
            { "type": "brightness", "width": 100 },
            { "type": "volume", "width": 100 }
          ]
        },
        {
          "name": "system",
          "items": [
            "page:main",
            { "type": "cpu-graph", "width": 120 },
            "memory", "network", "disk", "battery", "uptime",
            { "type": "world-clock", "timezone": "Europe/London", "label": "LDN" },
            "spacer",
            "page:fkeys"
          ]
        },
        {
          "name": "fkeys",
          "items": ["page:main", "fkeys"]
        }
      ]
    }

    """
}
