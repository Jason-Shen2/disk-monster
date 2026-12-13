import CoreAudio
import CoreMediaIO
import CoreWLAN
import Foundation
import IOKit
import IOKit.ps

func registryProperties(_ service: io_registry_entry_t) -> [String: Any] {
    var properties: Unmanaged<CFMutableDictionary>?
    guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS else {
        return [:]
    }
    return properties?.takeRetainedValue() as? [String: Any] ?? [:]
}

struct BatteryHardware {
    var cycles: Int?
    var health: Int?
    var adapterWatts: Int?
    var batteryWatts: Double?

    static func read() -> Self {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return Self() }
        defer { IOObjectRelease(service) }
        let props = registryProperties(service)
        let pack = props["BatteryData"] as? [String: Any] ?? [:]
        let capacity = props["AppleRawMaxCapacity"] as? Double ?? pack["AppleRawMaxCapacity"] as? Double
        let design = props["DesignCapacity"] as? Double ?? pack["DesignCapacity"] as? Double
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        let voltage = props["Voltage"] as? Double
        let current = (props["InstantAmperage"] as? NSNumber)?.int32Value
        let health: Int? = {
            guard let capacity, let design, capacity > 0, design > 0 else { return nil }
            let percent = capacity / design * 100
            guard (1...150).contains(percent) else { return nil }
            return Int(percent.rounded())
        }()
        let flow: Double? = {
            guard let voltage, let current, (1000...30000).contains(voltage), (-50000...50000).contains(current)
            else { return nil }
            return voltage * Double(current) / 1_000_000
        }()
        let rated = adapter?["Watts"] as? Int
        return Self(
            cycles: props["CycleCount"] as? Int, health: health,
            adapterWatts: rated.flatMap { $0 > 0 ? $0 : nil }, batteryWatts: flow)
    }
}

struct StorageIO {
    var read: UInt64
    var written: UInt64

    static func sample() -> [UInt64: StorageIO] {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator)
                == KERN_SUCCESS
        else { return [:] }
        defer { IOObjectRelease(iterator) }
        var result = [UInt64: StorageIO]()
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS,
                let stats = IORegistryEntryCreateCFProperty(
                    service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                    as? [String: Any],
                let read = stats["Bytes (Read)"] as? UInt64,
                let written = stats["Bytes (Write)"] as? UInt64
            else { continue }
            result[id] = Self(read: read, written: written)
        }
        return result
    }

    static func rate(old: [UInt64: Self], new: [UInt64: Self], seconds: Double) -> (Double, Double)? {
        guard seconds > 0 else { return nil }
        var matches = 0
        var read = 0.0
        var written = 0.0
        for (id, current) in new {
            guard let earlier = old[id], current.read >= earlier.read, current.written >= earlier.written else {
                continue
            }
            matches += 1
            read += Double(current.read - earlier.read) / seconds
            written += Double(current.written - earlier.written) / seconds
        }
        return matches == 0 ? nil : (read, written)
    }
}

enum SensorActivity: Equatable {
    case inUse, idle, unknown

    static func camera() -> Self {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var address = CMIOObjectPropertyAddress(
            mSelector: UInt32(kCMIOHardwarePropertyDevices), mScope: UInt32(kCMIOObjectPropertyScopeGlobal),
            mElement: UInt32(kCMIOObjectPropertyElementMain))
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return .unknown }
        var cameras = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var received: UInt32 = 0
        guard !cameras.isEmpty else { return .idle }
        let success = cameras.withUnsafeMutableBytes {
            CMIOObjectGetPropertyData(system, &address, 0, nil, size, &received, $0.baseAddress!)
        }
        guard success == noErr else { return .unknown }
        address.mSelector = UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var observed = false
        for camera in cameras where camera != 0 {
            var running: UInt32 = 0
            if CMIOObjectGetPropertyData(camera, &address, 0, nil, 4, &received, &running) == noErr {
                if running != 0 { return .inUse }
                observed = true
            }
        }
        return observed ? .idle : .unknown
    }

    static func microphone() -> Self {
        // Use input activity, not duplex device playback, to light the microphone indicator.
        guard #available(macOS 14.2, *) else { return .unknown }
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return .unknown }
        var processes = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !processes.isEmpty else { return .idle }
        let status = processes.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { return .unknown }
        address.mSelector = kAudioProcessPropertyIsRunningInput
        var unknown = false
        for process in processes where process != 0 {
            var running: UInt32 = 0
            size = 4
            if AudioObjectGetPropertyData(process, &address, 0, nil, &size, &running) == noErr {
                if running != 0 { return .inUse }
            } else {
                unknown = true
            }
        }
        return unknown ? .unknown : .idle
    }
}

struct HardwareSnapshot {
    let power: BatteryHardware
    let disks: [UInt64: StorageIO]
    let cores: [DMCoreTicks]
    let pressure: Int32
    let camera: SensorActivity
    let audio: SensorActivity
    let interface: String
    let sensors: ThermalSensors

    static func read() -> Self {
        var ticks = [DMCoreTicks](repeating: DMCoreTicks(), count: 256)
        let count = ticks.withUnsafeMutableBufferPointer { dm_core_ticks($0.baseAddress, Int32($0.count)) }
        let wlan = CWWiFiClient.shared().interface()
        return Self(
            power: BatteryHardware.read(), disks: StorageIO.sample(), cores: Array(ticks.prefix(Int(count))),
            pressure: dm_memory_pressure(), camera: SensorActivity.camera(), audio: SensorActivity.microphone(),
            interface: (wlan?.powerOn() == true && (wlan?.transmitRate() ?? 0) > 0) ? "Wi-Fi" : "接口合计",
            sensors: ThermalSensors.read())
    }
}

struct ThermalSensors {
    var cpu: Double?
    var gpu: Double?
    var gpuWatts: Double?
    var fans: [Double] = []
    var fanMax: Double?
    var fanModes: [Double] = []
    var temperatures: [String: Double] = [:]

    static func read() -> Self {
        guard let smc = SMCConnection() else { return Self() }
        let cpu = smc.temperatureReadings(cpu: true)
        let gpu = smc.temperatureReadings(cpu: false)
        let read: (String) -> Double? = smc.read
        let count = Int(min(8, max(0, read("FNum") ?? 2)))
        let fans = (0..<count).compactMap { read("F\($0)Ac") }.filter { (0...20_000).contains($0) }
        let maximum = (0..<count).compactMap { read("F\($0)Mx") }.filter { (100...20_000).contains($0) }.max()
        let power = read("PG0R").flatMap { (0...200).contains($0) ? $0 : nil }
        let modes = (0..<count).compactMap { read("F\($0)Md") ?? read("F\($0)md") }
        return Self(
            cpu: cpu.values.max(), gpu: gpu.values.max(), gpuWatts: power, fans: fans, fanMax: maximum,
            fanModes: modes, temperatures: cpu.merging(gpu, uniquingKeysWith: max))
    }
}
