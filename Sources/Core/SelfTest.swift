import AppKit

/// `AntigravityBar --selftest` — exercises every widget and every hardware control, then restores
/// whatever it changed. Prints PASS / WARN / FAIL lines and exits non-zero on failures.
enum SelfTest {
    private static var fails = 0, warns = 0

    private static func pass(_ s: String) { print("  \u{1B}[32mPASS\u{1B}[0m \(s)") }
    private static func warn(_ s: String) { warns += 1; print("  \u{1B}[33mWARN\u{1B}[0m \(s)") }
    private static func fail(_ s: String) { fails += 1; print("  \u{1B}[31mFAIL\u{1B}[0m \(s)") }
    private static func check(_ ok: Bool, _ s: String, warnOnly: Bool = false) { ok ? pass(s) : (warnOnly ? warn(s) : fail(s)) }

    static func run() -> Int32 {
        _ = NSApplication.shared

        print("Config")
        do { let c = try AppConfig.parse(Data(AppConfig.defaultJSON.utf8)); check(c.pages.count >= 1, "default config parses (\(c.pages.count) pages)") }
        catch { fail("default config: \(error)") }
        if let d = try? Data(contentsOf: AppConfig.url) {
            do { let c = try AppConfig.parse(d); pass("your config.json parses (\(c.pages.map(\.name).joined(separator: ", ")))")
                for p in c.pages { for i in p.items where Registry.all.first(where: { $0.name == i.type }) == nil { fail("unknown widget \"\(i.type)\" on page \(p.name)") } }
            } catch { fail("your config.json: \(error.localizedDescription)") }
        }
        check(AppConfig.relaxJSON("{\"a\": \"http://x\", // c\n \"b\": [1,2,],}") == "{\"a\": \"http://x\", \n \"b\": [1,2]}", "comments + trailing commas stripped, URLs kept")

        print("Widgets (each rendered offscreen with demo data)")
        for w in Registry.all {
            let env = Env()
            var opts: [String: Any] = [:]
            if w.name == "script" { opts["command"] = "echo ok" }
            if w.name == "app" { opts["app"] = "com.apple.finder" }
            if w.name == "page" { opts["target"] = "tools" }
            if w.name == "spacer" { opts["width"] = 20 }
            let page = PageConfig(name: "t", items: [WidgetConfig(type: w.name, options: opts)])
            let bar = PreviewBar(page: page, env: env)
            var rep = bar.render(at: 0)
            for i in 1...20 { rep = bar.render(at: Double(i) / 10) }
            let lit = litPixels(rep)
            check(w.name == "spacer" ? true : lit > 50, "\(w.name) renders (\(lit) lit px)")
        }
        for kind in ["usage", "time", "dj", "system", "antigravity"] {
            let bar = PreviewBar(page: PageConfig(name: kind, items: AppDelegate.panelItems(kind, escW: 0)), env: Env())
            var rep = bar.render(at: 0)
            for i in 1...10 { rep = bar.render(at: Double(i) / 10) }
            let lit = litPixels(rep)
            check(lit > 2000, "tap-to-expand \(kind) panel renders (\(lit) lit px)")
        }
        Clock.demoTime = nil

        print("Hardware (live, restored afterwards)")
        if let b = Brightness.get() {
            let target: Float = b > 0.5 ? b - 0.1 : b + 0.1
            Brightness.set(target); usleep(350_000)
            let got = Brightness.get() ?? -1
            usleep(1_500_000)
            let held = Brightness.get() ?? -1
            Brightness.set(b); usleep(150_000)
            check(abs(got - target) < 0.03, String(format: "brightness set %.2f → read %.2f (restored %.2f)", target, got, Brightness.get() ?? -1))
            check(abs(held - target) < 0.05, String(format: "brightness stays put (%.2f after 1.5 s)", held))
        } else { warn("brightness: no built-in display found") }

        if let v = Volume.get() {
            let target: Float = v > 0.5 ? v - 0.1 : v + 0.1
            let wasMuted = Volume.isMuted
            Volume.set(target); usleep(100_000)
            let got = Volume.get() ?? -1
            Volume.set(v); Volume.setMuted(wasMuted)
            check(abs(got - target) < 0.03, String(format: "volume set %.2f → read %.2f", target, got))
            Volume.setMuted(!wasMuted); usleep(100_000)
            let toggled = Volume.isMuted
            Volume.setMuted(wasMuted)
            check(toggled != wasMuted, "mute toggles")
        } else { warn("volume: output device has no volume control") }

        let mic = Volume.micMuted
        Volume.setMicMuted(!mic); usleep(150_000)
        let micToggled = Volume.micMuted
        Volume.setMicMuted(mic)
        check(micToggled != mic, "mic mute toggles", warnOnly: true)

        check(NightShift.available, "Night Shift API available (on: \(NightShift.isOn))", warnOnly: true)
        if let k = KeyboardLight.get() { pass(String(format: "keyboard backlight readable (%.2f)", k)) } else { warn("keyboard backlight API not available") }
        let outs = AudioDevices.outputs
        check(!outs.isEmpty, "audio outputs: \(outs.map(\.name).joined(separator: ", "))")

        let sys = SystemMonitor(); sys.sample(); usleep(500_000); sys.sample()
        check(sys.cpu >= 0 && sys.cpu <= 1, String(format: "cpu %.0f%%", sys.cpu * 100))
        check(sys.memory > 0 && sys.memory <= 1, String(format: "memory %.0f%%", sys.memory * 100))
        check(sys.battery != nil, "battery \(sys.battery.map { "\($0)%" } ?? "none")", warnOnly: true)
        let disk = SystemMonitor.disk
        check(disk.0 > 0 && disk.1 > disk.0, "disk free \(Fmt.bytes(disk.0)) of \(Fmt.bytes(disk.1))")
        check(SystemMonitor.uptime > 0, "uptime \(Int(SystemMonitor.uptime / 3600))h")
        check(SystemMonitor.wifiRSSI != nil, "wifi rssi \(SystemMonitor.wifiRSSI.map(String.init) ?? "off")", warnOnly: true)
        let net = NetworkMonitor(); net.sample(); usleep(300_000); net.sample()
        check(net.down >= 0 && net.up >= 0, "network \(NetworkMonitor.rate(net.down)) ↓ \(NetworkMonitor.rate(net.up)) ↑")
        check(NetworkWidget.localIP != nil, "local IP \(NetworkWidget.localIP ?? "none")", warnOnly: true)

        if TouchBarDisplay.available, TouchBarDisplay.state != nil {
            if TouchBarDisplay.macIsAwake {
                TouchBarDisplay.dimForTest(); usleep(300_000)
                let dimmed = TouchBarDisplay.dimStep ?? 0
                TouchBarDisplay.keepLit(); usleep(300_000)
                let after = TouchBarDisplay.dimStep ?? 0
                if dimmed == 1 && after == 1 && SystemActions.processRunning("AntigravityBar") {
                    pass("keep-awake: running AntigravityBar re-lit the Touch Bar")
                } else {
                    check(dimmed > 1 && after == 1, "keep-awake: Touch Bar dimmed to step \(dimmed) → restored to \(after)")
                }
            } else { warn("keep-awake: screen asleep/locked, skipped") }
        }

        print("Now playing (any app)")
        if let res = Bundle.main.resourceURL, FileManager.default.fileExists(atPath: res.appendingPathComponent("NowPlayingAdapter.dylib").path) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            p.arguments = [res.appendingPathComponent("nowplaying.pl").path, res.appendingPathComponent("NowPlayingAdapter.dylib").path]
            let out = Pipe(), inp = Pipe()
            p.standardOutput = out; p.standardInput = inp; p.standardError = FileHandle.nullDevice
            try? p.run()
            try? inp.fileHandleForWriting.write(contentsOf: Data("refresh\n".utf8))
            usleep(1_500_000)
            try? inp.fileHandleForWriting.close()
            p.waitUntilExit()
            let lines = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n")
            let parsed = lines.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let title = parsed.last?["title"] as? String
            check(!parsed.isEmpty && parsed.last?["error"] == nil,
                  "system now-playing feed readable" + (title.map { " (playing: \($0))" } ?? " (nothing playing right now)"))
            check(p.terminationStatus == 0, "helper exits cleanly when AntigravityBar closes it")
        } else { warn("now-playing helper not bundled (dev build?) — falling back to Spotify/Music AppleScript") }

