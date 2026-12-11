import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import IOKit.ps

// MARK: - Private Touch Bar API (same approach MTMR / Pock use)

/// Wraps the private AppKit/DFRFoundation calls that let a background app own the whole Touch Bar.
enum TouchBarPrivate {
    private static let dfr = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY)

    static func setControlStripPresence(_ id: NSTouchBarItem.Identifier, _ present: Bool) {
        typealias Fn = @convention(c) (NSString, ObjCBool) -> Void
        guard let h = dfr, let sym = dlsym(h, "DFRElementSetControlStripPresenceForIdentifier") else { return }
        unsafeBitCast(sym, to: Fn.self)(id.rawValue as NSString, ObjCBool(present))
    }

    static func setShowsCloseBox(_ show: Bool) {
        typealias Fn = @convention(c) (ObjCBool) -> Void
        guard let h = dfr, let sym = dlsym(h, "DFRSystemModalShowsCloseBoxWhenFrontMost") else { return }
        unsafeBitCast(sym, to: Fn.self)(ObjCBool(show))
    }

    private static func callClass(_ cls: AnyClass, _ name: String, _ arg: AnyObject) {
        let sel = NSSelectorFromString(name)
        guard let m = class_getClassMethod(cls, sel) else { NSLog("AntigravityBar: missing \(name)"); return }
        typealias Fn = @convention(c) (AnyClass, Selector, AnyObject) -> Void
        unsafeBitCast(method_getImplementation(m), to: Fn.self)(cls, sel, arg)
    }

    /// placement 1 = take the full width (hides the system Control Strip).
    static func present(_ bar: NSTouchBar, fullWidth: Bool, trayID: NSTouchBarItem.Identifier) {
        let sel = NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
        if let m = class_getClassMethod(NSTouchBar.self, sel) {
            typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar, Int64, NSString) -> Void
            unsafeBitCast(method_getImplementation(m), to: Fn.self)(NSTouchBar.self, sel, bar, fullWidth ? 1 : 0, trayID.rawValue as NSString)
            return
        }
        let legacy = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
        if let m = class_getClassMethod(NSTouchBar.self, legacy) {
            typealias Fn = @convention(c) (AnyClass, Selector, NSTouchBar, NSString) -> Void
            unsafeBitCast(method_getImplementation(m), to: Fn.self)(NSTouchBar.self, legacy, bar, trayID.rawValue as NSString)
        }
    }

    static func dismiss(_ bar: NSTouchBar) { callClass(NSTouchBar.self, "dismissSystemModalTouchBar:", bar) }
    static func minimize(_ bar: NSTouchBar) { callClass(NSTouchBar.self, "minimizeSystemModalTouchBar:", bar) }
    static func addTrayItem(_ item: NSTouchBarItem) { callClass(NSTouchBarItem.self, "addSystemTrayItem:", item) }
    static func removeTrayItem(_ item: NSTouchBarItem) { callClass(NSTouchBarItem.self, "removeSystemTrayItem:", item) }
}

// MARK: - Display brightness (built-in panel)

enum Brightness {
    private static let ds = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)

    private static var display: CGDirectDisplayID {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 } ?? CGMainDisplayID()
    }

    static func get() -> Float? {
        typealias Fn = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
        guard let h = ds, let sym = dlsym(h, "DisplayServicesGetBrightness") else { return nil }
        var v: Float = 0
        return unsafeBitCast(sym, to: Fn.self)(display, &v) == 0 ? v : nil
    }

    private static let coreDisplay = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY)

    static func set(_ value: Float) {
        let v = min(1, max(0, value))
        let id = display
        // Tell macOS this is a *user* change (type 1), exactly like the brightness keys.
        typealias Typed = @convention(c) (UInt32, Float, Int) -> Int32
        if let h = ds, let sym = dlsym(h, "DisplayServicesSetBrightnessWithType"), unsafeBitCast(sym, to: Typed.self)(id, v, 1) == 0 { return }
        typealias Fn = @convention(c) (UInt32, Float) -> Int32
        if let h = ds, let sym = dlsym(h, "DisplayServicesSetBrightness"), unsafeBitCast(sym, to: Fn.self)(id, v) == 0 { return }
        if let cd = coreDisplay, let sym = dlsym(cd, "CoreDisplay_Display_SetUserBrightness") {
            typealias U = @convention(c) (UInt32, Double) -> Void
            unsafeBitCast(sym, to: U.self)(id, Double(v))
        }
    }
}

