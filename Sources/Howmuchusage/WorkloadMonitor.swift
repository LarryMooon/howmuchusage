import Darwin
import Foundation
import UsageCore

/// Looks at the whole Mac's load every few seconds.
@MainActor
final class WorkloadMonitor {
    private static let host = mach_host_self()
    private var workload = Workload()
    private var last: (ticks: host_cpu_load_info, at: Date)?

    /// `-HMUBusy YES` pretends, for a check.
    private let pretended = UserDefaults.standard.bool(forKey: "HMUBusy")

    /// Whether to go easy now.
    func look() -> Bool {
        guard !pretended else { return true }
        guard let ticks = Self.ticks() else { return false }
        let now = Date()
        defer { last = (ticks, now) }
        guard let last else { return workload.isBusy }
        // The counters wrap around.
        let (a, b) = (last.ticks.cpu_ticks, ticks.cpu_ticks)
        let busy = Double(b.0 &- a.0) + Double(b.1 &- a.1) + Double(b.3 &- a.3), idle = Double(b.2 &- a.2)
        let process = ProcessInfo.processInfo
        let hot = process.thermalState == .serious || process.thermalState == .critical
        // After a sleep one long gap says nothing about now.
        workload.note(load: busy + idle > 0 ? busy / (busy + idle) : 0, strained: hot || process.isLowPowerModeEnabled, over: min(10, now.timeIntervalSince(last.at)))
        return workload.isBusy
    }

    func forget() { workload = Workload(); last = nil }

    /// User, system, idle and nice, summed over all cores since the start.
    private static func ticks() -> host_cpu_load_info? {
        var info = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) }
        }
        return result == KERN_SUCCESS ? info : nil
    }
}
