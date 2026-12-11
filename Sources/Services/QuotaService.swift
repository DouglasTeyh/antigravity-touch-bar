import Foundation

/// Fetches exact 5-hour and weekly quota percentages from `agy usage --json`
/// for both Gemini Models and Claude & GPT Models, caching results on disk.
final class QuotaService {
    struct Bucket: Codable {
        var id: String            // e.g. "gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"
        var window: String        // "5h" | "weekly"
        var usedPct: Double       // 0...100
        var remainingPct: Double  // 0...100
        var resetAt: Date?
    }

    struct GroupQuota: Codable {
        var name: String          // "Gemini Models" | "Claude and GPT models"
        var fiveHour: Bucket?
        var weekly: Bucket?
    }

    struct Snapshot: Codable {
        var ready = false
        var gemini: GroupQuota?
        var thirdParty: GroupQuota?
        var updatedAt: Date?
        var error: String?
    }

    private var realSnapshot = Snapshot()
    var snapshot: Snapshot { Clock.isDemo ? Self.demoSnapshot : realSnapshot }
    var onUpdate: (() -> Void)?

    static let demoSnapshot: Snapshot = {
        let now = Date()
        let gem = GroupQuota(
            name: "Gemini Models",
            fiveHour: Bucket(id: "gemini-5h", window: "5h", usedPct: 14, remainingPct: 86, resetAt: now.addingTimeInterval(3 * 3600 + 1800)),
            weekly: Bucket(id: "gemini-weekly", window: "weekly", usedPct: 24, remainingPct: 76, resetAt: now.addingTimeInterval(2 * 86_400 + 7200))
        )
        let tp = GroupQuota(
            name: "Claude and GPT models",
            fiveHour: Bucket(id: "3p-5h", window: "5h", usedPct: 48, remainingPct: 52, resetAt: now.addingTimeInterval(2 * 3600 + 900)),
            weekly: Bucket(id: "3p-weekly", window: "weekly", usedPct: 62, remainingPct: 38, resetAt: now.addingTimeInterval(4 * 86_400))
        )
        return Snapshot(ready: true, gemini: gem, thirdParty: tp, updatedAt: now, error: nil)
    }()

    private let queue = DispatchQueue(label: "antigravitybar.quota", qos: .utility)
    private var running = false
    private(set) var refreshing = false
    private let cacheURL: URL
    private let iso = ISO8601DateFormatter()

    init() {
        cacheURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".antigravitybar/quota-cache.json")
        if let data = try? Data(contentsOf: cacheURL),
           let cached = try? JSONDecoder().decode(Snapshot.self, from: data) {
            realSnapshot = cached
        }
    }

    static func findAgyBinary() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            home + "/.local/bin/agy",
            home + "/.gemini/antigravity-cli/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func refresh(then done: (() -> Void)? = nil) {
        guard !Clock.isDemo else { done?(); return }
        guard !running else { return }
        running = true
        refreshing = true
        queue.async { [self] in
            defer {
                DispatchQueue.main.async {
                    self.running = false
                    self.refreshing = false
                    self.onUpdate?()
                    done?()
                }
            }
            guard let bin = Self.findAgyBinary() else {
                DispatchQueue.main.async { self.realSnapshot.error = "agy binary not found" }
                return
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = ["usage", "--json"]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
            } catch {
                DispatchQueue.main.async { self.realSnapshot.error = error.localizedDescription }
                return
            }
            let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + 25, execute: killer)
            let data = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            killer.cancel()

            guard p.terminationStatus == 0, let parsed = parse(data) else {
                DispatchQueue.main.async { self.realSnapshot.error = "agy usage failed" }
                return
            }
            save(parsed)
            DispatchQueue.main.async { self.realSnapshot = parsed }
        }
    }

    private func parse(_ data: Data) -> Snapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cmd = root["command"] as? [String: Any],
              let d = cmd["data"] as? [String: Any],
              let groups = d["groups"] as? [[String: Any]] else { return nil }

        var snap = Snapshot(ready: true, gemini: nil, thirdParty: nil, updatedAt: Date(), error: nil)
        for g in groups {
            let name = g["name"] as? String ?? ""
            let rawBuckets = g["buckets"] as? [[String: Any]] ?? []
            var gq = GroupQuota(name: name, fiveHour: nil, weekly: nil)
            for b in rawBuckets {
                let id = b["id"] as? String ?? ""
                let win = b["window"] as? String ?? ""
                let rem = min(1.0, max(0.0, (b["remaining_fraction"] as? NSNumber)?.doubleValue ?? 1.0))
                let reset = (b["reset_time"] as? String).flatMap { iso.date(from: $0) }
                let bucket = Bucket(
                    id: id,
                    window: win,
                    usedPct: (1.0 - rem) * 100.0,
                    remainingPct: rem * 100.0,
                    resetAt: reset
                )
                if win == "5h" || id.hasSuffix("-5h") { gq.fiveHour = bucket }
                else if win == "weekly" || id.hasSuffix("-weekly") { gq.weekly = bucket }
            }
            if name.lowercased().contains("gemini") { snap.gemini = gq }
            else { snap.thirdParty = gq }
        }
        return snap
    }

    private func save(_ snap: Snapshot) {
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }
}