// MARK: - Output volume (CoreAudio)

enum Volume {
    private static func device() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    }

    // MARK: Microphone (default input device)

    private static func inputDevice() -> AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    private static var savedMicVolume: Float32 = 0.7

    static var micMuted: Bool {
        guard let dev = inputDevice() else { return false }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectHasProperty(dev, &addr) {
            var m = UInt32(0); var size = UInt32(4)
            if AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m) == noErr, m != 0 { return true }
        }
        var vAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var v = Float32(1); var vs = UInt32(4)
        if AudioObjectHasProperty(dev, &vAddr), AudioObjectGetPropertyData(dev, &vAddr, 0, nil, &vs, &v) == noErr { return v < 0.01 }
        return false
    }

    static func setMicMuted(_ muted: Bool) {
        guard let dev = inputDevice() else { return }
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(dev, &addr), AudioObjectIsPropertySettable(dev, &addr, &settable) == noErr, settable.boolValue {
            var m = UInt32(muted ? 1 : 0)
            AudioObjectSetPropertyData(dev, &addr, 0, nil, 4, &m)
            return
        }
        var vAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var v = Float32(0); var vs = UInt32(4)
        if muted {
            if AudioObjectGetPropertyData(dev, &vAddr, 0, nil, &vs, &v) == noErr, v > 0.01 { savedMicVolume = v }
            v = 0
        } else {
            v = savedMicVolume
        }
        AudioObjectSetPropertyData(dev, &vAddr, 0, nil, 4, &v)
    }

    static func get() -> Float? {
        guard let dev = device() else { return nil }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        guard AudioObjectHasProperty(dev, &addr) else { return nil }
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &v) == noErr ? v : nil
    }

    static func set(_ value: Float) {
        guard let dev = device() else { return }
        var addr = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var v = Float32(min(1, max(0, value)))
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        if v > 0, isMuted { setMuted(false) }
    }

    static var isMuted: Bool {
        guard let dev = device() else { return false }
        var addr = address(kAudioDevicePropertyMute)
        guard AudioObjectHasProperty(dev, &addr) else { return false }
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m) == noErr && m != 0
    }

    static func setMuted(_ muted: Bool) {
        guard let dev = device() else { return }
        var addr = address(kAudioDevicePropertyMute)
        var m = UInt32(muted ? 1 : 0)
        AudioObjectSetPropertyData(dev, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &m)
    }
}

// MARK: - Misc system actions

enum SystemActions {
    static func lockScreen() {
        if let h = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let sym = dlsym(h, "SACLockScreenImmediate") {
            typealias Fn = @convention(c) () -> Int32
            _ = unsafeBitCast(sym, to: Fn.self)()
            return
        }
        run("/usr/bin/pmset", ["displaysleepnow"])
    }

    /// Whether a process with this exact name is running (no shell, no pgrep).
    static func processRunning(_ name: String) -> Bool {
        anyProcessRunning([name])
    }

