import AppKit
import Foundation
import IOKit
import SwiftUI

/// Disk Monster uses the AppleSMC interface for these specific sensor and fan keys.
final class SMCConnection {
    struct Key {
        let name: String
        let type: String
        let length: Int
    }

    private let connection: io_connect_t

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var handle: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &handle) == KERN_SUCCESS else { return nil }
        connection = handle
    }

    deinit { IOServiceClose(connection) }

    private func request(_ name: String, command: UInt8, length: Int = 0, value: [UInt8] = []) -> [UInt8]? {
        let keyBytes = Array(name.utf8)
        guard keyBytes.count == 4, (0...32).contains(length), value.count <= 32 else { return nil }
        var input = [UInt8](repeating: 0, count: 80)
        var output = input
        input.replaceSubrange(0..<4, with: keyBytes.reversed())
        input[28] = UInt8(length)
        input[42] = command
        input.replaceSubrange(48..<(48 + value.count), with: value)
        var outputSize = output.count
        let result = input.withUnsafeBytes { source in
            output.withUnsafeMutableBytes { destination in
                IOConnectCallStructMethod(
                    connection, 2, source.baseAddress, source.count, destination.baseAddress, &outputSize)
            }
        }
        guard result == KERN_SUCCESS, outputSize == 80, output[40] == 0 else { return nil }
        return output
    }

    func key(_ name: String) -> Key? {
        guard let info = request(name, command: 9), (1...32).contains(info[28]) else { return nil }
        return Key(
            name: name, type: String(decoding: info[32..<36].reversed(), as: UTF8.self), length: Int(info[28]))
    }

    func read(_ name: String) -> Double? { key(name).flatMap(read) }

    func read(_ key: Key) -> Double? {
        guard let result = request(key.name, command: 5, length: key.length) else { return nil }
        let wide = UInt16(result[48]) << 8 | UInt16(result[49])
        switch (key.type, key.length) {
        case ("flt ", 4):
            let bits = (0..<4).reduce(UInt32(0)) { $0 | (UInt32(result[48 + $1]) << ($1 * 8)) }
            let value = Double(Float(bitPattern: bits))
            return value.isFinite ? value : nil
        case ("fpe2", 2): return Double(wide) / 4
        case ("sp78", 2): return Double(Int16(bitPattern: wide)) / 256
        case ("ui8 ", 1): return Double(result[48])
        default: return nil
        }
    }

    // These two operations are restricted to a fan's control mode and its firmware maximum.
    func setMode(_ manual: Bool, fan: FanRegisters) {
        let mode: UInt8 = manual ? 1 : 0
        _ = request(fan.mode.name, command: 6, length: 1, value: [mode])
    }

    func setMaximum(_ fan: FanRegisters) {
        let value: [UInt8]
        switch fan.target.type {
        case "flt ":
            let bits = Float(fan.maximum).bitPattern.littleEndian
            value = (0..<4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
        case "fpe2":
            let fixed = UInt16((fan.maximum * 4).rounded())
            value = [UInt8(fixed >> 8), UInt8(truncatingIfNeeded: fixed)]
        default: return
        }
        _ = request(fan.target.name, command: 6, length: fan.target.length, value: value)
    }

    func temperatureReadings(cpu: Bool) -> [String: Double] {
        let keys =
            cpu
            ? ["TC0P", "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T"]
            : ["TG0P", "Tg05", "Tg0D", "Tg0L", "Tg0f", "Tg0j"]
        var values: [String: Double] = [:]
        for key in keys {
            if let value = read(key), (5...120).contains(value) {
                values[(cpu ? "CPU · " : "GPU · ") + key] = value
            }
        }
        return values
    }

    func cpuTemperature() -> Double? { temperatureReadings(cpu: true).values.max() }
    func gpuTemperature() -> Double? { temperatureReadings(cpu: false).values.max() }
}

struct FanRegisters {
    let mode: SMCConnection.Key
    let target: SMCConnection.Key
    let maximum: Double

