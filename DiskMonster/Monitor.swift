import IOKit
import IOKit.ps
import Metal
import SwiftUI

struct AppUsage: Identifiable {
    let id: pid_t
    let start: UInt64
    let name: String
    let app: NSRunningApplication?
    let cpu: Double
    let memory: Int64
    let threads: Int32
    let energyWatts: Double?
    let bytesRead: UInt64?
    let bytesWritten: UInt64?
}

private struct ProcessSample {
    let pid: pid_t
    let name: String
    let task: DMTask
    let metrics: DMProcessMetrics

    static func read() -> [Self] {
        let count = max(256, Int(dm_pids(nil, 0)) + 128)
        var pids = [pid_t](repeating: 0, count: count)
        let filled = pids.withUnsafeMutableBufferPointer { dm_pids($0.baseAddress, Int32($0.count)) }
        var name = [CChar](repeating: 0, count: 1024)
        return pids.prefix(max(0, Int(filled))).compactMap { pid in
            guard pid > 0 else { return nil }
            let task = dm_task(pid)
            guard task.threads > 0,
                name.withUnsafeMutableBufferPointer({ dm_name(pid, $0.baseAddress, Int32($0.count)) }) > 0
            else { return nil }
            return Self(pid: pid, name: String(cString: name), task: task, metrics: dm_process_metrics(pid))
        }
    }
}

struct Power {
    var percent: Int?
    var source = "外接电源"
    var accessories: [AccessoryBattery] = []
    init() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef]
        else { return }
        for item in list {
            if let info = IOPSGetPowerSourceDescription(snapshot, item)?.takeUnretainedValue() as? [String: Any],
                let current = info[kIOPSCurrentCapacityKey] as? Int,
                let full = info[kIOPSMaxCapacityKey] as? Int, full > 0
            {
                let level = min(100, max(0, current * 100 / full))
                if let type = info[kIOPSTypeKey] as? String, type != kIOPSInternalBatteryType {
                    if let name = info[kIOPSNameKey] as? String {
                        accessories.append(AccessoryBattery(name: name, percent: level))
                    }
                    continue
                }
                percent = level
                source =
                    info[kIOPSIsChargingKey] as? Bool == true
                    ? "正在充电" : info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue ? "电源供电" : "电池供电"
            }
        }
    }
}
struct AccessoryBattery: Hashable {
    let name: String
    let percent: Int
}
func gpuSample() -> Double? {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard service != 0 else { return nil }
    defer { IOObjectRelease(service) }
    let info =
        IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? [String: Any]
    return info?["Device Utilization %"] as? Double
}