    /// Whether any process with a name in `names` is running (no shell, no pgrep).
    static func anyProcessRunning(_ names: Set<String>) -> Bool {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0 else { return false }
        let count = size / MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count + 16)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 3, &procs, &size, nil, 0) == 0 else { return false }
        for i in 0..<(size / MemoryLayout<kinfo_proc>.stride) {
            var comm = procs[i].kp_proc.p_comm
            let n = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if names.contains(n) { return true }
        }
        return false
    }

    /// Whether Antigravity Desktop, Antigravity IDE, or Antigravity CLI (`agy`) is currently running.
    static func isAntigravityRunning() -> Bool {
        let selfBundle = Bundle.main.bundleIdentifier ?? "com.antigravitybar.touchbar"
        for app in NSWorkspace.shared.runningApplications {
            if let bid = app.bundleIdentifier {
                if bid == selfBundle || bid == "com.antigravitybar.touchbar" { continue }
                if bid == "com.google.antigravity" || bid == "com.google.antigravity-ide" { return true }
                let low = bid.lowercased()
                if low.contains("antigravity") && !low.contains("antigravitybar") { return true }
            }
            if let name = app.localizedName, name == "Antigravity" || name == "Antigravity IDE" {
                return true
            }
        }
        return anyProcessRunning(["agy", "antigravity", "antigravity-cli"])
    }

    static func sleepDisplay() { run("/usr/bin/pmset", ["displaysleepnow"]) }

    static func screenshot() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app")
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    static func toggleDarkMode() {
        let src = "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"
        DispatchQueue.global(qos: .userInitiated).async {
            var err: NSDictionary?
            NSAppleScript(source: src)?.executeAndReturnError(&err)
            if let err { NSLog("AntigravityBar dark mode: \(err)") }
        }
    }

    static var isDarkMode: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func openApp(_ path: String) {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
    }

    static func openAntigravityApp() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity") {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        } else if FileManager.default.fileExists(atPath: "/Applications/Antigravity.app") {
            openApp("/Applications/Antigravity.app")
        }
    }

    static func openAntigravityIDE() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.antigravity-ide") {
            NSWorkspace.shared.openApplication(at: u, configuration: .init())
        } else if FileManager.default.fileExists(atPath: "/Applications/Antigravity IDE.app") {
            openApp("/Applications/Antigravity IDE.app")
        }
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> Process? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
        return p
    }

    /// Walk up the process tree from `pid` and bring the first real app (Terminal, iTerm2, Antigravity, Antigravity IDE…) forward.
    /// In Terminal and iTerm2 it also selects the exact tab that session runs in, not just the app.
    static func activateOwner(of pid: Int32?, surface: String = "") {
        var p = pid ?? 0
        let tty = pid.flatMap(ttyName)
        for _ in 0..<16 where p > 1 {
            if let app = NSRunningApplication(processIdentifier: p), app.activationPolicy == .regular {
                if let tty, let bundle = app.bundleIdentifier, ["com.apple.Terminal", "com.googlecode.iterm2"].contains(bundle) {
                    DispatchQueue.global(qos: .userInitiated).async {
                        if !focusTerminalTab(bundle: bundle, tty: tty) { DispatchQueue.main.async { app.activate() } }
                    }
                    return
                }
                app.activate()
                return
            }
            guard let parent = parentPID(p), parent != p else { break }
            p = parent
        }
        if surface == "ide" { openAntigravityIDE(); return }
        if surface == "app" { openAntigravityApp(); return }
        if FileManager.default.fileExists(atPath: "/Applications/Antigravity.app") {
            openAntigravityApp()
        } else {
            openAntigravityIDE()
        }
    }

    /// "/dev/ttys003" for a process running in a terminal tab, else nil.
    static func ttyName(_ pid: Int32) -> String? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let dev = info.kp_eproc.e_tdev
        guard dev != -1, dev != 0, let name = devname(dev, S_IFCHR) else { return nil }
        let s = String(cString: name)
        return s.hasPrefix("tty") ? "/dev/" + s : nil
    }

    /// Selects the Terminal / iTerm2 tab whose tty is `tty` and brings its window forward. Off the main thread.
    private static func focusTerminalTab(bundle: String, tty: String) -> Bool {
        MediaMonitor.osascript(terminalScript(bundle: bundle, tty: tty)) == "ok"
    }

    /// The AppleScript that selects a Terminal / iTerm2 tab by tty (also compiled by the self-test).
    static func terminalScript(bundle: String, tty: String) -> String {
        bundle == "com.apple.Terminal" ? """
        tell application "Terminal"
          repeat with w in windows
            repeat with t in tabs of w
              if tty of t is "\(tty)" then
                set selected of t to true
                set index of w to 1
                activate
                return "ok"
              end if
            end repeat
          end repeat
        end tell
        return ""
        """ : """
        tell application "iTerm2"
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                if tty of s is "\(tty)" then
                  tell w to select
                  tell t to select
                  tell s to select
                  activate
                  return "ok"
                end if
              end repeat
            end repeat
          end repeat
        end tell
        return ""
        """
    }

    private static func parentPID(_ pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}

/// Keeps the Mac awake while on (wraps /usr/bin/caffeinate).
final class Caffeine {
    private var process: Process?
    private(set) var until: Date?
    var isOn: Bool { process?.isRunning == true }