        print("Notch island")
        let env2 = Env()
        Clock.demoTime = 1
        env2.media.demo()
        let island = IslandController(env: env2, config: [:], simulate: true)
        for st in [IslandController.State.collapsed, .peek, .expanded] {
            let (img, sz) = island.snapshot(st)
            check(img.representations.first != nil && sz.width > 100, "island renders \(st) (\(Int(sz.width))×\(Int(sz.height)))")
        }
        Clock.demoTime = nil

        print("Customize window (on a scratch copy of your settings)")
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("antigravitybar-selftest.json")
        try? FileManager.default.removeItem(at: scratch)
        try? FileManager.default.copyItem(at: AppConfig.url, to: scratch)
        AppConfig.overrideURL = scratch
        let m = CustomizerModel()
        check(!m.pages.isEmpty, "loads your pages (\(m.pages.filter { !$0.isIslandRow }.map(\.title).joined(separator: ", ")))")
        m.applyPreset(Presets.all.first { $0.name == "Minimal" }!.items)
        let before = m.pages[m.pageIndex!].items.count
        m.add("pomodoro")
        check(m.pages[m.pageIndex!].items.count == before + 1, "adding a widget works")
        let pom = m.pages[m.pageIndex!].items.first { $0.type == "pomodoro" }!
        m.setOption(pom.id, "minutes", "45")
        m.setOption(m.pages[m.pageIndex!].items.first { $0.type == "antigravity" }!.id, "size", "0.8")
        m.remove(m.pages[m.pageIndex!].items.first { $0.type == "clock" }!.id)
        m.save()
        let saved = (try? AppConfig.parse(Data(contentsOf: scratch)))?.pages.first { $0.name == "main" }?.items ?? []
        check(saved.contains { $0.type == "pomodoro" && $0.number("minutes") == 45 }, "options save (focus timer 45 min)")
        check(!saved.contains { $0.type == "clock" }, "removing a widget saves")
        check(saved.first { $0.type == "antigravity" }?.number("width") == 228, "size choice saves (Antigravity status small = 228 pt)")
        m.undo(); m.save()
        let undone = (try? AppConfig.parse(Data(contentsOf: scratch)))?.pages.first { $0.name == "main" }?.items ?? []
        check(undone.contains { $0.type == "clock" }, "undo restores the removed widget")
        check(m.fits("clock") || m.used > 900, "space meter: \(Int(m.used)) of \(Int(m.capacity)) pt used")
        let fresh = EditableWidget(type: "now-playing")
        check(PreviewRenderer.image(fresh) != nil, "gallery previews render")
        m.flush()
        AppConfig.overrideURL = nil
        try? FileManager.default.removeItem(at: scratch)

