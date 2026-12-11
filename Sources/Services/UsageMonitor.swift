import Foundation

/// Tallies Antigravity token & prompt usage across CLI, Desktop App, and IDE transcripts
/// in ~/.gemini/{antigravity-cli,antigravity,antigravity-ide}/brain/**/transcript.jsonl.
/// Reads incrementally (remembers byte offsets per file) and caches hourly buckets on disk.
final class UsageMonitor {
    struct Bucket: Codable { var tokens: Int64 = 0; var prompts: Int = 0 }

    private struct Cache: Codable {
        var version = 1
        var offsets: [String: UInt64] = [:]
        var hours: [String: Bucket] = [:]       // key = hours since 1970 (UTC)
        var minutes: [String: Int64] = [:]      // key = minutes since 1970 -> total tokens
    }

    struct Window {
        var pct: Double?
        var approx = true
        var tokens: Double = 0
        var reset: Date?
        var active = false
        var seen: Date?
        var source = ""
    }

    struct Snapshot {
        var ready = false
        var today = Bucket()
        var last5h = Bucket()
        var week = Bucket()
        var todayHours = [Int64](repeating: 0, count: 24)
        var last5hHours = [Int64](repeating: 0, count: 5)
        var weekDays = [Int64](repeating: 0, count: 7)
        var five = Window()
        var seven = Window()
    }

    private var realSnapshot = Snapshot()
    var snapshot: Snapshot { Clock.isDemo ? Self.demoSnapshot : realSnapshot }

    static let demoSnapshot: Snapshot = {
        var s = Snapshot()
        s.ready = true
        s.todayHours = [0, 0, 0, 0, 0, 0, 0, 0, 2, 5, 9, 7, 3, 6, 11, 14, 9, 0, 0, 0, 0, 0, 0, 0].map { Int64($0) * 420_000 }
        s.today = Bucket(tokens: s.todayHours.reduce(0, +), prompts: 46)
        s.last5hHours = [6, 11, 14, 9, 4].map { Int64($0) * 420_000 }
        s.last5h = Bucket(tokens: s.last5hHours.reduce(0, +), prompts: 19)
        s.weekDays = [18, 24, 9, 31, 27, 12, 30].map { Int64($0) * 1_000_000 }
        s.week = Bucket(tokens: s.weekDays.reduce(0, +), prompts: 312)
        s.five = Window(pct: 14, approx: false, tokens: 9_000_000, reset: Date().addingTimeInterval(3 * 3600 + 1800), active: true, seen: Date(), source: "agy usage")
        s.seven = Window(pct: 24, approx: false, tokens: 60_000_000, reset: Date().addingTimeInterval(2 * 86_400), active: true, seen: Date(), source: "agy usage")
        return s
    }()
    var onUpdate: (() -> Void)?

