import AppKit

/// What's playing — in ANY app: YouTube Music, YouTube in Safari/Chrome/Arc/Brave/Edge,
/// Spotify, Apple Music, Podcasts, VLC, IINA… It reads the system's "Now Playing" info
/// (the same thing Control Center shows) through a small helper that runs inside Apple's own
/// /usr/bin/perl, because macOS 15.4+ only lets Apple-signed processes read it.
/// The helper is event-driven (no polling) and quits as soon as AntigravityBar does.
/// If it can't start, AntigravityBar falls back to asking Spotify / Music directly via AppleScript.
final class MediaMonitor {
    struct Track: Equatable {
        var title: String
        var artist: String
        var album: String
        var playing: Bool
        var position: Double
        var duration: Double
        var player: String          // app display name, e.g. "YouTube Music", "Google Chrome"
        var bundle: String = ""
        var artworkURL: String = ""
        var fetched: Double = Clock.t()

        var livePosition: Double {
            guard playing else { return position }
            return duration > 0 ? min(duration, position + (Clock.t() - fetched)) : position + (Clock.t() - fetched)
        }

        static func == (a: Track, b: Track) -> Bool { a.title == b.title && a.artist == b.artist && a.bundle == b.bundle }
    }

    private(set) var track: Track?
    private(set) var artwork: NSImage?
    private(set) var trackChangedAt = Clock.t()
    /// Set when macOS blocked the AppleScript fallback (Automation permission denied).
    private(set) var needsPermission: String?
    /// Called on the main thread whenever the track changes (used by the notch island).
    var onTrackChange: ((Track?) -> Void)?

    // Universal adapter
    private var adapter: Process?
    private var adapterIn: FileHandle?
    private var adapterFailures = 0
    private var buffer = Data()
    var usingAdapter: Bool { adapter?.isRunning == true }

    // AppleScript fallback
    private var busy = false
    private var artworkKey = ""
    private let queue = DispatchQueue(label: "antigravitybar.media", qos: .utility)

    func poll() {
        if Clock.isDemo { return }
        if usingAdapter { return }
        if adapter == nil, adapterFailures < 3, startAdapter() { return }
        legacyPoll()
    }

    // MARK: Controls

    func playPause() {
        // With nothing loaded, a system "play" makes macOS launch Apple Music; open the player you actually use instead.
        if track == nil { Self.openPreferredPlayer(nil); return }
        if usingAdapter { send("toggle"); nudge { $0.playing.toggle() }; return }
        if !Keyboard.media(.playPause) { tell("playpause") }
        nudge { $0.playing.toggle() }
    }

    func next() {
        if usingAdapter { send("next"); return }
        if !Keyboard.media(.next) { tell("next track") }
        refreshSoon()
    }

    func previous() {
        if usingAdapter { send("prev"); return }
        if !Keyboard.media(.previous) { tell("previous track") }
        refreshSoon()
    }