        print("Antigravity")
        let am = AntigravityMonitor(); am.wantActivityUntil = Clock.t() + 10; am.poll()
        check(true, "sessions found: \(am.sessions.count)")
        check(FileManager.default.isExecutableFile(atPath: NSHomeDirectory() + "/.antigravitybar/hook.sh"), "hook script installed", warnOnly: true)
        let hooks = (try? String(contentsOfFile: NSHomeDirectory() + "/.gemini/config/hooks.json")) ?? ""
        check(hooks.contains("antigravitybar"), "hooks registered in ~/.gemini/config/hooks.json", warnOnly: true)
        check(QuotaService.findAgyBinary() != nil, "agy binary found: \(QuotaService.findAgyBinary() ?? "none")", warnOnly: true)
        let um = UsageMonitor()
        let sem = DispatchSemaphore(value: 0)
        um.onUpdate = { sem.signal() }
        um.refresh()
        while sem.wait(timeout: .now() + 0.1) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        check(um.snapshot.ready, "local transcript usage scan: today \(Fmt.tokens(um.snapshot.today.tokens)) tok · \(um.snapshot.today.prompts) prompts")

        print("Jump-to scripts (compiled only, nothing is run)")
        func compiles(_ src: String) -> Bool { var e: NSDictionary?; return NSAppleScript(source: src)?.compileAndReturnError(&e) == true }
        for b in MediaMonitor.scriptableBrowsers.sorted() where NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) != nil {
            check(MediaMonitor.tabScript(bundle: b, title: "Say \"Hi\" \\ now").map(compiles) == true, "music tab script: \(MediaMonitor.appName(b))")
        }
        for b in ["com.apple.Terminal", "com.googlecode.iterm2"] where NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) != nil {
            check(compiles(SystemActions.terminalScript(bundle: b, tty: "/dev/ttys001")), "session tab script: \(MediaMonitor.appName(b))")
        }

        print("Permissions")
        check(AXIsProcessTrusted(), "Accessibility (needed for Esc / F-keys / shortcuts / media keys)", warnOnly: true)
        let pg = Process()
        pg.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pg.arguments = ["-q", "TouchBarServer"]
        try? pg.run(); pg.waitUntilExit()
        check(pg.terminationStatus == 0, "Touch Bar present", warnOnly: true)

        print("\n\(fails == 0 ? "✅" : "❌") \(fails) failed, \(warns) warnings")
        return fails == 0 ? 0 : 1
    }

    private static func litPixels(_ rep: NSBitmapImageRep) -> Int {
        var n = 0
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                if let c = rep.colorAt(x: x, y: y), c.redComponent + c.greenComponent + c.blueComponent > 0.25 { n += 1 }
            }
        }
        return n
    }
}
