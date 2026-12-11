import AppKit
import QuartzCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSTouchBarDelegate {
    let env = Env()
    private var touchBar = NSTouchBar()
    private var config = AppConfig()
    private var configError: String?
    private var configMtime: Date?

    private var pages: [String: [NSTouchBarItem.Identifier]] = [:]
    private var pageOrder: [String] = []
    private var widgets: [NSTouchBarItem.Identifier: Widget] = [:]
    private(set) var currentPage = "main"

    private var trayItem: NSCustomTouchBarItem?
    private var statusItem: NSStatusItem?
    private var timers: [Timer] = []
    private var frame = 0
    private var minimized = false
    private var minimizedFor: pid_t?
    private var lastPresent = 0.0
    private var antigravityRunning = false
    private var hasPlayedIntro = false
    private var isShuttingDown = false
    private var shouldShowBar: Bool { !config.onlyWhenAntigravityOpen || antigravityRunning }
    private(set) var island: IslandController?
    /// false on Macs without a Touch Bar (then AntigravityBar runs as a notch "Dynamic Island").
    let hasTouchBar = SystemActions.processRunning("TouchBarServer")
    private let islandDemo = CommandLine.arguments.contains("--island-demo")

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ note: Notification) {
        let me = NSRunningApplication.current
        if !islandDemo, NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains(where: { $0 != me }) {
            DistributedNotificationCenter.default().post(name: .init("com.antigravitybar.reopen"), object: nil)
            NSApp.terminate(nil)   // already running
            return
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.antigravitybar.reopen"), object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.hasTouchBar { self.presentFresh() } else { self.island?.force(.expanded) }
            self.openCustomizer()
        }
        env.app = self
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        signal(SIGPIPE, SIG_IGN)   // a helper process going away must never take us down
        loadConfig()
        if hasTouchBar && !islandDemo { setupTray() }
        if !islandDemo { setupMenuBar() }
        startIsland()

        env.antigravity.onDone = { [weak self] _ in
            if let c = self?.config, c.chime { NSSound(named: c.prefs.chimeSound)?.play() }
            self?.restoreIfMinimized()
            self?.island?.peek(.antigravity, seconds: 5)
        }
        env.antigravity.onAttention = { [weak self] in
            if self?.config.chime == true { NSSound(named: "Ping")?.play() }
            self?.restoreIfMinimized()
            self?.island?.peek(.antigravity, seconds: 8)
        }

        schedule()

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(workspaceAppsChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(workspaceAppsChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        for n in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(self, selector: #selector(wake), name: n, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(wake), name: .init("com.apple.screenIsUnlocked"), object: nil)

        antigravityRunning = checkAntigravityRunning()
        if hasTouchBar && !islandDemo && shouldShowBar {
            if config.bootAnimation {
                hasPlayedIntro = true
                playIntro()
            } else {
                present()
            }
        }
        if config.bootAnimation { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.island?.peek(.antigravity, seconds: 3) } }
    }

    // MARK: Intro

    private static let bootPage = "__boot"

    /// Agy walks across the bar and builds your widgets (≈5 s). Tap to skip.
    @objc func playIntro() {
        guard hasTouchBar else { island?.peek(.antigravity, seconds: 3); return }
        let home = currentPage == Self.bootPage || currentPage == Self.panelPage ? (pageOrder.first ?? "main") : currentPage
        guard var page = config.pages.first(where: { $0.name == home }) ?? config.pages.first else { present(); return }
        if config.escButton == "always" || (config.escButton == "auto" && Self.needsEsc), !page.items.contains(where: { $0.type == "esc" }) {
            page = PageConfig(name: page.name, items: [WidgetConfig(type: "esc")] + page.items)
        }
        let boot = BootWidget.make(page: page, width: 1004, env: env)
        let id = NSTouchBarItem.Identifier("antigravitybar.__boot.\(UUID().uuidString.prefix(6))")
        widgets[id] = boot
        pages[Self.bootPage] = [id]
        boot.onFinish = { [weak self] in
            guard let self, self.currentPage == Self.bootPage else { return }
            self.showPage(home)
            self.pages[Self.bootPage] = nil
            self.widgets[id] = nil
        }
        showPage(Self.bootPage)
        present()
        boot.run()
    }

    /// Closing animation (~1.8 s). Tap to skip.
    @objc func playShutdown(completion: @escaping () -> Void = {}) {
        guard hasTouchBar else { completion(); return }
        let home = currentPage == Self.bootPage || currentPage == Self.panelPage ? (pageOrder.first ?? "main") : currentPage
        let page = config.pages.first(where: { $0.name == home }) ?? config.pages.first ?? PageConfig(name: "main", items: [])
        let shut = ShutdownWidget.make(page: page, width: 1004, env: env)
        let id = NSTouchBarItem.Identifier("antigravitybar.__shutdown.\(UUID().uuidString.prefix(6))")
        widgets[id] = shut
        pages[Self.bootPage] = [id]
        var finished = false
        let finishOnce = { [weak self] in
            guard !finished else { return }
            finished = true
            self?.pages[Self.bootPage] = nil
            self?.widgets[id] = nil
            completion()
        }
        shut.onFinish = finishOnce
        showPage(Self.bootPage)
        present()
        shut.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { finishOnce() }
    }

    // MARK: Notch island

    private func startIsland() {
        let mode = (config.island["mode"] as? String) ?? "auto"
        guard islandDemo || mode == "on" || (mode == "auto" && !touchBarUsable) else { island?.hide(); island = nil; return }
        island?.hide()
        let i = IslandController(env: env, config: config.island, simulate: islandDemo && IslandController.findNotch() == nil)
        island = i
        i.show()
        if islandDemo {
            // test hook: `notifyutil`-free way to drive the demo instance from a script
            DistributedNotificationCenter.default().addObserver(forName: .init("com.antigravitybar.island-demo"), object: nil, queue: .main) { [weak self] n in
                switch n.object as? String {
                case "expand": self?.island?.force(.expanded)
                case "peek": self?.island?.force(.peek, peek: .antigravity)
                case "music": self?.island?.force(.peek, peek: .music)
                case "quit": NSApp.terminate(nil)
                case let cmd? where cmd.hasPrefix("panel:"):
                    self?.island?.showPanel(String(cmd.dropFirst(6)))
                case let cmd? where cmd.hasPrefix("click:"):
                    self?.island?.force(.expanded)
                    self?.island?.testClick(widget: String(cmd.dropFirst(6)))
                default: self?.island?.force(.collapsed)
                }
            }
        }
        env.media.onTrackChange = { [weak self] t in
            if let t, t.playing { self?.island?.peek(.music, seconds: 3) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if hasTouchBar { presentFresh() } else { island?.force(.expanded) }
        openCustomizer()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard hasTouchBar, touchBar.isVisible, !islandDemo, !isShuttingDown else { return .terminateNow }
        isShuttingDown = true
        playShutdown {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ note: Notification) {
        env.caffeine.stop()
        TouchBarPrivate.dismiss(touchBar)
        if let trayItem {
            TouchBarPrivate.setControlStripPresence(trayItem.identifier, false)
            TouchBarPrivate.removeTrayItem(trayItem)
        }
    }

    private func schedule() {
        timers.forEach { $0.invalidate() }
        let anim = Timer(timeInterval: 1 / config.fps, repeats: true) { [weak self] _ in self?.animateFrame() }
        let ticker = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        let guardTimer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.watchdog() }
        // Keep-awake: macOS dims after ~60 s without input, so watch closely once you've been idle a while.
        var awakeTick = 0
        // (measured: macOS dims at 60 s and 75 s of no input) — re-light within a quarter second.
        let awake = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.config.keepAwake, self.hasTouchBar, !self.islandDemo, self.shouldShowBar else { return }
            awakeTick &+= 1
            let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: CGEventType(rawValue: ~0)!)
            if idle > 55 || awakeTick % 20 == 0 { TouchBarDisplay.keepLit() }
        }
        timers = [anim, ticker, guardTimer, awake]
        timers.forEach { RunLoop.main.add($0, forMode: .common) }
        tick()
    }

    // MARK: Config & pages

    private func loadConfig() {
        let (c, err) = AppConfig.load()
        config = c
        env.prefs = c.prefs
        env.antigravity.showActivity = c.prefs.activityInStatus
        configError = err
        chimeItem?.state = c.chime ? .on : .off
        onlyWhenOpenItem?.state = c.onlyWhenAntigravityOpen ? .on : .off
        configMtime = (try? FileManager.default.attributesOfItem(atPath: AppConfig.url.path))?[.modificationDate] as? Date
        if let a = c.accent { Theme.accent = a }
        if let err { NSLog("AntigravityBar: \(err)"); notify("⚠️ \(err)") }
        build()
        syncBarVisibility()
    }

    private static var needsEsc: Bool {
        // Touch Bar Macs from 2019 (16") / 2020 (13") onward have a physical Esc key.
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        let model = String(cString: buf)
        let physical = ["MacBookPro16,", "MacBookPro17,", "MacBookPro18,", "Mac14,7"]
        return model.hasPrefix("MacBookPro") && !physical.contains { model.hasPrefix($0) }
    }

    private func build() {
        widgets.removeAll()
        pages.removeAll()
        pageOrder.removeAll()
        let addEsc = config.escButton == "always" || (config.escButton == "auto" && Self.needsEsc)

        for page in config.pages {
            var ids: [NSTouchBarItem.Identifier] = []
            var items = page.items
            if addEsc, !items.contains(where: { $0.type == "esc" }) { items.insert(WidgetConfig(type: "esc"), at: 0) }
            for (i, item) in items.enumerated() {
                if item.type == "spacer", item.number("width") == nil { ids.append(.flexibleSpace); continue }
                if item.type == "fan", !FanControl.isSupported, !Clock.isDemo { continue }
                guard let w = Registry.make(item, env: env) else {
                    NSLog("AntigravityBar: unknown widget type \"\(item.type)\"")
                    continue
                }
                let id = NSTouchBarItem.Identifier("antigravitybar.\(page.name).\(i).\(item.type)")
                widgets[id] = w
                ids.append(id)
            }
            pages[page.name] = ids
            pageOrder.append(page.name)
        }

        let bar = NSTouchBar()
        bar.delegate = self
        touchBar = bar
        if pages[currentPage] == nil || currentPage == Self.panelPage || currentPage == Self.bootPage { currentPage = pageOrder.first ?? "main" }
        touchBar.defaultItemIdentifiers = pages[currentPage] ?? []
        if shouldShowBar, !minimized, lastPresent > 0 { present() }
        if lastPresent > 0 || island != nil { startIsland() }
    }

    // MARK: Slider panels (tap brightness / volume)

    private var returnPage = "main"
    private weak var chimeItem: NSMenuItem?
    private weak var onlyWhenOpenItem: NSMenuItem?
    private static let panelPage = "__panel"

    /// Full-width control panel, like tapping brightness/volume on the stock Control Strip.
    /// Closes itself after 4 s without a touch.
    /// Opens a widget's expanded view on the Touch Bar. Returns false where there's no Touch Bar
    /// (e.g. in the notch island), so the widget can do its plain action instead.
    @discardableResult func expand(_ kind: String) -> Bool {
        if touchBarUsable { openPanel(kind); return true }
        // No Touch Bar on screen: the notch island shows the same view.
        if let island, !Self.panelItems(kind, escW: 0).isEmpty { island.showPanel(kind); return true }
        return false
    }

    /// A Touch Bar you can actually see: the Mac has one and its built-in screen is on (not lid-closed on a monitor).
    var touchBarUsable: Bool {
        guard hasTouchBar, !islandDemo else { return false }
        return NSScreen.screens.contains { s in
            (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        }
    }

    /// Seconds without a touch before a panel closes itself.
    private var panelTimeout: Double = 4

    static func panelItems(_ kind: String, escW: CGFloat) -> [WidgetConfig] {
        let full = 964 - escW
        switch kind {
        case "usage": return [WidgetConfig(type: "usage-panel", options: ["width": full])]
        case "time": return [WidgetConfig(type: "time-panel", options: ["width": full])]
        case "dj", "sound": return [WidgetConfig(type: "dj-board", options: ["width": full])]
        case "antigravity", "claude", "sessions": return [WidgetConfig(type: "antigravity-panel", options: ["width": full])]
        case "system": return [WidgetConfig(type: "system-panel", options: ["width": full])]
        case "fan": return [WidgetConfig(type: "fan-panel", options: ["width": full])]
        default: return []
        }
    }

    func openPanel(_ kind: String) {
        let escW: CGFloat = (config.escButton == "always" || (config.escButton == "auto" && Self.needsEsc)) ? 60 : 0
        var items: [WidgetConfig] = [WidgetConfig(type: "page", options: ["target": "__back", "symbol": "xmark"])]
        let expanded = Self.panelItems(kind, escW: escW)
        panelTimeout = expanded.isEmpty ? 4 : config.prefs.panelSeconds
        switch kind {
        case _ where !expanded.isEmpty:
            items += expanded
        case "volume":
            items += [WidgetConfig(type: "volume", options: ["width": 640 - escW]),
                      WidgetConfig(type: "mute"),
                      WidgetConfig(type: "output-device", options: ["width": 220])]
        default:
            var extra: [WidgetConfig] = [WidgetConfig(type: "night-shift", options: ["width": 112])]
            var w: CGFloat = 844 - escW
            if KeyboardLight.available {
                extra.append(WidgetConfig(type: "keyboard-light", options: ["width": 200]))
                w -= 208
            }
            items += [WidgetConfig(type: "brightness", options: ["width": w])] + extra
        }
        if currentPage != Self.panelPage { returnPage = currentPage }
        // drop widgets from a previous panel first (the Esc key reuses its id)
        for id in pages[Self.panelPage] ?? [] { widgets[id] = nil }
        var ids: [NSTouchBarItem.Identifier] = []
        if escW > 0, let esc = Registry.make(WidgetConfig(type: "esc"), env: env) {
            let id = NSTouchBarItem.Identifier("antigravitybar.__panel.esc")
            widgets[id] = esc; ids.append(id)
        }
        for (i, c) in items.enumerated() {
            guard let w = Registry.make(c, env: env) else { continue }
            let id = NSTouchBarItem.Identifier("antigravitybar.__panel.\(kind).\(i).\(UUID().uuidString.prefix(6))")
            widgets[id] = w
            ids.append(id)
        }
        pages[Self.panelPage] = ids
        env.lastTouch = Clock.t()
        showPage(Self.panelPage)
        if minimized { present() }
    }

    func showPage(_ name: String) {
        var target = name
        if name == "__back" { target = returnPage }
        if name == "next" || name == "prev" {
            let i = pageOrder.firstIndex(of: currentPage) ?? 0
            let n = pageOrder.count
            target = pageOrder[(i + (name == "next" ? 1 : n - 1)) % max(1, n)]
        }
        guard let ids = pages[target] else { notify(L10n.t("notify.no_page", target)); return }
        currentPage = target
        touchBar.defaultItemIdentifiers = ids
        visibleWidgets.forEach { $0.update() }
    }

    private var visibleWidgets: [Widget] { (pages[currentPage] ?? []).compactMap { widgets[$0] } }

    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        guard let w = widgets[id] else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        item.view = w
        item.visibilityPriority = w.priority
        return item
    }

    // MARK: Presenting (always-on)

    @objc func present() {
        minimized = false
        minimizedFor = nil
        lastPresent = CACurrentMediaTime()
        TouchBarPrivate.setShowsCloseBox(false)
        TouchBarPrivate.present(touchBar, fullWidth: true, trayID: .antigravityBarTray)
    }

    /// After sleep / lid close / lock, macOS silently drops the Touch Bar we registered, and
    /// re-presenting the old one does nothing. A brand-new NSTouchBar (same widgets, so timers and
    /// state survive) plus a fresh control-strip registration always comes back.
    @objc func presentFresh() {
        guard hasTouchBar, !islandDemo else { return }
        let bar = NSTouchBar()
        bar.delegate = self
        bar.defaultItemIdentifiers = pages[currentPage] ?? []
        TouchBarPrivate.dismiss(touchBar)
        touchBar = bar
        if let trayItem {
            TouchBarPrivate.removeTrayItem(trayItem)
            TouchBarPrivate.addTrayItem(trayItem)
            TouchBarPrivate.setControlStripPresence(trayItem.identifier, true)
        }
        TouchBarDisplay.reconnect()
        failedPresents = 0
        present()
    }

    func minimize() {
        minimized = true
        minimizedFor = NSWorkspace.shared.frontmostApplication?.processIdentifier
        TouchBarPrivate.minimize(touchBar)
    }

    private func restoreIfMinimized() {
        guard shouldShowBar else { return }
        if minimized { present() }
    }

    private func checkAntigravityRunning() -> Bool {
        SystemActions.isAntigravityRunning() || env.antigravity.sessions.values.contains { $0.pid > 1 }
    }

    private func deactivateBar() {
        TouchBarPrivate.dismiss(touchBar)
        minimized = false
        minimizedFor = nil
        lastPresent = 0
        hasPlayedIntro = false
    }

    private func syncBarVisibility() {
        antigravityRunning = checkAntigravityRunning()
        guard hasTouchBar, !islandDemo else { return }
        if shouldShowBar {
            if !touchBar.isVisible && !minimized {
                if !hasPlayedIntro && config.bootAnimation {
                    hasPlayedIntro = true
                    playIntro()
                } else {
                    presentFresh()
                }
            }
        } else if touchBar.isVisible || lastPresent > 0 {
            deactivateBar()
        }
    }

    @objc private func workspaceAppsChanged(_ note: Notification) {
        syncBarVisibility()
    }

    /// macOS takes the Touch Bar back after sleep, lock, or when TouchBarServer restarts.
    /// Every 2 s: if our bar isn't on screen and the user didn't ask to hide it, put it back.
    private var failedPresents = 0

    private func watchdog() {
        guard hasTouchBar, !islandDemo, shouldShowBar else { return }
        guard !minimized else { return }
        let anyTouch = visibleWidgets.contains { $0.pressed }
        guard !anyTouch, CACurrentMediaTime() - lastPresent > 1.5 else { return }
        if touchBar.isVisible { failedPresents = 0; return }
        // first try the cheap way; if that didn't stick, rebuild from scratch
        failedPresents += 1
        if failedPresents >= 2 { presentFresh() } else { present() }
    }

    @objc private func appActivated(_ note: Notification) {
        guard shouldShowBar else { return }
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if minimized { if app?.processIdentifier != minimizedFor { present() } } else { present() }
    }

    private var wakePending = false

    /// Displays changed (lid closed, monitor plugged in): re-seat the notch island, then do the wake routine.
    @objc private func screensChanged() {
        // re-seat the island, and in "auto" bring it up when the lid closes (Touch Bar off) or drop it when it opens
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startIsland() }
        wake()
    }

    @objc private func wake() {
        guard !wakePending else { return }   // several wake/unlock notifications arrive together
        wakePending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            self.wakePending = false
            if self.shouldShowBar, !self.minimized { self.presentFresh() }
            // if the system wasn't ready yet, try once more (the watchdog keeps watching after that)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                guard let self, self.shouldShowBar, !self.minimized, !self.touchBar.isVisible else { return }
                self.presentFresh()
            }
        }
    }

    // MARK: Ticks

    private func tick() {
        env.tick()
        syncBarVisibility()
        if hasTouchBar, touchBar.isVisible { visibleWidgets.forEach { $0.update() } }
        if currentPage == Self.panelPage, Clock.t() - env.lastTouch > panelTimeout, !visibleWidgets.contains(where: { $0.pressed }),
           !env.recountingUsage {   // stay open while a usage recount runs, so you see the result
            showPage(returnPage)
        }
        // hot-reload config.json
        let m = (try? FileManager.default.attributesOfItem(atPath: AppConfig.url.path))?[.modificationDate] as? Date
        if m != configMtime { loadConfig(); schedule(); notify(L10n.t("notify.config_reloaded")) }
    }

    private func animateFrame() {
        // Nothing to draw if the bar isn't on screen (asleep, minimized, no Touch Bar) — save the CPU.
        guard hasTouchBar, !islandDemo, touchBar.isVisible else { return }
        frame &+= 1
        for w in visibleWidgets where w.wantsAnimation { w.animate(frame: frame) }
    }

    /// Brief message in the menu bar tooltip + log (and a sound for errors).
    func notify(_ text: String) {
        NSLog("AntigravityBar: \(text)")
        statusItem?.button?.toolTip = "AntigravityBar — \(text)"
    }

    // MARK: URL scheme: antigravitybar://present | reload | page/<name> | app-keys | config

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: s) else { return }
        let cmd = url.host ?? ""
        switch cmd {
        case "present": presentFresh()
        case "reload": loadConfig(); schedule()
        case "page": showPage(url.pathComponents.dropFirst().first ?? "main"); present()
        case "app-keys": minimize()
        case "intro", "boot": playIntro()
        case "shutdown": playShutdown()
        case "config", "customize": openCustomizer()
        case "panel":
            let kind = url.pathComponents.dropFirst().first ?? "brightness"
            if touchBarUsable { openPanel(kind); present() } else { expand(kind) }
        case "brightness", "volume":
            if let v = url.pathComponents.dropFirst().first.flatMap(Float.init) {
                let f = v > 1 ? v / 100 : v
                if cmd == "brightness" { Brightness.set(f) } else { Volume.set(f) }
            }
        case "island":
            switch url.pathComponents.dropFirst().first ?? "" {
            case "expand": island?.force(.expanded)
            case "peek": island?.force(.peek, peek: .antigravity)
            case "music": island?.force(.peek, peek: .music)
            default: island?.force(.collapsed)
            }
        default: NSLog("AntigravityBar: unknown URL \(s)")
        }
    }

    // MARK: Tray + menu bar

    private func setupTray() {
        let item = NSCustomTouchBarItem(identifier: .antigravityBarTray)
        let button = NSButton(image: Agy.icon(height: 16), target: self, action: #selector(presentFresh))
        button.bezelColor = NSColor(white: 0.18, alpha: 1)
        item.view = button
        trayItem = item
        TouchBarPrivate.addTrayItem(item)
        TouchBarPrivate.setControlStripPresence(.antigravityBarTray, true)
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Agy.icon(height: 14)
        item.button?.toolTip = "AntigravityBar"
        let menu = NSMenu()
        func add(_ title: String, _ sel: Selector, _ key: String = "") {
            let m = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            m.target = self
            menu.addItem(m)
        }
        add(L10n.t("menu.show"), #selector(presentFresh))
        add(L10n.t("menu.app_keys"), #selector(menuMinimize))
        let onlyOpen = NSMenuItem(title: L10n.t("menu.only_open"), action: #selector(toggleOnlyWhenOpen(_:)), keyEquivalent: "")
        onlyWhenOpenItem = onlyOpen
        onlyOpen.target = self
        onlyOpen.state = config.onlyWhenAntigravityOpen ? .on : .off
        menu.addItem(onlyOpen)
        menu.addItem(.separator())
        add(L10n.t("menu.customize"), #selector(openCustomizer), ",")
        add(L10n.t("menu.edit_config"), #selector(openConfig))
        add(L10n.t("menu.reload"), #selector(menuReload), "r")
        let chime = NSMenuItem(title: L10n.t("menu.chime"), action: #selector(toggleChime(_:)), keyEquivalent: "")
        chimeItem = chime
        chime.target = self
        chime.state = config.chime ? .on : .off
        menu.addItem(chime)
        add(L10n.t("menu.rescan"), #selector(rescan))
        add(L10n.t("menu.replay_intro"), #selector(playIntro))
        menu.addItem(.separator())
        add(L10n.t("menu.github"), #selector(openGitHub))
        menu.addItem(NSMenuItem(title: L10n.t("menu.quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func menuMinimize() { minimize() }
    @objc private func toggleOnlyWhenOpen(_ sender: NSMenuItem) {
        config.onlyWhenAntigravityOpen.toggle()
        sender.state = config.onlyWhenAntigravityOpen ? .on : .off
        syncBarVisibility()
    }
    @objc private func menuReload() { loadConfig(); schedule() }
    /// Counts every transcript again from scratch, then shows the result on the Touch Bar.
    @objc private func rescan() { env.quota.refresh(); env.usage.refresh(full: true) { [weak self] in self?.expand("usage") } ; expand("usage") }
    @objc func openConfig() { NSWorkspace.shared.open(AppConfig.url) }
    @objc func openCustomizer() { CustomizerWindow.show() }
    @objc private func openGitHub() { NSWorkspace.shared.open(URL(string: "https://github.com/DouglasTeyh/antigravity-touch-bar")!) }
    @objc private func toggleChime(_ sender: NSMenuItem) {
        // One switch: the same "chime" setting Customize… shows. Never write over a file we couldn't read.
        guard AppConfig.load().1 == nil else { openCustomizer(); return }
        let m = CustomizerWindow.model ?? CustomizerModel()
        m.chime.toggle()
        m.flush()
        sender.state = m.chime ? .on : .off
        if m.chime { NSSound(named: "Glass")?.play() }
    }
}

extension NSTouchBarItem.Identifier {
    static let antigravityBarTray = Self("antigravitybar.tray")
}
