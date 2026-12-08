import Foundation
import Darwin
import Combine

/// CPU, memory, disk, network and cooling readings. Sampling only runs while the System tab or an idle item needs it.
@MainActor
final class SystemMonitor: ObservableObject {
    @Published private(set) var cpuUsage: Double = 0
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var memoryUsed: UInt64 = 0
    @Published private(set) var diskUsed: Int64 = 0
    @Published private(set) var diskTotal: Int64 = 0
    @Published private(set) var downloadRate: Double = 0
    @Published private(set) var uploadRate: Double = 0
    /// Nil until first read, or if the sensors can't be reached.
    @Published private(set) var cooling: CoolingReading?

    let memoryTotal = ProcessInfo.processInfo.physicalMemory

    private let host = mach_host_self()
    private let sensors = CoolingSensors()
    private var samplingTask: Task<Void, Never>?
    private var previousTicks: (busy: UInt32, idle: UInt32)?
    private var previousBytes: [String: (received: UInt32, sent: UInt32)] = [:]
    private var previousSampleDate: Date?
    private let historyLength = 40

    enum Client {
        case tab
        case idle
    }

    private var clients = Set<Client>()

    func setSampling(_ wanted: Bool, for client: Client) {
        if wanted { clients.insert(client) } else { clients.remove(client) }
        if clients.isEmpty { stop() } else { start() }
    }

    func stopAll() {
        clients = []
        stop()
    }

    private func start() {
        guard samplingTask == nil else { return }
        // Old counters would average over the whole time the tab was closed.
        previousTicks = nil
        previousBytes = [:]
        previousSampleDate = nil
        sampleDisk()

        samplingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.sample()
                // Only the System page shows these, and they are read off the main thread.
                if self.clients.contains(.tab) {
                    let reading = await self.sensors.read()
                    guard !Task.isCancelled else { return }
                    self.cooling = reading
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func stop() {
        samplingTask?.cancel()
        samplingTask = nil
    }

    private func sample() {
        sampleCPU()
        sampleMemory()
        sampleNetwork()
    }

    private func sampleCPU() {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }

        // cpu_ticks order: user, system, idle, nice.
        let busy = info.cpu_ticks.0 &+ info.cpu_ticks.1 &+ info.cpu_ticks.3
        let idle = info.cpu_ticks.2

        if let previousTicks {
            let busyDelta = Double(busy &- previousTicks.busy)
            let total = busyDelta + Double(idle &- previousTicks.idle)
            if total > 0 {
                cpuUsage = busyDelta / total
                cpuHistory = Array((cpuHistory + [cpuUsage]).suffix(historyLength))
            }
        }
        previousTicks = (busy, idle)
    }

    private func sampleMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }

        // Same breakdown Activity Monitor uses: app memory + wired + compressed.
        let appPages = max(Int64(stats.internal_page_count) - Int64(stats.purgeable_count), 0)
        let pages = UInt64(appPages) + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        memoryUsed = pages * UInt64(getpagesize())
    }

    private func sampleDisk() {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage else { return }
        diskTotal = Int64(total)
        diskUsed = Int64(total) - available
    }

    private func sampleNetwork() {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return }
        defer { freeifaddrs(list) }

        var current: [String: (received: UInt32, sent: UInt32)] = [:]
        var cursor = list
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let address = entry.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_LINK),
                  let raw = entry.pointee.ifa_data else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            // Physical interfaces only, so VPN traffic is not counted twice.
            guard name.hasPrefix("en") else { continue }
            let data = raw.assumingMemoryBound(to: if_data.self).pointee
            current[name] = (data.ifi_ibytes, data.ifi_obytes)
        }

        let now = Date()
        if let previousSampleDate {
            let seconds = max(now.timeIntervalSince(previousSampleDate), 0.1)
            var received: UInt64 = 0
            var sent: UInt64 = 0
            for (name, bytes) in current {
                guard let old = previousBytes[name] else { continue }
                // The kernel counters are 32-bit, so subtraction has to wrap.
                received += UInt64(bytes.received &- old.received)
                sent += UInt64(bytes.sent &- old.sent)
            }
            downloadRate = Double(received) / seconds
            uploadRate = Double(sent) / seconds
        }
        previousBytes = current
        previousSampleDate = now
    }
}
