import CoreWLAN
import SwiftUI
import SystemConfiguration

private struct DetailValue: View {
    let title: String
    let value: String
    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }
    var body: some View {
        HStack {
            Text(title).foregroundStyle(.white.opacity(0.74))
            Spacer(minLength: 10)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}

struct ProcessKey: Hashable {
    let pid: pid_t
    let start: UInt64
    let name: String

    init(_ row: AppUsage) {
        pid = row.id
        start = row.start
        name = row.name
    }

    static func sorted(_ rows: [AppUsage], pins: Set<Self>, cpu: Bool, reverse: Bool) -> [AppUsage] {
        rows.sorted { a, b in
            if !pins.isEmpty {
                let first = pins.contains(Self(a))
                if first != pins.contains(Self(b)) { return first }
            }
            if cpu && a.cpu != b.cpu { return reverse ? a.cpu < b.cpu : a.cpu > b.cpu }
            if !cpu && a.memory != b.memory { return reverse ? a.memory < b.memory : a.memory > b.memory }
            return a.id < b.id
        }
    }

    var path: String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard start > 0, dm_path(pid, &buffer, 4096) > 0, dm_process_metrics(pid).start == start else { return nil }
        return String(cString: buffer)
    }
}

struct ProcessInspector: View {
    let row: AppUsage
    @Binding var pins: Set<ProcessKey>
    @EnvironmentObject private var monitor: Monitor
    @State private var confirm = false
    @State private var message = ""
    @State private var executable: String?
    var body: some View {
        let key = ProcessKey(row)
        let live = monitor.usage.first { $0.id == row.id && ProcessKey($0) == key }
        let value = live ?? row
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    if let icon = value.app?.icon { Image(nsImage: icon).resizable().frame(width: 36, height: 36) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(value.name).font(.headline)
                        Text("PID \(String(value.id)) · \(value.threads) 个线程").foregroundStyle(.white.opacity(0.74))
                    }
                    Spacer()
                    if live != nil && key.start > 0 {
                        Button(pins.contains(key) ? "取消置顶" : "置顶") {
                            if !pins.insert(key).inserted { pins.remove(key) }
                        }
                    }
                }
                if live == nil { Text("进程已结束或无法读取，以下为上次读数。").foregroundStyle(.orange) }
                VStack(spacing: 12) {
                    DetailValue("CPU", value: String(format: "%.1f %%", value.cpu))
                    DetailValue("驻留内存", value: bytes(value.memory))
                    DetailValue(
                        "功耗", value: value.energyWatts.map { String(format: "%.0f mW", $0 * 1000) } ?? "无读数")
                    DetailValue("累计读取", value: value.bytesRead.map { bytes(Int64(clamping: $0)) } ?? "无读数")
                    DetailValue("累计写入", value: value.bytesWritten.map { bytes(Int64(clamping: $0)) } ?? "无读数")
                }.monospacedDigit().padding(14).panel()
                if let path = executable {
                    Text(path).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).foregroundStyle(
                        .white.opacity(0.74))
                    HStack {
                        Button("复制路径") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(path, forType: .string)
                            message = "已复制可执行文件路径"
                        }
                        Button("在访达中显示") { URL(fileURLWithPath: path).reveal() }
                    }
                }
                if let app = live?.app, !app.isTerminated, app.activationPolicy == .regular, key.pid != getpid(),
                    key.start != 0
                {
                    HStack {
                        Button("切换到应用") { app.activate() }
                        Button("退出应用…") { confirm = true }
                    }
                    if confirm {
                        Text("请先保存文稿。确认向“\(row.name)”发送正常退出请求？")
                        HStack {
                            Button("取消") { confirm = false }
                            Button("确认退出", role: .destructive) {
                                confirm = false
                                message = monitor.quitApplication(row) ? "已发送退出请求" : "无法退出，进程可能已变化"
                            }
                        }
                    }
                }
                if !message.isEmpty { Text(message).foregroundStyle(.mint) }
            }.padding(15).buttonStyle(.bordered).font(.system(size: 12))
        }.task { executable = key.path }
    }
}