    static func read(_ smc: SMCConnection) -> [Self]? {
        guard let count = smc.read("FNum"), (1...8).contains(count) else { return nil }
        var result: [Self] = []
        for index in 0..<Int(count) {
            guard let mode = smc.key("F\(index)Md") ?? smc.key("F\(index)md"),
                mode.type == "ui8 ", mode.length == 1,
                let target = smc.key("F\(index)Tg"),
                (target.type == "flt " && target.length == 4) || (target.type == "fpe2" && target.length == 2),
                let maximum = smc.read("F\(index)Mx"), (500...15_000).contains(maximum)
            else { return nil }
            result.append(Self(mode: mode, target: target, maximum: maximum))
        }
        return result
    }
}

enum FanProfile: String, CaseIterable, Identifiable {
    case automatic, cooling, maximum
    var id: Self { self }
    var label: String {
        switch self {
        case .automatic: return "自动"
        case .cooling: return "降温"
        case .maximum: return "强冷"
        }
    }

    func shouldBoost(temperature: Double?, boosting: Bool) -> Bool {
        switch self {
        case .automatic: return false
        case .maximum: return true
        case .cooling:
            guard let temperature else { return false }
            return temperature >= (boosting ? 58 : 66)
        }
    }
}

protocol FanHardware {
    func read(_ key: SMCConnection.Key) -> Double?
    func setMode(_ manual: Bool, fan: FanRegisters)
    func setMaximum(_ fan: FanRegisters)
    func cpuTemperature() -> Double?
    func gpuTemperature() -> Double?
}
extension SMCConnection: FanHardware {}

enum FanWorker {
    static let argument = "--disk-monster-fan-session"

    enum Result: Int32 {
        case finished = 0
        case unsupported = 10
        case occupied = 11
        case denied = 12
        case restoreFailed = 13
        case interrupted = 14
    }

    /// A separate process restores firmware control when the app exits, the lease is removed, or the timer expires.
    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count == 4, let profile = FanProfile(rawValue: arguments[0]),
            let pid = Int32(arguments[1]), pid > 1,
            let start = UInt64(arguments[2]), start > 0
        else { return Result.unsupported.rawValue }
        guard geteuid() == 0 else { return Result.denied.rawValue }
        let lease = arguments[3]
        func alive() -> Bool {
            dm_process_metrics(pid).start == start && FileManager.default.fileExists(atPath: lease)
        }
        guard alive(), let smc = SMCConnection(), let fans = FanRegisters.read(smc) else {
            return Result.unsupported.rawValue
        }
        if profile == .automatic {
            return restore(smc: smc, fans: fans, wait: Thread.sleep(forTimeInterval:))
                ? Result.finished.rawValue : Result.restoreFailed.rawValue
        }