@MainActor final class Monitor: ObservableObject {
    let fanControl = FanController()
    @Published var cpu = 0.0
    @Published var gpu: Double?
    @Published var memory = 0.0
    @Published var pins = Set<ProcessKey>()
    @Published private(set) var quiet = Set<ProcessKey>()
    private var quietSince = [ProcessKey: TimeInterval]()
    @Published var usage = [AppUsage]()
    @Published var battery = Power()
    @Published var download = 0.0
    @Published var upload = 0.0
    @Published var capacity: Int64 = 0
    @Published var free: Int64 = 0
    @Published var history = Array(repeating: [Double](), count: 4)
    @Published var awake = false
    @Published var coreLoads: [Double] = []
    @Published var diskRate: (read: Double, written: Double)?
    @Published var pressure: Int32 = 0
    @Published var hardwareBattery = BatteryHardware()
    @Published var sensors = ThermalSensors()
    @Published var camera = SensorActivity.unknown
    @Published var audio = SensorActivity.unknown
    @Published var interface = "接口合计"
    @Published var uploadHistory: [Double] = []
    private var hardwareInFlight = false
    private var hardwarePrevious: (HardwareSnapshot, TimeInterval)?
    @Published private(set) var awakeUntil: Date?
    private var awakeTimer: Timer?
    private var activity: NSObjectProtocol?
    let chip = MTLCreateSystemDefaultDevice()?.name ?? "Mac"
    let ram = ProcessInfo.processInfo.physicalMemory
    private(set) var sample = dm_sample()
    private var previous = [pid_t: ProcessSample]()
    private var processTime: TimeInterval?
    private var sampling = false
    private var last = ProcessInfo.processInfo.systemUptime
    private var timer: Timer?
    private var warmup: Task<Void, Never>?
    @Published var viewers = 0
    init() { Task { await fanControl.refresh() } }
    func watch(_ on: Bool) {
        viewers = max(0, viewers + (on ? 1 : -1))
        if viewers == 0 {
            warmup?.cancel()
            warmup = nil
            timer?.invalidate()
            timer = nil
            previous = [:]
            processTime = nil
            quietSince = [:]
            quiet = []
            hardwarePrevious = nil
        } else if timer == nil {
            if ProcessInfo.processInfo.systemUptime - last > 4 {
                history = Array(repeating: [], count: 4)
                uploadHistory = []
                coreLoads = []
                diskRate = nil
                usage = []
                last = ProcessInfo.processInfo.systemUptime
                sample = dm_sample()
            }
            update()
            warmup = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                self?.update()
            }
            timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            timer?.tolerance = 0.2
            if let timer { RunLoop.main.add(timer, forMode: .common) }
        }
    }
    func toggleAwake() { setAwake(awake ? nil : 30) }

    func setAwake(_ minutes: Int?) {
        awakeTimer?.invalidate()
        awakeTimer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        awakeUntil = nil
        if let minutes {
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: "保持屏幕常亮")
            guard minutes > 0 else {
                awake = true
                return
            }
            awakeUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
            awakeTimer = Timer(timeInterval: TimeInterval(minutes * 60), repeats: false) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.setAwake(nil) }
            }
            if let awakeTimer { RunLoop.main.add(awakeTimer, forMode: .common) }
        }
        awake = activity != nil
    }

    private func sampleHardware() {
        guard !hardwareInFlight else { return }
        hardwareInFlight = true
        Task {
            let fresh = await Task.detached(priority: .utility) { HardwareSnapshot.read() }.value
            hardwareInFlight = false
            guard viewers > 0 else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let (old, time) = hardwarePrevious {
                diskRate = StorageIO.rate(old: old.disks, new: fresh.disks, seconds: now - time)
                coreLoads = zip(old.cores, fresh.cores).map { previous, current in
                    let busy = Double(current.busy &- previous.busy)
                    let idle = Double(current.idle &- previous.idle)
                    return busy / max(1, busy + idle)
                }
            }
            hardwarePrevious = (fresh, now)
            hardwareBattery = fresh.power
            sensors = fresh.sensors
            fanControl.observe(fresh.sensors)
            pressure = fresh.pressure
            camera = fresh.camera
            audio = fresh.audio
            interface = fresh.interface
        }
    }

    func quitApplication(_ row: AppUsage) -> Bool {
        guard row.start != 0,
            row.id != ProcessInfo.processInfo.processIdentifier,
            let application = NSRunningApplication(processIdentifier: row.id),
            application.activationPolicy == .regular, !application.isTerminated,
            dm_process_metrics(row.id).start == row.start
        else { return false }
        return application.terminate()
    }

    func update() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = max(0.001, now - last)
        last = now
        let old = sample
        sample = dm_sample()
        if sample.total > old.total && sample.busy >= old.busy {
            cpu = min(100, Double(sample.busy - old.busy) * 100 / Double(sample.total - old.total))
        }
        gpu = gpuSample()
        memory = Double(sample.used) * 100 / Double(ram)
        download = max(0, Double(sample.received) - Double(old.received)) / elapsed
        upload = max(0, Double(sample.sent) - Double(old.sent)) / elapsed
        battery = Power()
        if let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]) {
            capacity = Int64(values.volumeTotalCapacity ?? 0)
            free = Int64(values.volumeAvailableCapacity ?? 0)
        }
        for (index, value) in [cpu, gpu ?? 0, memory, download].enumerated() {
            history[index].append(value)
            if history[index].count > 40 { history[index].removeFirst() }
        }
        uploadHistory.append(upload)
        if uploadHistory.count > 40 { uploadHistory.removeFirst() }
        sampleHardware()
        sampleProcesses()
    }

    private func sampleProcesses() {
        guard !sampling else { return }
        sampling = true
        Task {
            let readings = await Task.detached(priority: .utility) { ProcessSample.read() }.value
            sampling = false
            guard viewers > 0 else { return }
            let time = ProcessInfo.processInfo.systemUptime
            let elapsed = max(0.001, processTime.map { time - $0 } ?? 0)
            let apps = Dictionary(
                NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
                uniquingKeysWith: { _, last in last })
            usage = readings.map { entry in
                let old = previous[entry.pid].flatMap { earlier in
                    earlier.metrics.start == entry.metrics.start && earlier.name == entry.name ? earlier : nil
                }
                let cpu = old.map { max(0, entry.task.seconds - $0.task.seconds) / elapsed * 100 } ?? 0
                let energy: Double? = old.flatMap { earlier in
                    guard earlier.metrics.energy_available, entry.metrics.energy_available,
                        entry.metrics.energy_nj >= earlier.metrics.energy_nj
                    else { return nil }
                    return Double(entry.metrics.energy_nj - earlier.metrics.energy_nj) / 1e9 / elapsed
                }
                let app = apps[entry.pid]
                return AppUsage(
                    id: entry.pid, start: entry.metrics.start, name: app?.localizedName ?? entry.name,
                    app: app, cpu: cpu, memory: Int64(clamping: entry.task.memory),
                    threads: entry.task.threads, energyWatts: energy,
                    bytesRead: entry.metrics.measured ? entry.metrics.disk_read : nil,
                    bytesWritten: entry.metrics.measured ? entry.metrics.disk_write : nil)
            }
            var inactive = [ProcessKey: TimeInterval]()
            for row in usage where row.memory >= 100_000_000 && row.cpu < 0.5 && row.start > 0 {
                guard let app = row.app, app.activationPolicy == .regular, app.isHidden,
                    row.id != getpid(), let before = previous[row.id], before.metrics.start == row.start,
                    row.bytesRead == before.metrics.disk_read, row.bytesWritten == before.metrics.disk_write,
                    elapsed <= 5
                else { continue }
                let key = ProcessKey(row)
                inactive[key] = quietSince[key] ?? time
            }
            quietSince = inactive
            quiet = Set(inactive.compactMap { time - $0.value >= 60 ? $0.key : nil })
            if !pins.isEmpty { pins.formIntersection(usage.map(ProcessKey.init)) }
            previous = Dictionary(readings.map { ($0.pid, $0) }, uniquingKeysWith: { _, last in last })
            processTime = time
        }
    }
    var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "正常"
        case .fair: return "略热"
        case .serious: return "较热"
        case .critical: return "过热"
        @unknown default: return "未知"
        }
    }
    var score: Int {
        let heat = [0, 8, 25, 45][min(3, ProcessInfo.processInfo.thermalState.rawValue)]
        return max(
            0,
            100 - heat - Int(max(0, cpu - 65) * 0.5) - Int(max(0, memory - 78))
                - Int(max(0, 10 - Double(free) * 100 / Double(max(1, capacity)))))
    }
    var uptime: String {
        let minutes = Int(ProcessInfo.processInfo.systemUptime / 60)
        return "\(minutes/60) 小时 \(minutes%60) 分钟"
    }
}