    func toggle() {
        if isOn { stop() } else { until = nil; process = SystemActions.run("/usr/bin/caffeinate", ["-di", "-w", "\(getpid())"]) }
    }

    /// Keep awake for `seconds`, then stop on its own.
    func start(for seconds: Double) {
        stop()
        until = Date().addingTimeInterval(seconds)
        process = SystemActions.run("/usr/bin/caffeinate", ["-di", "-t", "\(Int(seconds))", "-w", "\(getpid())"])
    }

    func stop() {
        process?.terminate()
        process = nil
        until = nil
    }
}

// MARK: - Keyboard events (Esc, F-keys, shortcuts, media keys)

enum Keyboard {
    /// Posting key events needs Accessibility permission; ask once if we don't have it.
    @discardableResult
    static func ensureTrusted(prompt: Bool = true) -> Bool {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }

    static let codes: [String: CGKeyCode] = [
        "esc": 53, "escape": 53, "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113,
        "a": 0, "b": 11, "c": 8, "d": 2, "e": 14, "f": 3, "g": 5, "h": 4, "i": 34, "j": 38, "k": 40, "l": 37, "m": 46,
        "n": 45, "o": 31, "p": 35, "q": 12, "r": 15, "s": 1, "t": 17, "u": 32, "v": 9, "w": 13, "x": 7, "y": 16, "z": 6,
        "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
        "-": 27, "=": 24, "[": 33, "]": 30, ";": 41, "'": 39, ",": 43, ".": 47, "/": 44, "`": 50, "\\": 42,
    ]

    /// "cmd+shift+4", "esc", "f5", "ctrl+left"
    static func press(combo: String) {
        guard ensureTrusted() else { return }
        var flags = CGEventFlags()
        var key: CGKeyCode?
        for part in combo.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "alt", "opt", "option", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            case "fn": flags.insert(.maskSecondaryFn)
            default: key = codes[part]
            }
        }
        guard let key else { NSLog("AntigravityBar: unknown key in \(combo)"); return }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    enum MediaKey: Int32 { case playPause = 16, next = 17, previous = 18 }

    /// Hardware media key: controls whatever is playing (Spotify, Music, browsers…). Returns false without permission.
    @discardableResult
    static func media(_ key: MediaKey) -> Bool {
        guard ensureTrusted(prompt: false) else { return false }
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key.rawValue << 16) | ((down ? 0xA : 0xB) << 8))
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
        return true
    }
}

// MARK: - Night Shift (CoreBrightness, private)

enum NightShift {
    private static let client: NSObject? = {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let cls = NSClassFromString("CBBlueLightClient") as? NSObject.Type else { return nil }
        return cls.init()
    }()

    static var available: Bool { client != nil }

    static var isOn: Bool {
        guard let c = client else { return false }
        let sel = NSSelectorFromString("getBlueLightStatus:")
        guard let m = class_getInstanceMethod(type(of: c), sel) else { return false }
        typealias Fn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> ObjCBool
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 128, alignment: 8)
        defer { buf.deallocate() }
        buf.initializeMemory(as: UInt8.self, repeating: 0, count: 128)
        guard unsafeBitCast(method_getImplementation(m), to: Fn.self)(c, sel, buf).boolValue else { return false }
        return buf.load(fromByteOffset: 1, as: UInt8.self) != 0
    }

    static func set(_ on: Bool) {
        guard let c = client else { return }
        let sel = NSSelectorFromString("setEnabled:")
        guard let m = class_getInstanceMethod(type(of: c), sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, ObjCBool) -> ObjCBool
        _ = unsafeBitCast(method_getImplementation(m), to: Fn.self)(c, sel, ObjCBool(on))
    }
}

// MARK: - Keyboard backlight (CoreBrightness, private)

enum KeyboardLight {
    private static let client: NSObject? = {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        guard let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else { return nil }
        return cls.init()
    }()

    private static var keyboardID: UInt64? {
        guard let c = client, c.responds(to: NSSelectorFromString("copyKeyboardBacklightIDs")),
              let ids = c.perform(NSSelectorFromString("copyKeyboardBacklightIDs"))?.takeRetainedValue() as? [NSNumber] else { return nil }
        return ids.first?.uint64Value
    }

