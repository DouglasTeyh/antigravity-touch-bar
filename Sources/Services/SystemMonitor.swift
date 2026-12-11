import AppKit
import CoreWLAN
import Darwin
import IOKit.ps

// MARK: - CPU / memory / battery

final class SystemMonitor {
    private(set) var cpu: Double = 0
    private(set) var memory: Double = 0
    private(set) var battery: Int?
    private(set) var charging = false
    private(set) var onAC = true
    private(set) var minutesLeft: Int?
    private(set) var cpuHistory = [Double](repeating: 0, count: 60)
    private var prevTicks: [UInt32]?

    func sample() {
        if Clock.isDemo { return }
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let t = [load.cpu_ticks.0, load.cpu_ticks.1, load.cpu_ticks.2, load.cpu_ticks.3]
            if let p = prevTicks {
                let d = (0..<4).map { Double(t[$0] &- p[$0]) }
                let total = d.reduce(0, +)
                if total > 0 { cpu = (total - d[Int(CPU_STATE_IDLE)]) / total }
            }
            prevTicks = t
            cpuHistory.removeFirst()
            cpuHistory.append(cpu)
        }

        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr2 = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
            }
        }
        if kr2 == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
            let used = (app + Double(vm.wire_count) + Double(vm.compressor_page_count)) * page
            memory = min(1, max(0, used / Double(ProcessInfo.processInfo.physicalMemory)))
        }

        if let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else { continue }
                if let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 {
                    battery = cur * 100 / max
                }
                charging = d[kIOPSIsChargingKey] as? Bool ?? false
                onAC = (d[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
                if let m = d[key] as? Int, m > 0 { minutesLeft = m } else { minutesLeft = nil }
            }
        }
    }

    func demo(_ t: Double) {
        cpu = 0.32 + 0.18 * sin(t * 1.3) + 0.08 * sin(t * 4.1)
        memory = 0.64 + 0.03 * sin(t * 0.7)
        battery = 82; charging = true; onAC = true; minutesLeft = 47
        if let b = Demo.battery { battery = b.pct; charging = b.charging; onAC = b.onAC; minutesLeft = b.charging ? 52 : 38 }
        cpuHistory = (0..<60).map { i in let x = t - Double(59 - i) * 0.25; return 0.32 + 0.18 * sin(x * 1.3) + 0.08 * sin(x * 4.1) }
    }

    static var uptime: TimeInterval {
        var tv = timeval()
        var size = MemoryLayout<timeval>.stride
        var mib: [Int32] = [CTL_KERN, KERN_BOOTTIME]
        guard sysctl(&mib, 2, &tv, &size, nil, 0) == 0 else { return 0 }
        return Date().timeIntervalSince1970 - Double(tv.tv_sec)
    }

    static var disk: (Int64, Int64) {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys)
        return (v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeTotalCapacity ?? 0))
    }

    static var wifiRSSI: Int? {
        guard let i = CWWiFiClient.shared().interface(), i.powerOn() else { return nil }
        let r = i.rssiValue()
        return r == 0 ? nil : r
    }
}

/// Bytes/sec in and out across all real network interfaces.
final class NetworkMonitor {
    private(set) var down: Double = 0
    private(set) var up: Double = 0
    private(set) var downHistory = [Double](repeating: 0, count: 30)
    private var prevCounters: [String: (UInt32, UInt32)] = [:]
    private var prevTime = 0.0

    func sample() {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let first = ifap else { return }
        defer { freeifaddrs(ifap) }
        var inB: Double = 0, outB: Double = 0
        var counters: [String: (UInt32, UInt32)] = [:]
        var p: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = p {
            let f = cur.pointee
            let name = String(cString: f.ifa_name)
            if let addr = f.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK), name.hasPrefix("en") || name.hasPrefix("pdp_ip"),
               (f.ifa_flags & UInt32(IFF_LOOPBACK)) == 0, let data = f.ifa_data {
                let d = data.assumingMemoryBound(to: if_data.self).pointee
                counters[name] = (d.ifi_ibytes, d.ifi_obytes)
                if let (pi, po) = prevCounters[name] {
                    func delta(_ c: UInt32, _ p: UInt32) -> Double {
                        if c >= p { return Double(c - p) }
                        return p > 3_000_000_000 ? Double(c) + Double(UInt32.max - p) + 1 : 0
                    }
                    inB += delta(d.ifi_ibytes, pi); outB += delta(d.ifi_obytes, po)
                }
            }
            p = f.ifa_next
        }
        let now = Date().timeIntervalSince1970
        if prevTime > 0, now > prevTime {
            down = inB / (now - prevTime)
            up = outB / (now - prevTime)
            downHistory.removeFirst()
            downHistory.append(down)
        }
        prevCounters = counters
        prevTime = now
    }

    func demo(_ t: Double) {
        down = 2_400_000 + 900_000 * sin(t * 2)
        up = 180_000 + 60_000 * sin(t * 3)
    }

    static func rate(_ bps: Double) -> String {
        switch bps {
        case ..<1_000: return "\(Int(bps)) B/s"
        case ..<1_000_000: return String(format: "%.0f KB/s", bps / 1_000)
        default: return String(format: "%.1f MB/s", bps / 1_000_000)
        }
    }
}