struct ReadingDetail: View {
    let instrument: Instrument
    let history: TrafficStore
    unowned let controller: StatusBarController
    @EnvironmentObject private var monitor: Monitor
    var body: some View {
        let m = monitor.metrics[instrument.id]
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(m.value).font(.system(size: 32, weight: .semibold, design: .rounded))
                        Text(m.unit)
                        Spacer()
                        Text(m.badge ?? "").foregroundStyle(m.color)
                    }.monospacedDigit()
                    if !m.history.isEmpty {
                        Spark(
                            data: m.history, color: m.color, network: instrument == .network,
                            other: m.secondaryHistory
                        )
                        .frame(height: 64)
                        Text("最近 \(Int(Double(m.history.count)*1.5)) 秒").font(.caption).foregroundStyle(
                            .white.opacity(0.74))
                    }
                    Text(m.note).foregroundStyle(.white.opacity(0.74))
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).panel()
                switch instrument {
                case .cpu:
                    DetailValue("芯片", value: monitor.chip)
                    DetailValue("系统热状态", value: monitor.thermal)
                    ForEach(monitor.coreLoads.indices, id: \.self) { index in
                        let load = monitor.coreLoads[index]
                        HStack {
                            Text("核心 \(index+1)").frame(width: 58, alignment: .leading)
                            ProgressView(value: load).tint(m.color)
                            Text("\(Int(load*100))%").frame(width: 42, alignment: .trailing)
                        }
                    }
                case .gpu:
                    DetailValue("图形处理器", value: monitor.chip)
                    DetailValue(
                        "GPU 功耗", value: monitor.sensors.gpuWatts.map { String(format: "%.2f W", $0) } ?? "系统未提供")
                    DetailValue("系统热状态", value: monitor.thermal)
                case .memory:
                    DetailValue("物理内存", value: gib(monitor.ram))
                    DetailValue("正在使用", value: gib(monitor.sample.used))
                    DetailValue("交换空间", value: gib(monitor.sample.swap))
                    Text("内存压力来自系统读数。交换空间表示 macOS 当前使用的磁盘交换量。").foregroundStyle(.white.opacity(0.74))
                case .fan:
                    ForEach(monitor.sensors.fans.indices, id: \.self) { index in
                        DetailValue("风扇 \(index+1)", value: "\(Int(monitor.sensors.fans[index])) RPM")
                    }
                    if monitor.fanControl.supported {
                        FanModePicker(controller: monitor.fanControl)
                        FanStatusText(controller: monitor.fanControl)
                        Text("降温在 66 °C 时加速，低于 58 °C 时恢复。强冷使用设备最高转速。每次最多 15 分钟。").foregroundStyle(
                            .white.opacity(0.74))
                    }
                case .battery:
                    DetailValue("供电状态", value: monitor.battery.source)
                    DetailValue(
                        "电池充放电",
                        value: monitor.hardwareBattery.batteryWatts.map { String(format: "%+.2f W", $0) } ?? "无读数")
                    DetailValue("适配器额定功率", value: monitor.hardwareBattery.adapterWatts.map { "\($0) W" } ?? "无读数")
                    Divider()
                    Text("配件").font(.headline)
                    ForEach(Array(monitor.battery.accessories.enumerated()), id: \.offset) { _, item in
                        HStack {
                            AccessoryGauge(battery: item)
                            Text(item.name)
                            Spacer()
                            Text("\(item.percent)%")
                        }
                    }
                    if monitor.battery.accessories.isEmpty {
                        Text("macOS 暂未报告配件电量。").foregroundStyle(.white.opacity(0.74))
                    }
                case .storage: StorageDetail(controller: controller)
                case .network: TrafficDetail(store: history, controller: controller)
                }
                if [.cpu, .gpu, .fan].contains(instrument) {
                    Divider()
                    ForEach(monitor.sensors.temperatures.keys.sorted(), id: \.self) { name in
                        if let value = monitor.sensors.temperatures[name],
                            instrument == .fan || name.hasPrefix(instrument.name)
                        {
                            DetailValue(name, value: String(format: "%.1f °C", value))
                        }
                    }
                    if !monitor.sensors.temperatures.keys.contains(where: {
                        instrument == .fan || $0.hasPrefix(instrument.name)
                    }) {
                        Text("设备未提供温度读数")
                    }
                }
            }.font(.system(size: 12)).padding(14).buttonStyle(.bordered)
        }
    }

    private func gib(_ bytes: UInt64) -> String { String(format: "%.2f GiB", Double(bytes) / 1_073_741_824) }
}