        let deadline = ProcessInfo.processInfo.systemUptime + 900
        return manage(
            profile, smc: smc, fans: fans,
            alive: {
                alive() && ProcessInfo.processInfo.systemUptime < deadline
            }, wait: Thread.sleep(forTimeInterval:)
        ).rawValue
    }

    private static func isAutomatic(_ mode: Double?) -> Bool { mode == 0 || mode == 3 }

    static func restore(smc: FanHardware, fans: [FanRegisters], wait: (TimeInterval) -> Void) -> Bool {
        for _ in 0..<4 {
            let pending = fans.filter { !isAutomatic(smc.read($0.mode)) }
            if pending.isEmpty { return true }
            for fan in pending { smc.setMode(false, fan: fan) }
            wait(0.15)
        }
        return fans.allSatisfy { isAutomatic(smc.read($0.mode)) }
    }

    static func manage(
        _ profile: FanProfile, smc: FanHardware, fans: [FanRegisters],
        alive: () -> Bool, wait: (TimeInterval) -> Void
    ) -> Result {
        var owned = Set<Int>()
        var retriedTarget = false
        func release() -> Bool {
            guard restore(smc: smc, fans: owned.sorted().map { fans[$0] }, wait: wait) else { return false }
            owned.removeAll()
            retriedTarget = false
            return true
        }
        func canClaim() -> Bool {
            fans.allSatisfy { isAutomatic(smc.read($0.mode)) }
        }
        func reaches(_ predicate: () -> Bool) -> Bool {
            for _ in 0..<5 {
                if predicate() { return true }
                wait(0.12)
            }
            return predicate()
        }
        func atMaximum(_ fan: FanRegisters) -> Bool {
            smc.read(fan.target).map { abs($0 - fan.maximum) < 10 } ?? false
        }

        guard canClaim() else { return .occupied }
        if profile == .cooling, smc.cpuTemperature() == nil, smc.gpuTemperature() == nil {
            return .unsupported
        }
        var result = Result.finished
        while alive() {
            let temperature =
                profile == .cooling
                ? [smc.cpuTemperature(), smc.gpuTemperature()].compactMap { $0 }.max() : nil
            if profile.shouldBoost(temperature: temperature, boosting: !owned.isEmpty) {
                if owned.isEmpty {
                    guard canClaim() else {
                        result = .occupied
                        break
                    }
                    for index in fans.indices {
                        guard alive() else { break }
                        let fan = fans[index]
                        guard isAutomatic(smc.read(fan.mode)) else {
                            result = .occupied
                            break
                        }
                        // Track the attempt before writing so a delayed mode change can still be rolled back.
                        owned.insert(index)
                        smc.setMode(true, fan: fan)
                        guard reaches({ smc.read(fan.mode) == 1 }) else {
                            result = .denied
                            break
                        }
                        smc.setMaximum(fan)
                        guard reaches({ atMaximum(fan) }) else {
                            result = .denied
                            break
                        }
                    }
                    if result != .finished { break }
                } else if owned.contains(where: {
                    smc.read(fans[$0].mode) != 1 || !atMaximum(fans[$0])
                }) {
                    // A changing target alone does not mean another controller took ownership.
                    guard !retriedTarget else {
                        result = .interrupted
                        break
                    }
                    retriedTarget = true
                    for index in owned.sorted() {
                        let fan = fans[index]
                        guard smc.read(fan.mode) == 1 else {
                            result = .interrupted
                            break
                        }
                        if !atMaximum(fan) {
                            smc.setMaximum(fan)
                            if !reaches({ atMaximum(fan) }) {
                                result = .interrupted
                                break
                            }
                        }
                    }
                    if result != .finished { break }
                }
            } else if !owned.isEmpty, !release() {
                result = .restoreFailed
                break
            }
            wait(0.5)
        }
        return release() ? result : .restoreFailed
    }
}

@MainActor final class FanController: ObservableObject {
    @Published private(set) var profile = FanProfile.automatic
    @Published private(set) var supported = false
    @Published private(set) var unownedManualMode = false
    @Published private(set) var stopping = false
    @Published private(set) var boosting = false
    @Published private(set) var message: String?

    private var lease: URL?
    private var worker: Task<Void, Never>?
    private var sleepObserver: NSObjectProtocol?
    private var quitObserver: NSObjectProtocol?

    init() {
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
    }

    var status: String {
        if let message { return message }
        if stopping { return "正在恢复自动调速" }
        if unownedManualMode { return "检测到手动模式" }
        if !supported { return "风扇控制不可用" }
        switch profile {
        case .automatic: return "系统自动调速"
        case .cooling: return boosting ? "正在降温" : "温控待命 · 达到 66 °C 时加速"
        case .maximum: return boosting ? "全速运行 · 最长 15 分钟" : "正在设置强冷"
        }
    }

    func refresh() async {
        let snapshot = await Task.detached(priority: .utility) { ThermalSensors.read() }.value
        observe(snapshot)
    }

    func observe(_ sensors: ThermalSensors) {
        let available =
            !sensors.fans.isEmpty && sensors.fans.count == sensors.fanModes.count && sensors.fanMax != nil
        let manual = sensors.fanModes.contains(1)
        let outside = worker == nil && manual
        let running = worker != nil && profile != .automatic && available && sensors.fanModes.allSatisfy { $0 == 1 }
        if supported != available { supported = available }
        if unownedManualMode != outside { unownedManualMode = outside }
        if boosting != running { boosting = running }
    }