    static var available: Bool { keyboardID != nil }

    static func get() -> Float? {
        guard let c = client, let id = keyboardID else { return nil }
        let sel = NSSelectorFromString("brightnessForKeyboard:")
        guard let m = class_getInstanceMethod(type(of: c), sel) else { return nil }
        typealias Fn = @convention(c) (AnyObject, Selector, UInt64) -> Float
        return unsafeBitCast(method_getImplementation(m), to: Fn.self)(c, sel, id)
    }

    static func set(_ v: Float) {
        guard let c = client, let id = keyboardID else { return }
        let autoSel = NSSelectorFromString("enableAutoBrightness:forKeyboard:")
        if let m = class_getInstanceMethod(type(of: c), autoSel) {
            typealias A = @convention(c) (AnyObject, Selector, ObjCBool, UInt64) -> ObjCBool
            _ = unsafeBitCast(method_getImplementation(m), to: A.self)(c, autoSel, false, id)
        }
        let sel = NSSelectorFromString("setBrightness:fadeSpeed:commit:forKeyboard:")
        if let m = class_getInstanceMethod(type(of: c), sel) {
            typealias F = @convention(c) (AnyObject, Selector, Float, Int32, ObjCBool, UInt64) -> ObjCBool
            _ = unsafeBitCast(method_getImplementation(m), to: F.self)(c, sel, min(1, max(0, v)), 0, true, id)
        }
    }
}

// MARK: - Output devices (switch speakers / headphones / AirPods)

enum AudioDevices {
    struct Device { let id: AudioDeviceID; let name: String }

    static var outputs: [Device] {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            var sAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var sSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &sAddr, 0, nil, &sSize) == noErr, sSize > 0 else { return nil }
            return Device(id: id, name: name(id))
        }
    }

    static func name(_ id: AudioDeviceID) -> String {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let n = name?.takeRetainedValue() else { return "Output" }
        return n as String
    }

    static var current: AudioDeviceID? {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr, id != 0 else { return nil }
        return id
    }

    static func setCurrent(_ id: AudioDeviceID) {
        var dev = id
        for sel in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &dev)
        }
    }

    static func symbol(for name: String) -> String {
        let n = name.lowercased()
        if n.contains("airpods max") { return "airpodsmax" }
        if n.contains("airpods pro") { return "airpodspro" }
        if n.contains("airpods") { return "airpods" }
        if n.contains("headphone") || n.contains("beats") || n.contains("buds") { return "headphones" }
        if n.contains("display") || n.contains("hdmi") || n.contains("tv") { return "tv" }
        if n.contains("macbook") || n.contains("built-in") || n.contains("internal") { return "laptopcomputer" }
        return "hifispeaker.fill"
    }
}

// MARK: - Touch Bar display power (keep it from dimming / sleeping)

enum TouchBarDisplay {
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DFRBrightness.framework/DFRBrightness", RTLD_LAZY)
    private typealias Create = @convention(c) (UnsafeRawPointer?) -> UnsafeMutableRawPointer?
    private typealias Get = @convention(c) (UnsafeMutableRawPointer) -> Int64
    private typealias SetStep = @convention(c) (UnsafeMutableRawPointer, Int64) -> Int32
    private typealias Act = @convention(c) (UnsafeMutableRawPointer) -> Int32

    private static var cached: UnsafeMutableRawPointer?
    private static var client: UnsafeMutableRawPointer? {
        if cached == nil, let lib, let s = dlsym(lib, "DFRBrightnessClientCreate") { cached = unsafeBitCast(s, to: Create.self)(nil) }
        return cached
    }

    static func reconnect() { cached = nil }

    private static func fn<T>(_ name: String, _ t: T.Type) -> T? {
        guard let lib, let s = dlsym(lib, name) else { return nil }
        return unsafeBitCast(s, to: t)
    }

    static var available: Bool { client != nil }
    static var state: Int64? { client.flatMap { c in fn("DFRBrightnessClientGetDisplayState", Get.self)?(c) } }
    static var dimStep: Int64? { client.flatMap { c in fn("DFRBrightnessClientGetDimmingStep", Get.self)?(c) } }