private struct StorageDetail: View {
    unowned let controller: StatusBarController
    @State private var volumes = [MountedVolume]()
    @State private var pending: MountedVolume?
    @State private var working = false
    @State private var message = ""
    var body: some View {
        HStack {
            Text("已挂载宗卷").font(.headline)
            Spacer()
            Button("刷新") { Task { await refresh() } }
            Button("打开磁盘分析") { controller.show(.disk) }
        }
        ForEach(volumes) { volume in
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(volume.name).fontWeight(.medium)
                    Text(volume.total > 0 ? "可用 " + bytes(volume.available) + " / " + bytes(volume.total) : "容量未知")
                        .foregroundStyle(.white.opacity(0.74))
                }
                Spacer()
                if volume.canEject {
                    Button("弹出") { pending = volume }.disabled(working)
                }
            }.padding(10).panel()
        }
        if let pending {
            Text("弹出“\(pending.name)”及同一设备的宗卷？请先保存文件。")
            HStack {
                Button("取消") { self.pending = nil }
                Button("确认弹出") { eject(pending) }
            }.disabled(working)
        }
        if !message.isEmpty { Text(message).foregroundStyle(.white.opacity(0.74)) }
        Color.clear.frame(height: 1).task { await refresh() }
    }
    private func refresh() async {
        volumes = await Task.detached(priority: .utility) { MountedVolume.read() }.value
    }
    private func eject(_ volume: MountedVolume) {
        working = true
        Task {
            await refresh()
            if let current = volumes.first(where: {
                $0.id == volume.id && $0.identity == volume.identity && $0.canEject
            }) {
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: current.url)
                    message = "已弹出 " + current.name
                } catch { message = error.localizedDescription }
            } else {
                message = "设备已变化，请重新选择。"
            }
            pending = nil
            working = false
            await refresh()
        }
    }
}