    func select(_ next: FanProfile) {
        guard supported, !stopping else { return }
        message = nil
        if next == .automatic {
            if worker != nil {
                stop()
            } else if unownedManualMode {
                let alert = NSAlert()
                alert.messageText = "恢复系统自动调速？"
                alert.informativeText = "当前有风扇处于手动模式。恢复自动会结束已有的手动设置，macOS 可能要求管理员授权。"
                alert.addButton(withTitle: "恢复自动")
                alert.addButton(withTitle: "取消")
                if alert.runModal() == .alertFirstButtonReturn { start(.automatic) }
            }
            return
        }
        guard !unownedManualMode, next != profile else { return }
        if let worker {
            stop()
            Task {
                await worker.value
                if !unownedManualMode && message == nil { select(next) }
            }
            return
        }
        start(next)
    }

    private func start(_ next: FanProfile) {
        guard let executable = Bundle.main.executableURL else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        let start = dm_process_metrics(pid).start
        guard start > 0 else {
            message = "无法识别 App 进程"
            return
        }
        let token = FileManager.default.temporaryDirectory.appendingPathComponent("dm-fan-" + UUID().uuidString)
        do { try Data().write(to: token, options: .withoutOverwriting) } catch {
            message = "无法启动风扇会话"
            return
        }

        lease = token
        profile = next
        stopping = next == .automatic
        boosting = false
        let arguments = [FanWorker.argument, next.rawValue, String(pid), String(start), token.path]
        worker = Task {
            let script = """
                on run argv
                    set commandLine to ""
                    repeat with argumentValue in argv
                        set commandLine to commandLine & " " & quoted form of (contents of argumentValue)
                    end repeat
                    with timeout of 1020 seconds
                        return do shell script (commandLine & "; echo $?") with administrator privileges
                    end timeout
                end run
                """
            let authorized = await execute(
                "/usr/bin/osascript", ["-e", script, executable.path] + arguments, timeout: 1050)
            let code = authorized.code == 0 ? (Int32(authorized.output) ?? -1) : -1
            let cancelled = lease == nil
            try? FileManager.default.removeItem(at: token)
            lease = nil
            worker = nil
            profile = .automatic
            boosting = false
            stopping = false
            switch FanWorker.Result(rawValue: code) {
            case .finished: break
            case .unsupported: message = "当前设备或系统未提供所需控制项"
            case .occupied: message = "风扇已进入手动模式，可恢复自动调速"
            case .denied: message = "风扇未确认切换，已交回系统自动调速"
            case .restoreFailed: message = "未能确认恢复自动调速"
            case .interrupted: message = "风扇设置发生变化，已交回系统自动调速"
            case nil: if !cancelled { message = "未完成管理员授权" }
            }
            await refresh()
        }
    }

    private func stop() {
        if let lease {
            try? FileManager.default.removeItem(at: lease)
            self.lease = nil
            stopping = true
        }
    }
}

struct FanModePicker: View {
    @ObservedObject var controller: FanController
    var body: some View {
        Group {
            if controller.unownedManualMode {
                Button("恢复自动") { controller.select(.automatic) }
            } else {
                Picker("风扇模式", selection: Binding(get: { controller.profile }, set: controller.select)) {
                    ForEach(FanProfile.allCases) { profile in
                        Text(profile.label).tag(profile)
                    }
                }.pickerStyle(.segmented).labelsHidden()
            }
        }.controlSize(.small).disabled(!controller.supported || controller.stopping)
    }
}

struct FanMenu: View {
    @EnvironmentObject private var state: Workspace
    @ObservedObject var controller: FanController
    var body: some View {
        Menu {
            if controller.unownedManualMode {
                Button("恢复自动") { controller.select(.automatic) }.disabled(
                    !controller.supported || controller.stopping)
            } else {
                ForEach(FanProfile.allCases) { profile in
                    Button {
                        controller.select(profile)
                    } label: {
                        if controller.profile == profile {
                            Label(profile.label, systemImage: "checkmark")
                        } else {
                            Text(profile.label)
                        }
                    }
                    .disabled(!controller.supported || controller.stopping)
                }
            }
            Divider()
            Button("温度与风扇详情") { state.utility = .thermal }
        } label: {
            Label(
                controller.unownedManualMode ? "风扇 · 手动模式" : "风扇 · " + controller.profile.label, systemImage: "fan")
        }
    }
}