    /// Bring the app that's playing to the front (or, with nothing playing, the one you used last).
    /// Music in a browser: jump straight to the tab that's playing it (YouTube Music, YouTube, SoundCloud…), not just the browser.
    func openPlayer() {
        if let t = track, Self.browsers.contains(t.bundle) {
            let bundle = t.bundle, title = t.title
            DispatchQueue.global(qos: .userInitiated).async {
                if !Self.focusTab(bundle: bundle, title: title) {
                    DispatchQueue.main.async {
                        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                            NSWorkspace.shared.openApplication(at: url, configuration: .init())
                        }
                    }
                }
            }
        } else if let b = track?.bundle, !b.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else if let p = track?.player {
            SystemActions.run("/usr/bin/open", ["-a", p])
        } else {
            Self.openPreferredPlayer(nil)
        }
    }

    private func nudge(_ f: (inout Track) -> Void) {
        guard var t = track else { return }
        t.position = t.livePosition
        t.fetched = Clock.t()
        f(&t)
        track = t
        refreshSoon()
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            if self?.usingAdapter == true { self?.send("refresh") } else { self?.legacyPoll() }
        }
    }

    // MARK: Universal adapter

    private func startAdapter() -> Bool {
        guard let res = Bundle.main.resourceURL else { return false }
        let script = res.appendingPathComponent("nowplaying.pl").path
        let lib = res.appendingPathComponent("NowPlayingAdapter.dylib").path
        let fm = FileManager.default
        guard fm.fileExists(atPath: script), fm.fileExists(atPath: lib), fm.isExecutableFile(atPath: "/usr/bin/perl") else {
            adapterFailures = 3
            return false
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, lib]
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(d) }
        }
        p.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, proc === self.adapter else { return }   // an old helper exiting late isn't news
                self.adapterExited(proc.terminationStatus)
            }
        }
        do {
            try p.run()
            adapter = p
            adapterIn = inp.fileHandleForWriting
            return true
        } catch {
            adapterFailures += 1
            return false
        }
    }

    private func adapterExited(_ status: Int32) {
        adapter = nil
        adapterIn = nil
        adapterFailures += 1
        if adapterFailures < 3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.adapter == nil else { return }
                _ = self.startAdapter()
            }
        }
    }

    private func send(_ cmd: String) {
        try? adapterIn?.write(contentsOf: Data((cmd + "\n").utf8))
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<nl]
            buffer.removeSubrange(buffer.startIndex...nl)
            guard let j = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            if j["error"] != nil { adapterFailures = 3; adapter?.terminate(); continue }
            adapterFailures = 0
            apply(j)
        }
    }

    private func apply(_ j: [String: Any]) {
        // Apps like Claude or Slack register a silent, paused "media session" with no artist or length — not music.
        let silent = !((j["playing"] as? NSNumber)?.boolValue ?? false) && ((j["artist"] as? String) ?? "").isEmpty
            && ((j["duration"] as? NSNumber)?.doubleValue ?? 0) == 0
        guard let title = j["title"] as? String, !title.isEmpty, !silent else {
            if track != nil { track = nil; artwork = nil; onTrackChange?(nil) }
            return
        }
        let bundle = j["bundle"] as? String ?? ""
        if !bundle.isEmpty, bundle != Self.lastPlayerBundle { Self.lastPlayerBundle = bundle }
        let t = Track(title: title,
                      artist: j["artist"] as? String ?? "",
                      album: j["album"] as? String ?? "",
                      playing: (j["playing"] as? NSNumber)?.boolValue ?? false,
                      position: (j["elapsed"] as? NSNumber)?.doubleValue ?? 0,
                      duration: (j["duration"] as? NSNumber)?.doubleValue ?? 0,
                      player: Self.appName(bundle),
                      bundle: bundle,
                      fetched: Clock.t())
        let changed = t != track
        if let art = j["artwork"] as? String {
            artwork = art.isEmpty ? nil : Data(base64Encoded: art).flatMap(NSImage.init(data:))
        }
        if changed { trackChangedAt = Clock.t() }
        let playStateChanged = track?.playing != t.playing
        track = t
        if changed || playStateChanged { onTrackChange?(t) }
    }

    private static var nameCache: [String: String] = [:]
    static func appName(_ bundle: String) -> String {
        if let n = nameCache[bundle] { return n }
        var name = bundle.isEmpty ? "Now Playing" : bundle
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        nameCache[bundle] = name
        return name
    }

    // MARK: AppleScript fallback (Spotify / Music only)

    private static let players: [(name: String, bundle: String)] = [("Spotify", "com.spotify.client"), ("Music", "com.apple.Music")]

    private var runningPlayer: String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return Self.players.first { running.contains($0.bundle) }?.name
    }

    private func legacyPoll() {
        guard !busy else { return }
        guard let player = runningPlayer else {
            if track != nil { track = nil; artwork = nil; artworkKey = ""; onTrackChange?(nil) }
            return
        }
        busy = true
        queue.async { [weak self] in
            let result = Self.query(player)
            let denied = Self.lastError.contains("-1743") || Self.lastError.lowercased().contains("not allowed")
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.needsPermission = denied ? player : nil
                let changed = result != self.track
                if result != nil, changed { self.trackChangedAt = Clock.t() }
                self.track = result
                if changed { self.onTrackChange?(result) }
                if let t = result { self.loadArtwork(for: t) }
            }
        }
    }

    private func tell(_ cmd: String) {
        guard let p = runningPlayer ?? track?.player else { return }
        queue.async { _ = Self.osascript("tell application \"\(p)\" to \(cmd)") }
    }

    private static func query(_ player: String) -> Track? {
        let sep = "‖"
        let art = player == "Spotify" ? "(artwork url of t)" : "\"\""
        let dur = player == "Spotify" ? "((duration of t) / 1000 as string)" : "(duration of t as string)"
        let script = """
        tell application "\(player)"
          if player state is stopped then return ""
          set t to current track
          return (name of t) & "\(sep)" & (artist of t) & "\(sep)" & (album of t) & "\(sep)" & (player state as string) & "\(sep)" & (player position as string) & "\(sep)" & \(dur) & "\(sep)" & \(art)
        end tell
        """
        guard let out = osascript(script), !out.isEmpty else { return nil }
        let f = out.components(separatedBy: sep)
        guard f.count >= 7 else { return nil }
        let num = { (s: String) in Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return Track(title: f[0], artist: f[1], album: f[2], playing: f[3] == "playing", position: num(f[4]),
                     duration: num(f[5]), player: player, bundle: player == "Spotify" ? "com.spotify.client" : "com.apple.Music",
                     artworkURL: f[6])
    }

    private(set) static var lastError = ""

    @discardableResult
    static func osascript(_ source: String) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        lastError = String(decoding: errData, as: UTF8.self)
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The app that last played something (remembered across launches), e.g. "com.google.Chrome".
    static var lastPlayerBundle: String? {
        get { UserDefaults.standard.string(forKey: "lastPlayerBundle") }
        set { UserDefaults.standard.set(newValue, forKey: "lastPlayerBundle") }
    }
    static var lastPlayerName: String? { lastPlayerBundle.map(appName) }

    private static let browsers: Set<String> = ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "com.brave.Browser",
                                                "com.microsoft.edgemac", "org.mozilla.firefox", "com.operasoftware.Opera", "com.vivaldi.Vivaldi"]

    private static let chromium: Set<String> = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "com.vivaldi.Vivaldi",
                                                "com.operasoftware.Opera", "company.thebrowser.Browser"]
    /// Where music usually plays in a browser, best guess first (used when no tab title matches the song).
    private static let musicSites = ["music.youtube.com", "open.spotify.com", "soundcloud.com", "youtube.com/watch", "music.apple.com",
                                     "tidal.com", "deezer.com", "pandora.com", "bandcamp.com", "twitch.tv"]

    /// Selects the browser tab that's playing `title` (or, failing that, a music site) and brings it to the front.
    /// macOS asks once for permission to control the browser. Runs off the main thread (AppleScript can block).
    @discardableResult
    static func focusTab(bundle: String, title: String) -> Bool {
        guard let script = tabScript(bundle: bundle, title: title) else { return false }   // Firefox etc. can't be scripted
        return osascript(script) == "ok"
    }

    /// The AppleScript `focusTab` runs (nil for browsers without AppleScript tabs). Also compiled by the self-test.
    static func tabScript(bundle: String, title: String) -> String? {
        func q(_ s: String) -> String {
            "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let needle = q(String(title.prefix(60)))
        let sites = "{" + musicSites.map(q).joined(separator: ", ") + "}"
        let script: String
        if chromium.contains(bundle) {
            script = """
            tell application id "\(bundle)"
              set best to missing value
              repeat with w in windows
                set i to 0
                repeat with t in tabs of w
                  set i to i + 1
                  if (title of t) contains \(needle) then
                    set active tab index of w to i
                    set index of w to 1
                    activate
                    return "ok"
                  end if
                  if best is missing value then
                    repeat with s in \(sites)
                      if (URL of t) contains (s as text) then set best to {w, i}
                    end repeat
                  end if
                end repeat
              end repeat
              if best is not missing value then
                set w to item 1 of best
                set active tab index of w to (item 2 of best)
                set index of w to 1
                activate
                return "ok"
              end if
            end tell
            return ""
            """
        } else if bundle == "com.apple.Safari" {
            script = """
            tell application "Safari"
              set best to missing value
              repeat with w in windows
                repeat with t in tabs of w
                  if (name of t) contains \(needle) then
                    set current tab of w to t
                    set index of w to 1
                    activate
                    return "ok"
                  end if
                  if best is missing value then
                    repeat with s in \(sites)
                      if (URL of t) contains (s as text) then set best to {w, t}
                    end repeat
                  end if
                end repeat
              end repeat
              if best is not missing value then
                set current tab of (item 1 of best) to (item 2 of best)
                set index of (item 1 of best) to 1
                activate
                return "ok"
              end if
            end tell
            return ""
            """
        } else {
            return nil
        }
        return script
    }
    static var scriptableBrowsers: [String] { Array(chromium) + ["com.apple.Safari"] }

    /// Nothing playing: open what you used last; else a music app that's running or installed; else YouTube Music
    /// in your browser. Apple Music only if it's the one you actually use.
    static func openPreferredPlayer(_ preferred: String?) {
        let ws = NSWorkspace.shared
        func alias(_ b: String) -> String { b == "Spotify" ? "com.spotify.client" : (b == "Music" ? "com.apple.Music" : b) }
        let running = Set(ws.runningApplications.compactMap(\.bundleIdentifier))
        let known = ["com.github.th-ch.youtube-music", "com.spotify.client", "com.tidal.desktop", "com.amazon.music"]
        var order: [String] = []
        if let p = preferred { order.append(alias(p)) }
        if let last = lastPlayerBundle {
            if browsers.contains(last) {
                // Music was in a browser tab: bring the browser forward if it's open, else open YouTube Music.
                if running.contains(last), let app = ws.runningApplications.first(where: { $0.bundleIdentifier == last }) {
                    app.activate(options: [])
                    return
                }
            } else { order.append(last) }
        }
        order += (known + ["com.apple.podcasts", "com.apple.Music"]).filter { running.contains($0) } + known
        for id in order {
            if let url = ws.urlForApplication(withBundleIdentifier: id) {
                ws.openApplication(at: url, configuration: .init())
                return
            }
        }
        if let u = URL(string: "https://music.youtube.com") { ws.open(u) }   // just opens your browser
    }

    /// The AppleScript fallback has no artwork (fetching Spotify's cover would need the network,
    /// and AntigravityBar never goes online). The vinyl shows a plain label instead.
    private func loadArtwork(for t: Track) {
        let key = t.player + t.title + t.album
        guard key != artworkKey else { return }
        artworkKey = key
        artwork = nil
    }

    // MARK: Demo

    func demo() {
        if track == nil {
            track = Track(title: "Midnight Drive (Pixel Remix)", artist: "Neon Arcade", album: "Retro Waves", playing: true,
                          position: 74, duration: 211, player: "YouTube Music", bundle: "com.github.th-ch.youtube-music", fetched: 0)
            artwork = MediaMonitor.demoArtwork()
        }
    }

    static func demoArtwork() -> NSImage {
        NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
            NSGradient(colors: [Theme.rgb(0xFF5F6D), Theme.rgb(0x7B2FF7), Theme.rgb(0x1FA2FF)])?.draw(in: r, angle: 45)
            NSColor(white: 1, alpha: 0.85).setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 22, dy: 22)).fill()
            return true
        }
    }
}