private struct TrafficDetail: View {
    let store: TrafficStore
    unowned let controller: StatusBarController
    @AppStorage("trafficHistory") private var record = false
    @State private var hours = 0
    @State private var rows = [TrafficTotal]()
    @State private var hint = "正在读取流量…"
    @State private var connection = [String]()
    @State private var confirm = false
    var body: some View {
        ForEach(connection, id: \.self) { Text($0).textSelection(.enabled).foregroundStyle(.white.opacity(0.74)) }
        HStack {
            Text("分应用流量").font(.headline)
            Spacer()
            Button("网络测速") { controller.show(.status, utility: .network) }
        }.task { connection = await Task.detached(priority: .utility) { Self.networkInfo() }.value }
        Picker("范围", selection: $hours) {
            Text("实时").tag(0)
            Text("1 小时").tag(1)
            Text("1 天").tag(24)
            Text("7 天").tag(168)
            Text("30 天").tag(720)
        }.pickerStyle(.segmented).labelsHidden()
            .task(id: hours) { await load(hours) }
        HStack {
            Text("进程名")
            Spacer()
            Text("↓ 下载").frame(width: 93, alignment: .trailing).foregroundStyle(.cyan)
            Text("↑ 上传").frame(width: 93, alignment: .trailing).foregroundStyle(.mint)
        }
        if !hint.isEmpty { Text(hint).foregroundStyle(.white.opacity(0.74)) }
        ForEach(rows.prefix(12)) { row in
            HStack {
                Text(row.name).lineLimit(1).help(row.name)
                Spacer(minLength: 2)
                Text(bytes(row.received) + (hours == 0 ? "/s" : "")).frame(width: 93, alignment: .trailing)
                Text(bytes(row.sent) + (hours == 0 ? "/s" : "")).frame(width: 93, alignment: .trailing)
            }.monospacedDigit()
        }
        Divider()
        Toggle("记录最近 30 天流量", isOn: $record)
        Text("按进程名合并，含局域网和本机通信。开启后每分钟采样一次，仅保存在本机。短时进程或休眠期间的流量可能遗漏。").foregroundStyle(.white.opacity(0.74))
        if confirm {
            HStack {
                Button("取消") { confirm = false }
                Button("确认清空历史", role: .destructive) {
                    Task {
                        do {
                            try await store.clear()
                            if hours != 0 {
                                rows = []
                                hint = "已清空记录"
                            }
                        } catch { hint = error.localizedDescription }
                        confirm = false
                    }
                }
            }
        } else {
            Button("清空历史…") { confirm = true }
        }
    }

    private func load(_ range: Int) async {
        rows = []
        hint = "正在读取流量…"
        var previous = [ProcessTraffic]()
        var time = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            do {
                if range == 0 {
                    let current = try await TrafficStore.sample()
                    guard !Task.isCancelled else { return }
                    let now = ProcessInfo.processInfo.systemUptime
                    if !previous.isEmpty {
                        rows = TrafficTotal.grouped(
                            ProcessTraffic.rates(from: previous, to: current, elapsed: now - time))
                        hint = rows.isEmpty ? "本次采样未发现持续传输的进程" : ""
                    }
                    previous = current
                    time = now
                } else {
                    let totals = try await store.totals(hours: range)
                    let error = await store.failure
                    guard !Task.isCancelled else { return }
                    rows = totals
                    hint = error ?? (totals.isEmpty ? (record ? "暂无记录，约一分钟后可查看。" : "尚无记录，可在下方开启。") : "")
                }
            } catch {
                guard !Task.isCancelled else { return }
                hint = error.localizedDescription
                rows = []
                previous = []
            }
            do { try await Task.sleep(for: .seconds(range == 0 ? 2 : 30)) } catch { return }
        }
    }

    nonisolated private static func networkInfo() -> [String] {
        var info = [String]()
        var first: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&first) == 0, let first {
            defer { freeifaddrs(first) }
            for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
                let name = String(cString: entry.pointee.ifa_name)
                guard name.hasPrefix("en"), let address = entry.pointee.ifa_addr,
                    address.pointee.sa_family == AF_INET
                else { continue }
                var host = [CChar](repeating: 0, count: 128)
                if getnameinfo(
                    address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST
                ) == 0 {
                    info.append("\(name) · " + String(cString: host))
                }
            }
        }
        if let wifi = CWWiFiClient.shared().interface(), wifi.powerOn(), wifi.transmitRate() > 0 {
            info.append("Wi-Fi · \(wifi.rssiValue()) dBm · 链路 \(Int(wifi.transmitRate())) Mbps")
        }
        if let config = SCDynamicStoreCopyProxies(nil) as? [String: Any] {
            let types = ["HTTP", "HTTPS", "SOCKS", "ProxyAutoConfig", "ProxyAutoDiscovery"].filter {
                config[$0 + "Enable"] as? Int == 1
            }
            info.append("系统代理 · " + (types.isEmpty ? "未启用" : types.joined(separator: " / ")))
        }
        return info
    }
}