    static var macIsAwake: Bool {
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return false }
        if let s = CGSessionCopyCurrentDictionary() as? [String: Any] {
            if (s["CGSSessionScreenIsLocked"] as? Bool) == true { return false }
            if (s[kCGSessionOnConsoleKey as String] as? Bool) == false { return false }
        }
        let pm = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { if pm != 0 { IOObjectRelease(pm) } }
        if pm != 0, let clam = IORegistryEntryCreateCFProperty(pm, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool, clam { return false }
        return true
    }

    @discardableResult
    static func keepLit() -> Bool {
        guard let c = client, macIsAwake else { return false }
        var acted = false
        if state == 1, let on = fn("DFRBrightnessClientDisplayTurnOn", Act.self) { _ = on(c); acted = true }
        if let step = dimStep, step > 1, let set = fn("DFRBrightnessClientDisplaySetDimmingStep", SetStep.self) { _ = set(c, 1); acted = true }
        return acted
    }

    static func dimForTest() {
        if let c = client, let set = fn("DFRBrightnessClientDisplaySetDimmingStep", SetStep.self) { _ = set(c, 2) }
    }
}

// MARK: - MacBook Fan Control (AppleSMC via IOKit)

enum FanControl {
    struct FanInfo {
        let index: Int
        let currentRPM: Int
        let minRPM: Int
        let maxRPM: Int
        let isManual: Bool
    }

    private struct SMCKeyDataVers {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }

