import Foundation

/// One live Antigravity session (CLI, Desktop App, or IDE).
struct AntigravitySession {
    let conversationId: String
    let pid: Int32
    let surface: String          // "cli" | "app" | "ide"
    let cwd: String
    let transcriptPath: String
    let model: String
    let status: String           // "working" | "attention" | "idle"
    let statusUpdatedAt: Date
    let lastUserInput: String

    var displayName: String {
        let base = (cwd as NSString).lastPathComponent
        if !base.isEmpty && base != "/" { return base }
        switch surface {
        case "app": return "Antigravity"
        case "ide": return "Antigravity IDE"
        default: return "agy"
        }
    }
}

/// Watches every Antigravity session on this Mac (CLI `agy`, Antigravity 2.0 Desktop, and Antigravity IDE)
/// via ~/.antigravitybar/sessions/*.json, ~/.antigravitybar/events.jsonl, and passive transcript discovery.
final class AntigravityMonitor {
    enum Kind { case idle, working, done, attention }
    enum FilterMode: String, CaseIterable {
        case all, active, pinned
        var label: String {
            switch self {
            case .all: return "ALL"
            case .active: return "ACT"
            case .pinned: return "PIN"
            }
        }
    }

    struct DoneEvent { let conversationId: String; let pid: Int32; let surface: String; let name: String; let duration: TimeInterval; let at: Date }
    struct Attention { let message: String; let at: Date }

    struct Summary {
        var kind: Kind
        var title: String
        var subtitle: String
        var focusPid: Int32?
        var focusSurface: String = "cli"
        var celebrate = false
        var sleepy = false
        var workingCount = 0
    }

    private(set) var sessions: [String: AntigravitySession] = [:]
    private var activeSince: [String: Date] = [:]
    private(set) var lastDone: DoneEvent?
    private(set) var lastFinishedAt: Date?
    private(set) var attention: [String: Attention] = [:]
    private(set) var lastActivity = Date()
    private(set) var doneToday = 0
    private var doneDay = Calendar.current.startOfDay(for: Date())
    private var initialized = false

    var onDone: ((DoneEvent) -> Void)?
    var onAttention: (() -> Void)?

    private let home = FileManager.default.homeDirectoryForCurrentUser.path
    private var sessionsDir: String { home + "/.antigravitybar/sessions" }
    private var eventsPath: String { home + "/.antigravitybar/events.jsonl" }
    private var eventsOffset: UInt64 = 0

    struct Activity {
        var task = ""
        var now = ""
        var model = ""
        var at = Date.distantPast
        var thinking = false
    }
    private(set) var activity: [String: Activity] = [:]
    private var transcriptSize: [String: UInt64] = [:]
    private(set) var pinnedIds: Set<String> = []
    private(set) var customOrder: [String] = []
    private(set) var dismissedIds: Set<String> = []
    var filterMode: FilterMode = .all
    private var lastInterruptAt: [String: Date] = [:]
    private var orderPath: String { home + "/.antigravitybar/task-order.json" }
    private var lastActivityPoll = 0.0
    var showActivity = true
    var wantActivityUntil = 0.0

    init() {
        let attrs = try? FileManager.default.attributesOfItem(atPath: eventsPath)
        eventsOffset = (attrs?[.size] as? NSNumber)?.uint64Value ?? 0
        loadOrder()
    }

    private func loadOrder() {
        guard let data = FileManager.default.contents(atPath: orderPath),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let p = j["pinned"] as? [String] { pinnedIds = Set(p) }
        if let o = j["order"] as? [String] { customOrder = o }
    }