    private let queue = DispatchQueue(label: "antigravitybar.usage", qos: .utility)
    private var cache = Cache()
    private var loaded = false
    private var running = false
    private var pending = false
    private var pendingFull = false
    private var waiters: [() -> Void] = []
    private var pendingWaiters: [() -> Void] = []
    private(set) var recounting = false
    private let roots: [URL]
    private let cacheURL: URL
    private let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private let isoPlain = ISO8601DateFormatter()

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        roots = [
            home.appendingPathComponent(".gemini/antigravity-cli/brain"),
            home.appendingPathComponent(".gemini/antigravity/brain"),
            home.appendingPathComponent(".gemini/antigravity-ide/brain"),
        ]
        cacheURL = home.appendingPathComponent(".antigravitybar/usage-cache.json")
    }

    private func parseDate(_ s: String) -> Date? {
        isoPlain.date(from: s) ?? iso.date(from: s)
    }

    func refresh(full: Bool = false, then done: (() -> Void)? = nil) {
        guard !running else {
            pending = true; pendingFull = pendingFull || full
            if let done { pendingWaiters.append(done) }
            return
        }
        if let done { waiters.append(done) }
        running = true
        recounting = full
        queue.async { [self] in
            if !loaded { load(); loaded = true }
            if full { cache = Cache() }
            scan()
            let snap = makeSnapshot()
            save()
            DispatchQueue.main.async {
                self.realSnapshot = snap
                self.running = false
                self.recounting = false
                let w = self.waiters; self.waiters = []
                self.onUpdate?()
                w.forEach { $0() }
                if self.pending {
                    let f = self.pendingFull, pw = self.pendingWaiters
                    self.pending = false; self.pendingFull = false; self.pendingWaiters = []
                    self.refresh(full: f) { pw.forEach { $0() } }
                }
            }
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: cacheURL),
              let c = try? JSONDecoder().decode(Cache.self, from: data), c.version == 1 else { return }
        cache = c
    }

    private func save() {
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: cacheURL, options: .atomic) }
    }

    private func scan() {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-14 * 86_400)
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        var alive = Set<String>()

        for root in roots {
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: []) else { continue }
            for case let url as URL in en where url.lastPathComponent == "transcript.jsonl" {
                guard let rv = try? url.resourceValues(forKeys: Set(keys)),
                      let mod = rv.contentModificationDate, mod > cutoff,
                      let size = rv.fileSize.map(UInt64.init) else { continue }
                let path = url.path
                alive.insert(path)
                var off = cache.offsets[path] ?? 0
                if size < off { off = 0 }
                if size == off { continue }
                cache.offsets[path] = process(url: url, from: off, to: size)
            }
        }
        cache.offsets = cache.offsets.filter { alive.contains($0.key) }
        let minHour = Int(Date().timeIntervalSince1970 / 3600) - 9 * 24
        cache.hours = cache.hours.filter { (Int($0.key) ?? 0) >= minHour }
        let minMinute = Int(Date().timeIntervalSince1970 / 60) - 9 * 1440
        cache.minutes = cache.minutes.filter { (Int($0.key) ?? 0) >= minMinute }
    }

    private func process(url: URL, from start: UInt64, to end: UInt64) -> UInt64 {
        guard let h = try? FileHandle(forReadingFrom: url) else { return start }
        defer { try? h.close() }
        do { try h.seek(toOffset: start) } catch { return start }

        var readPos = start
        var consumed = start
        var carry = Data()
        let chunk = 4 << 20

        while readPos < end {
            let want = Int(min(UInt64(chunk), end - readPos))
            guard let d = try? h.read(upToCount: want), !d.isEmpty else { break }
            readPos += UInt64(d.count)
            carry.append(d)

            var lineStart = 0
            carry.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { return }
                let n = raw.count
                while lineStart < n, let hit = memchr(base + lineStart, 0x0A, n - lineStart) {
                    let nl = base.distance(to: UnsafeRawPointer(hit))
                    if nl > lineStart {
                        autoreleasepool {
                            handle(Data(bytes: base + lineStart, count: nl - lineStart))
                        }
                    }
                    lineStart = nl + 1
                }
            }
            consumed += UInt64(lineStart)
            carry = lineStart < carry.count ? carry.subdata(in: lineStart..<carry.count) : Data()
        }
        return consumed
    }

    private func handle(_ data: Data) {
        guard data.count < 500_000,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = j["type"] as? String,
              let ts = j["created_at"] as? String,
              let date = parseDate(ts) else { return }
        let hourKey = String(Int(date.timeIntervalSince1970 / 3600))
        if type == "PLANNER_RESPONSE" {
            let inp = (j["input_tokens"] as? NSNumber)?.int64Value ?? 0
            let cacheRead = (j["cache_read_tokens"] as? NSNumber)?.int64Value ?? 0
            let out = (j["output_tokens"] as? NSNumber)?.int64Value ?? 0
            let total = inp + cacheRead + out
            if total > 0 {
                cache.hours[hourKey, default: Bucket()].tokens += total
                cache.minutes[String(Int(date.timeIntervalSince1970 / 60)), default: 0] += total
            }
        } else if type == "USER_INPUT" {
            cache.hours[hourKey, default: Bucket()].prompts += 1
        }
    }

    private func makeSnapshot() -> Snapshot {
        var s = Snapshot()
        s.ready = true
        let cal = Calendar.current
        let now = Date()
        let startToday = cal.startOfDay(for: now)
        let nowHour = Int(now.timeIntervalSince1970 / 3600)

        for (k, b) in cache.hours {
            guard let h = Int(k) else { continue }
            let date = Date(timeIntervalSince1970: Double(h) * 3600)
            let dayOffset = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: startToday).day ?? 99
            if dayOffset == 0 {
                s.today.tokens += b.tokens; s.today.prompts += b.prompts
                s.todayHours[cal.component(.hour, from: date)] += b.tokens
            }
            if (0...6).contains(dayOffset) {
                s.week.tokens += b.tokens; s.week.prompts += b.prompts
                s.weekDays[6 - dayOffset] += b.tokens
            }
            let back = nowHour - h
            if (0..<5).contains(back) {
                s.last5h.tokens += b.tokens; s.last5h.prompts += b.prompts
                s.last5hHours[4 - back] += b.tokens
            }
        }
        s.five = Window(pct: nil, approx: true, tokens: Double(s.last5h.tokens), reset: nil, active: s.last5h.tokens > 0, seen: nil, source: "local")
        s.seven = Window(pct: nil, approx: true, tokens: Double(s.week.tokens), reset: nil, active: s.week.tokens > 0, seen: nil, source: "local")
        return s
    }
}