    private struct SMCKeyDataPLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }

    private struct SMCKeyDataKeyInfo {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }

    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCKeyDataVers()
        var pLimitData = SMCKeyDataPLimitData()
        var keyInfo = SMCKeyDataKeyInfo()
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
            UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
        ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }

    private static let kSMCReadKey: UInt8 = 5
    private static let kSMCWriteKey: UInt8 = 6
    private static let kSMCGetKeyInfo: UInt8 = 9
    private static let kSMCHandleYPCEvent: UInt32 = 2

    private static func fourCC(_ s: String) -> UInt32 {
        var res: UInt32 = 0
        for b in s.utf8.prefix(4) { res = (res << 8) | UInt32(b) }
        return res
    }

    private static func openSMC() -> io_connect_t? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        var conn: io_connect_t = 0
        let kr = IOServiceOpen(svc, mach_task_self_, 0, &conn)
        guard kr == kIOReturnSuccess, conn != 0 else { return nil }
        return conn
    }

    private static func callSMC(_ conn: io_connect_t, input: inout SMCKeyData, output: inout SMCKeyData) -> kern_return_t {
        var outSize = MemoryLayout<SMCKeyData>.stride
        return IOConnectCallStructMethod(conn, kSMCHandleYPCEvent, &input, MemoryLayout<SMCKeyData>.stride, &output, &outSize)
    }

    private static func readKey(_ conn: io_connect_t, _ name: String) -> (dataType: UInt32, bytes: [UInt8])? {
        var inp = SMCKeyData()
        inp.key = fourCC(name)
        inp.data8 = kSMCGetKeyInfo
        var out = SMCKeyData()
        guard callSMC(conn, input: &inp, output: &out) == kIOReturnSuccess, out.result == 0 else { return nil }
        let size = Int(out.keyInfo.dataSize)
        let dtype = out.keyInfo.dataType
        guard size > 0, size <= 32 else { return nil }

        inp = SMCKeyData()
        inp.key = fourCC(name)
        inp.keyInfo.dataSize = UInt32(size)
        inp.data8 = kSMCReadKey
        out = SMCKeyData()
        guard callSMC(conn, input: &inp, output: &out) == kIOReturnSuccess, out.result == 0 else { return nil }
        let arr = withUnsafeBytes(of: out.bytes) { Array($0.prefix(size)) }
        return (dtype, arr)
    }

    @discardableResult
    private static func writeKey(_ conn: io_connect_t, _ name: String, bytes: [UInt8]) -> Bool {
        var inp = SMCKeyData()
        inp.key = fourCC(name)
        inp.data8 = kSMCGetKeyInfo
        var out = SMCKeyData()
        guard callSMC(conn, input: &inp, output: &out) == kIOReturnSuccess, out.result == 0 else { return false }
        let size = Int(out.keyInfo.dataSize)
        guard size > 0, bytes.count >= size else { return false }

        inp = SMCKeyData()
        inp.key = fourCC(name)
        inp.keyInfo.dataSize = UInt32(size)
        inp.data8 = kSMCWriteKey
        withUnsafeMutableBytes(of: &inp.bytes) { buf in
            for i in 0..<min(size, 32) { buf[i] = bytes[i] }
        }
        out = SMCKeyData()
        let kr = callSMC(conn, input: &inp, output: &out)
        return kr == kIOReturnSuccess && out.result == 0
    }

    private static func decodeRPM(_ dataType: UInt32, _ bytes: [UInt8]) -> Int {
        if dataType == fourCC("flt "), bytes.count >= 4 {
            let val = bytes.withUnsafeBytes { $0.load(as: Float.self) }
            return max(0, Int(val.rounded()))
        }
        if dataType == fourCC("fpe2"), bytes.count >= 2 {
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Int(raw >> 2)
        }
        if bytes.count >= 2 {
            let raw = (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            return Int(raw >> 2)
        }
        return 0
    }

    private static func encodeRPM(_ dataType: UInt32, rpm: Int) -> [UInt8] {
        if dataType == fourCC("flt ") {
            var f = Float(rpm)
            return withUnsafeBytes(of: &f) { Array($0) }
        }
        let raw = UInt16(max(0, min(16383, rpm))) << 2
        return [UInt8(raw >> 8), UInt8(raw & 0xFF)]
    }

    static let fanCount: Int = {
        guard let conn = openSMC() else { return 0 }
        defer { IOServiceClose(conn) }
        guard let (_, bytes) = readKey(conn, "FNum"), let first = bytes.first else { return 0 }
        return Int(first)
    }()

    static var isSupported: Bool { fanCount > 0 }

    static func readFans() -> [FanInfo] {
        let count = fanCount
        guard count > 0, let conn = openSMC() else { return [] }
        defer { IOServiceClose(conn) }
        var mask: UInt16 = 0
        if let (_, mb) = readKey(conn, "FS! "), mb.count >= 2 {
            mask = (UInt16(mb[0]) << 8) | UInt16(mb[1])
        }
        var out: [FanInfo] = []
        for i in 0..<count {
            let ac = readKey(conn, "F\(i)Ac").map { decodeRPM($0.dataType, $0.bytes) } ?? 0
            let mn = readKey(conn, "F\(i)Mn").map { decodeRPM($0.dataType, $0.bytes) } ?? 1200
            let mx = readKey(conn, "F\(i)Mx").map { decodeRPM($0.dataType, $0.bytes) } ?? 6000
            let manual = (mask & (1 << i)) != 0
            out.append(FanInfo(index: i, currentRPM: ac, minRPM: mn, maxRPM: max(mn + 1, mx), isManual: manual))
        }
        return out
    }

    @discardableResult
    static func setAuto() -> Bool {
        guard fanCount > 0, let conn = openSMC() else { return false }
        defer { IOServiceClose(conn) }
        return writeKey(conn, "FS! ", bytes: [0, 0])
    }

    @discardableResult
    static func setSpeed(percent: Float) -> Bool {
        let count = fanCount
        guard count > 0, let conn = openSMC() else { return false }
        defer { IOServiceClose(conn) }
        let p = max(0, min(1, percent))
        let mask = UInt16((1 << count) - 1)
        guard writeKey(conn, "FS! ", bytes: [UInt8(mask >> 8), UInt8(mask & 0xFF)]) else { return false }
        var ok = true
        for i in 0..<count {
            let mn = readKey(conn, "F\(i)Mn").map { decodeRPM($0.dataType, $0.bytes) } ?? 1200
            let mx = readKey(conn, "F\(i)Mx").map { decodeRPM($0.dataType, $0.bytes) } ?? 6000
            let target = mn + Int((Float(max(0, mx - mn)) * p).rounded())
            let dtype = readKey(conn, "F\(i)Tg")?.dataType ?? fourCC("fpe2")
            if !writeKey(conn, "F\(i)Tg", bytes: encodeRPM(dtype, rpm: target)) { ok = false }
        }
        return ok
    }
}