    private func saveOrder() {
        let dir = home + "/.antigravitybar"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let payload: [String: Any] = ["pinned": Array(pinnedIds).sorted(), "order": customOrder]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: orderPath), options: .atomic)
        }
    }

    func cycleFilter() {
        let all = FilterMode.allCases
        let idx = all.firstIndex(of: filterMode) ?? 0
        filterMode = all[(idx + 1) % all.count]
    }

    func togglePin(_ conversationId: String) {
        if pinnedIds.contains(conversationId) { pinnedIds.remove(conversationId) }
        else { pinnedIds.insert(conversationId) }
        if !customOrder.contains(conversationId) { customOrder.append(conversationId) }
        saveOrder()
    }

    func moveTask(_ conversationId: String, delta: Int) {
        for r in rows where !customOrder.contains(r.conversationId) { customOrder.append(r.conversationId) }
        guard let i = customOrder.firstIndex(of: conversationId) else { return }
        let target = i + delta
        guard target >= 0, target < customOrder.count else { return }
        customOrder.swapAt(i, target)
        saveOrder()
    }

    func dismissTask(_ conversationId: String) {
        dismissedIds.insert(conversationId)
        attention[conversationId] = nil
        if let s = sessions[conversationId], s.pid <= 1 {
            try? FileManager.default.removeItem(atPath: sessionsDir + "/\(conversationId).json")
            sessions[conversationId] = nil
        } else if let s = sessions[conversationId], !isActive(s.status) {
            sessions[conversationId] = nil
        }
    }

    @discardableResult
    func interruptTask(_ conversationId: String) -> String {
        guard let s = sessions[conversationId] else { return "Gone" }
        if s.pid > 1 {
            let now = Date()
            if let last = lastInterruptAt[conversationId], now.timeIntervalSince(last) < 3 {
                kill(s.pid, SIGTERM)
                lastInterruptAt[conversationId] = nil
                return "Terminated"
            }
            kill(s.pid, SIGINT)
            lastInterruptAt[conversationId] = now
            attention[conversationId] = nil
            return "Interrupted"
        }
        SystemActions.activateOwner(of: s.pid, surface: s.surface)
        attention[conversationId] = nil
        if !isActive(s.status) { dismissedIds.insert(conversationId) }
        return "Focused"
    }

    func poll() {
        pollSessions()
        pollEvents()
        pollActivity()
        let today = Calendar.current.startOfDay(for: Date())
        if today != doneDay { doneDay = today; doneToday = 0 }
    }

    // MARK: Sessions

    private func isAttentionStatus(_ s: String) -> Bool {
        let l = s.lowercased()
        return l.contains("attention") || l.contains("wait") || l.contains("permission") || l.contains("approv") || l.contains("question")
    }

    private func isActive(_ s: String) -> Bool { s.lowercased() != "idle" }

    private func pollSessions() {
        let fm = FileManager.default
        var seen = Set<String>()
        var newest = Date.distantPast
        let now = Date()

        if let files = try? fm.contentsOfDirectory(atPath: sessionsDir) {
            for f in files where f.hasSuffix(".json") {
                let full = sessionsDir + "/" + f
                guard let data = fm.contents(atPath: full),
                      let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let cid = j["conversationId"] as? String, !cid.isEmpty else { continue }
                let pid = (j["pid"] as? NSNumber)?.int32Value ?? 0
                let updated = (j["updatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) } ?? now
                let age = now.timeIntervalSince(updated)
                let pidAlive = pid > 1 && (kill(pid, 0) == 0 || errno == EPERM)
                // Keep recent sessions (up to 4h) even if hook PID exited, or live PIDs
                if !pidAlive && age > 4 * 3600 { continue }

                var status = (j["status"] as? String) ?? "idle"
                if status == "working" && age > 180 { status = "idle" }
                let s = AntigravitySession(
                    conversationId: cid,
                    pid: pidAlive ? pid : 0,
                    surface: j["surface"] as? String ?? "cli",
                    cwd: j["cwd"] as? String ?? "",
                    transcriptPath: j["transcriptPath"] as? String ?? "",
                    model: j["model"] as? String ?? "",
                    status: status,
                    statusUpdatedAt: updated,
                    lastUserInput: j["lastUserInput"] as? String ?? ""
                )
                seen.insert(cid)

                let prev = sessions[cid]
                let wasActive = prev.map { isActive($0.status) } ?? false
                let nowActive = isActive(status)

                if nowActive && !wasActive {
                    dismissedIds.remove(cid)
                    activeSince[cid] = min(updated, now)
                    if initialized { lastActivity = now }
                }
                if initialized, wasActive, !nowActive, let prev {
                    let start = activeSince[cid] ?? prev.statusUpdatedAt
                    let ev = DoneEvent(conversationId: cid, pid: s.pid, surface: s.surface, name: s.displayName,
                                       duration: now.timeIntervalSince(start), at: now)
                    lastDone = ev
                    lastFinishedAt = ev.at
                    lastActivity = ev.at
                    doneToday += 1
                    attention[cid] = nil
                    onDone?(ev)
                }
                if !nowActive { activeSince[cid] = nil }

                let wasAttention = prev.map { isAttentionStatus($0.status) } ?? false
                if isAttentionStatus(status), !wasAttention, attention[cid] == nil {
                    attention[cid] = Attention(message: "Waiting for your input", at: now)
                    onAttention?()
                } else if !isAttentionStatus(status), prev.map({ isAttentionStatus($0.status) }) == true {
                    attention[cid] = nil
                }

                if !initialized {
                    if !nowActive { lastFinishedAt = max(lastFinishedAt ?? .distantPast, updated) }
                    newest = max(newest, nowActive ? now : updated)
                }
                sessions[cid] = s
            }
        }

        // Passive discovery: pick up recent conversations from ~/.gemini/antigravity*/brain even without hooks
        for (dirName, surf) in [("antigravity-cli", "cli"), ("antigravity", "app"), ("antigravity-ide", "ide")] {
            let brain = home + "/.gemini/" + dirName + "/brain"
            guard let cids = try? fm.contentsOfDirectory(atPath: brain) else { continue }
            for cid in cids where !seen.contains(cid) && cid != "tempmediaStorage" {
                let tpath = brain + "/" + cid + "/.system_generated/logs/transcript.jsonl"
                guard let attrs = try? fm.attributesOfItem(atPath: tpath),
                      let mod = attrs[.modificationDate] as? Date,
                      now.timeIntervalSince(mod) < 3600 else { continue }
                seen.insert(cid)
                let lockPath = home + "/.gemini/" + dirName + "/presence/" + cid + ".lock"
                let hasLock = fm.fileExists(atPath: lockPath)
                let status = (hasLock && now.timeIntervalSince(mod) < 25) ? "working" : "idle"
                sessions[cid] = AntigravitySession(
                    conversationId: cid, pid: 0, surface: surf, cwd: "",
                    transcriptPath: tpath, model: "", status: status, statusUpdatedAt: mod, lastUserInput: ""
                )
            }
        }

        for cid in sessions.keys where !seen.contains(cid) {
            attention[cid] = nil
            sessions[cid] = nil
            activeSince[cid] = nil
        }
        if !initialized, newest > .distantPast { lastActivity = newest }
        attention = attention.filter { now.timeIntervalSince($0.value.at) < 30 * 60 }
        initialized = true
    }

    // MARK: Transcript activity

    private func resolveTranscriptPath(_ s: AntigravitySession) -> String? {
        if !s.transcriptPath.isEmpty, FileManager.default.fileExists(atPath: s.transcriptPath) { return s.transcriptPath }
        let dirName = s.surface == "app" ? "antigravity" : (s.surface == "ide" ? "antigravity-ide" : "antigravity-cli")
        let p = home + "/.gemini/" + dirName + "/brain/" + s.conversationId + "/.system_generated/logs/transcript.jsonl"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }

    private func pollActivity() {
        let t = Clock.t()
        let wanted = t < wantActivityUntil
        guard t - lastActivityPoll >= (wanted ? 0.9 : 3.9) else { return }
        lastActivityPoll = t
        for s in sessions.values where wanted || isActive(s.status) || activity[s.conversationId] == nil {
            guard let path = resolveTranscriptPath(s),
                  let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber else { continue }
            let sz = size.uint64Value
            if transcriptSize[s.conversationId] == sz { continue }
            transcriptSize[s.conversationId] = sz
            if let a = Self.readActivity(path: path, size: sz, previous: activity[s.conversationId]) {
                activity[s.conversationId] = a
            }
        }
        let live = Set(sessions.keys)
        activity = activity.filter { live.contains($0.key) }
        transcriptSize = transcriptSize.filter { live.contains($0.key) }
    }

    /// Reads the last 96 KB (up to 1 MB) of an Antigravity `transcript.jsonl` to extract the latest prompt and step.
    static func readActivity(path: String, size: UInt64, previous: Activity?) -> Activity? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var a = previous ?? Activity()
        var gotNow = false, gotTask = false
        var span: UInt64 = 96 * 1024
        while true {
            let start = size > span ? size - span : 0
            try? h.seek(toOffset: start)
            guard let data = try? h.read(upToCount: Int(size - start)) else { return nil }
            var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
            if start > 0, !lines.isEmpty { lines.removeFirst() }
            for line in lines.reversed() where line.count < 400_000 {
                if gotNow && gotTask { break }
                guard let j = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                      let type = j["type"] as? String else { continue }
                if type == "USER_INPUT", !gotTask, let raw = j["content"] as? String {
                    a.task = cleanUserRequest(raw)
                    gotTask = !a.task.isEmpty
                    if !gotNow {
                        gotNow = true
                        a.now = "Thinking…"
                        a.thinking = true
                        if let ts = j["created_at"] as? String { a.at = ISO8601DateFormatter.agyISO.date(from: ts) ?? Date() }
                    }
                } else if type == "PLANNER_RESPONSE", !gotNow {
                    gotNow = true
                    a.thinking = false
                    if let m = j["model"] as? String, !m.isEmpty { a.model = m }
                    if let calls = j["tool_calls"] as? [[String: Any]], let last = calls.last {
                        let name = last["name"] as? String ?? ""
                        let args = last["args"] as? [String: Any] ?? [:]
                        a.now = describe(tool: name, args: args)
                    } else if let content = j["content"] as? String, !content.isEmpty {
                        a.now = oneLine(content, max: 160)
                    } else if let th = j["thinking"] as? String, !th.isEmpty {
                        a.now = "Thinking…"
                        a.thinking = true
                    } else {
                        gotNow = false
                    }
                    if let ts = j["created_at"] as? String { a.at = ISO8601DateFormatter.agyISO.date(from: ts) ?? Date() }
                }
            }
            if (gotNow && gotTask) || start == 0 || span >= 1024 * 1024 { break }
            span *= 4
        }
        return a
    }

    static func cleanUserRequest(_ raw: String) -> String {
        var s = raw
        if let r1 = s.range(of: "<USER_REQUEST>"), let r2 = s.range(of: "</USER_REQUEST>") {
            s = String(s[r1.upperBound..<r2.lowerBound])
        }
        return oneLine(s, max: 140)
    }

    static func oneLine(_ s: String, max: Int) -> String {
        var t = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
        t = t.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        t = t.trimmingCharacters(in: .whitespaces)
        return t.count > max ? String(t.prefix(max - 1)) + "…" : t
    }

    /// Describes an Antigravity tool call in plain English.
    static func describe(tool: String, args: [String: Any]) -> String {
        func str(_ k: String) -> String { args[k] as? String ?? "" }
        func file(_ k: String) -> String { (str(k) as NSString).lastPathComponent }
        switch tool {
        case "run_command":
            let s = str("toolSummary")
            if !s.isEmpty { return oneLine(s, max: 70) }
            return "Running " + oneLine(str("CommandLine"), max: 60)
        case "read_file": return "Reading " + file("Path")
        case "edit_file": return "Editing " + file("Path")
        case "write_file": return "Writing " + file("Path")
        case "search_web": return "Searching: " + oneLine(str("query"), max: 50)
        case "invoke_subagent": return "Subagent: " + oneLine(str("Role"), max: 50)
        case "ask_question": return "Asking you a question"
        case "exit_plan_mode": return "Presenting plan for review"
        case "enter_plan_mode": return "Entering plan mode"
        case "update_steps": return "Updating checklist"
        case "run_workflow": return "Running workflow"
        case "call_mcp_tool": return "MCP: " + str("ToolName").replacingOccurrences(of: "_", with: " ")
        default: return "Using " + tool.replacingOccurrences(of: "_", with: " ")
        }
    }

    // MARK: Hook events (~/.antigravitybar/events.jsonl)

    private func pollEvents() {
        guard let h = FileHandle(forReadingAtPath: eventsPath) else { return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < eventsOffset { eventsOffset = 0 }
        guard size > eventsOffset else { return }
        try? h.seek(toOffset: eventsOffset)
        guard let data = try? h.read(upToCount: Int(size - eventsOffset)),
              let lastNL = data.lastIndex(of: 0x0A) else { return }
        let chunk = data[data.startIndex...lastNL]
        eventsOffset += UInt64(chunk.count)

        for line in chunk.split(separator: 0x0A) {
            guard let j = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let ev = j["event"] as? String else { continue }
            let cid = j["cid"] as? String ?? ""
            let tool = j["tool"] as? String ?? ""
            switch ev {
            case "PreToolUse":
                if tool == "ask_question" || tool == "enter_plan_mode" {
                    attention[cid] = Attention(message: tool == "ask_question" ? "Waiting for your answer" : "Plan review needed", at: Date())
                    lastActivity = Date()
                    onAttention?()
                } else {
                    attention[cid] = nil
                    lastActivity = Date()
                }
            case "Stop":
                attention[cid] = nil
                lastActivity = Date()
            default:
                break
            }
        }

        if eventsOffset > 256 * 1024, eventsOffset == size {
            try? Data().write(to: URL(fileURLWithPath: eventsPath))
            eventsOffset = 0
        }
    }

    // MARK: Summary & Rows

    static func demoSummary(_ t: Double) -> Summary {
        let c = t.truncatingRemainder(dividingBy: 9)
        if c < 3.5 {
            return Summary(kind: .working, title: "antigravity-touch-bar", subtitle: "working · \(Fmt.clock(83 + c)) · +1 more", workingCount: 2)
        } else if c < 6.5 {
            return Summary(kind: .done, title: "Done · antigravity-touch-bar", subtitle: "finished in 1m 27s · tap to open",
                           celebrate: c < 5.5, workingCount: 1)
        }
        return Summary(kind: .attention, title: "Needs you · deploy-infra",
                       subtitle: "Waiting for your answer · tap to open", workingCount: 1)
    }

    var sessionStates: [(String, Kind)] {
        if Clock.isDemo {
            let c = Clock.t().truncatingRemainder(dividingBy: 9)
            return [("a", c < 3.5 ? .working : (c < 6.5 ? .done : .attention)), ("b", .working), ("c", .idle), ("d", .idle)]
        }
        let now = Date()
        return sessions.values.sorted { $0.statusUpdatedAt > $1.statusUpdatedAt }.map { s in
            if attention[s.conversationId] != nil { return (s.displayName, .attention) }
            if isActive(s.status) { return (s.displayName, .working) }
            if let d = lastDone, d.conversationId == s.conversationId, now.timeIntervalSince(d.at) < 120 { return (s.displayName, .done) }
            return (s.displayName, .idle)
        }
    }

    struct Row {
        let conversationId: String
        let pid: Int32
        let surface: String
        let model: String
        let project: String
        let name: String
        let kind: Kind
        let task: String
        let now: String
        let since: Date
        var isPinned: Bool = false
    }

    var rows: [Row] {
        if Clock.isDemo { return Self.demoRows(Clock.t()) }
        let now = Date()
        func rank(_ k: Kind) -> Int { switch k { case .attention: return 0; case .working: return 1; case .done: return 2; case .idle: return 3 } }
        let orderIndex = Dictionary(uniqueKeysWithValues: customOrder.enumerated().map { ($1, $0) })
        return sessions.values.compactMap { s -> Row? in
            if dismissedIds.contains(s.conversationId) { return nil }
            var k: Kind = .idle
            if attention[s.conversationId] != nil { k = .attention }
            else if isActive(s.status) { k = .working }
            else if let d = lastDone, d.conversationId == s.conversationId, now.timeIntervalSince(d.at) < 120 { k = .done }
            let pinned = pinnedIds.contains(s.conversationId)
            switch filterMode {
            case .all: break
            case .active: if k != .working && k != .attention { return nil }
            case .pinned: if !pinned { return nil }
            }
            let a = activity[s.conversationId]
            var line = a?.now ?? ""
            if k != .working, a?.thinking == true { line = "" }
            if k == .attention, let m = attention[s.conversationId]?.message { line = m }
            let since = k == .working ? (activeSince[s.conversationId] ?? s.statusUpdatedAt) : s.statusUpdatedAt
            let task = !(a?.task ?? "").isEmpty ? a!.task : Self.cleanUserRequest(s.lastUserInput)
            let model = !s.model.isEmpty ? s.model : (a?.model ?? "")
            return Row(conversationId: s.conversationId, pid: s.pid, surface: s.surface, model: model,
                       project: s.displayName, name: "", kind: k, task: task, now: line, since: since, isPinned: pinned)
        }.sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            if let ia = orderIndex[a.conversationId], let ib = orderIndex[b.conversationId], ia != ib { return ia < ib }
            return rank(a.kind) != rank(b.kind) ? rank(a.kind) < rank(b.kind) : a.since > b.since
        }
    }

    static func demoRows(_ t: Double) -> [Row] {
        let now = Date()
        return [
            Row(conversationId: "1", pid: 1, surface: "cli", model: "gemini-4-neon-high", project: "antigravity-bar", name: "Touch Bar UI",
                kind: .working, task: "build Agy mascot and Touch Bar widgets",
                now: ["Reading Hardware.swift", "Editing Agy.swift", "Running swiftc build", "Thinking…"][Int(t / 2.2) % 4],
                since: now.addingTimeInterval(-83 - t)),
            Row(conversationId: "2", pid: 2, surface: "app", model: "claude-opus-5-5", project: "deploy-infra", name: "Staging deploy",
                kind: .attention, task: "ship v2 to Cloud Run",
                now: "Waiting for your answer", since: now.addingTimeInterval(-40)),
            Row(conversationId: "3", pid: 3, surface: "ide", model: "gemini-4-carbon", project: "api-service", name: "Auth refactor",
                kind: .working, task: "update JWT middleware",
                now: "Editing middleware.ts", since: now.addingTimeInterval(-25 - t)),
            Row(conversationId: "4", pid: 4, surface: "cli", model: "gemini-4-neon", project: "docs", name: "README",
                kind: .idle, task: "update install guide",
                now: "Updated README.md", since: now.addingTimeInterval(-900)),
        ]
    }

    func summary(now: Date) -> Summary {
        if Clock.isDemo { return Demo.summary?(Clock.t()) ?? Self.demoSummary(Clock.t()) }
        let live = Array(sessions.values)
        let active = live.filter { isActive($0.status) }
            .sorted { (activeSince[$0.conversationId] ?? $0.statusUpdatedAt) > (activeSince[$1.conversationId] ?? $1.statusUpdatedAt) }

        if let (cid, a) = attention.max(by: { $0.value.at < $1.value.at }) {
            let s = live.first { $0.conversationId == cid }
            return Summary(kind: .attention,
                           title: "Needs you · " + (s?.displayName ?? "Antigravity"),
                           subtitle: a.message + " · tap to open",
                           focusPid: s?.pid,
                           focusSurface: s?.surface ?? "cli",
                           workingCount: active.count)
        }

        if let d = lastDone {
            let age = now.timeIntervalSince(d.at)
            if age < (active.isEmpty ? 120 : 6) {
                var sub = "finished in \(Fmt.duration(d.duration))"
                if !active.isEmpty { sub += " · \(active.count) still working" } else { sub += " · tap to open" }
                return Summary(kind: .done, title: "Done · \(d.name)", subtitle: sub,
                               focusPid: d.pid, focusSurface: d.surface, celebrate: age < 5, workingCount: active.count)
            }
        }

        if let top = active.first {
            let elapsed = now.timeIntervalSince(activeSince[top.conversationId] ?? top.statusUpdatedAt)
            var sub = (active.count > 1 ? "\(active.count) working · " : "working · ") + Fmt.clock(elapsed)
            if showActivity, let a = activity[top.conversationId], !a.now.isEmpty {
                sub += " · " + a.now
            }
            return Summary(kind: .working, title: top.displayName, subtitle: sub,
                           focusPid: top.pid, focusSurface: top.surface, workingCount: active.count)
        }

        let n = live.count
        var sub = n == 0 ? "no open sessions" : "\(n) session\(n == 1 ? "" : "s") open"
        if doneToday > 0 { sub += " · \(doneToday) done today" }
        else if let f = lastFinishedAt { sub += " · last reply \(Fmt.ago(now.timeIntervalSince(f)))" }
        let hour = Calendar.current.component(.hour, from: now)
        let sleepy = now.timeIntervalSince(lastActivity) > 20 * 60 || (1...5).contains(hour)
        let latest = live.max(by: { $0.statusUpdatedAt < $1.statusUpdatedAt })
        return Summary(kind: .idle,
                       title: n == 0 ? "Agy is resting" : (sleepy ? "Agy is napping" : "Ready when you are"),
                       subtitle: sub,
                       focusPid: latest?.pid,
                       focusSurface: latest?.surface ?? "cli",
                       sleepy: sleepy)
    }
}

extension ISO8601DateFormatter {
    static let agyISO: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    static let agyISOFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
