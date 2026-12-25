import SwiftUI

struct Metric {
    let label: String
    let symbol: String
    let value: String
    let note: String
    let color: Color
    var badge: String? = nil
    var unit = ""
    var history: [Double] = []
    var secondaryHistory: [Double] = []
    var cores: [Double] = []
    var fraction: Double?
}

extension Monitor {
    var metrics: [Metric] {
        let mint = Color(hex: 0x7ad7ba)
        let amber = Color(hex: 0xeab164)
        let blue = Color(hex: 0x7db8ee)
        let violet = Color(hex: 0xc0acf5)
        let ramMeasure = 1_073_741_824.0
        let ramNote = String(
            format: "%.2f / %.0f GiB　交换 %.2f GiB",
            Double(sample.used) / ramMeasure, Double(ram) / ramMeasure, Double(sample.swap) / ramMeasure)
        let pressureLabel = pressure == 4 ? "压力严重" : pressure == 2 ? "压力偏高" : pressure == 1 ? "压力正常" : nil
        var load = [Double](repeating: 0, count: 1)
        let loadText = getloadavg(&load, 1) == 1 ? String(format: "　负载 %.1f", load[0]) : ""
        let disk = splitSize(bytes(free))
        let transfer = splitSize(bytes(Int64(download)))
        let diskNote =
            diskRate.map { "读 " + bytes(Int64($0.read)) + "/s　写 " + bytes(Int64($0.written)) + "/s" }
            ?? "可用空间 · 设备吞吐量"
        let adapter = hardwareBattery.adapterWatts.map { "适配器 \($0) W" }
        let flow = hardwareBattery.batteryWatts.flatMap { value in
            abs(value) >= 0.15 ? String(format: "电池%@ %.1f W", value > 0 ? "充电" : "放电", abs(value)) : nil
        }
        let fanValue = sensors.fans.max()
        let fanLabel = fanValue.map { String(Int($0)) } ?? "—"
        var fanLevel: String?
        if let fanValue, let max = sensors.fanMax, max > 0 {
            fanLevel = "\(min(100, Int(fanValue / max * 100)))% 上限"
        }
        return [
            Metric(
                label: "CPU", symbol: "cpu", value: String(Int(cpu)),
                note: "\(ProcessInfo.processInfo.activeProcessorCount) \(L10n.bi("核", "cores"))" + loadText,
                color: mint, badge: temperature(sensors.cpu), unit: "%", history: history[0], cores: coreLoads),
            Metric(
                label: "GPU", symbol: "display", value: gpu.map { String(Int($0)) } ?? "—",
                note: sensors.gpuWatts.map { String(format: "GPU %.1f W", $0) }
                    ?? (gpu == nil ? L10n.bi("设备未提供读数", "Not reported") : chip),
                color: amber, badge: temperature(sensors.gpu), unit: gpu == nil ? "" : "%",
                history: gpu == nil ? [] : history[1]),
            Metric(
                label: L10n.bi("内存", "Memory"), symbol: "memorychip", value: String(Int(memory)), note: ramNote, color: violet,
                badge: pressureLabel, unit: "%", history: history[2]),
            Metric(
                label: hardwareBattery.cycles.map { L10n.bi("电池 · \($0) 次循环", "Battery · \($0) cycles") } ?? L10n.bi("电池", "Battery"),
                symbol: "battery.75",
                value: battery.percent.map(String.init) ?? L10n.bi("交流电", "AC"),
                note: [flow ?? battery.source, adapter].compactMap { $0 }.joined(separator: "　"),
                color: mint, badge: hardwareBattery.health.map { L10n.bi("容量 \($0)%", "Health \($0)%") },
                unit: battery.percent == nil ? "" : "%",
                fraction: battery.percent.map { Double($0) / 100 }),
            Metric(
                label: L10n.bi("可用空间", "Storage"), symbol: "internaldrive", value: disk.0, note: diskNote, color: blue,
                badge: capacity > 0 ? bytes(capacity) : nil, unit: disk.1,
                fraction: capacity > 0 ? 1 - Double(free) / Double(capacity) : nil),
            Metric(
                label: L10n.bi("网络", "Network"), symbol: "network", value: transfer.0,
                note: L10n.bi("上传 ", "Up ") + bytes(Int64(upload)) + "/s",
                color: blue, badge: interface, unit: transfer.1 + "/s", history: history[3],
                secondaryHistory: uploadHistory),
            Metric(
                label: L10n.bi("散热", "Thermal"), symbol: "fan", value: fanLabel,
                note: L10n.bi("系统热状态　", "Thermal　") + thermal,
                color: amber, badge: fanLevel, unit: fanValue == nil ? "" : "RPM",
                fraction: sensors.fanMax.flatMap { upper in fanValue.map { $0 / upper } }),
        ]
    }

    private func splitSize(_ text: String) -> (String, String) {
        let pieces = text.split(separator: " ", maxSplits: 1)
        return (pieces.first.map(String.init) ?? text, pieces.dropFirst().first.map(String.init) ?? "")
    }

    private func temperature(_ value: Double?) -> String? { value.map { "\(Int($0.rounded())) °C" } }
}

struct Spark: View {
    let data: [Double]
    let color: Color
    let network: Bool
    var other: [Double] = []
    var body: some View {
        Canvas { ctx, size in
            let peak = network ? max((data + other).max() ?? 0, 1) : 100
            func line(_ input: [Double]) -> Path {
                var path = Path()
                var points = Array(input.suffix(40))
                if points.count == 1 { points.append(points[0]) }
                for (index, value) in points.enumerated() {
                    let point = CGPoint(
                        x: size.width * CGFloat(index) / CGFloat(max(1, points.count - 1)),
                        y: (size.height - 2) * (1 - min(1, value / peak)) + 1)
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                return path
            }
            let primary = line(data)
            var fill = primary
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            ctx.fill(
                fill,
                with: .linearGradient(
                    Gradient(colors: [color.opacity(0.28), color.opacity(0.01)]), startPoint: .zero,
                    endPoint: CGPoint(x: 0, y: size.height)))
            if !other.isEmpty { ctx.stroke(line(other), with: .color(.mint.opacity(0.8)), lineWidth: 1.3) }
            ctx.stroke(primary, with: .color(color), lineWidth: 1.6)
        }.accessibilityHidden(true)
    }
}

extension View {
    func panel() -> some View {
        background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.065)))
    }
}

struct Meter: View {
    var metric: Metric
    var small = false
    var accessories: [AccessoryBattery] = []
    var body: some View {
        VStack(alignment: .leading, spacing: small ? 5 : 7) {
            HStack(spacing: 6) {
                Label(metric.label, systemImage: metric.symbol).font(
                    .system(size: small ? 11 : 12, weight: .semibold)
                )
                .foregroundStyle(metric.color).lineLimit(1)
                Spacer(minLength: 0)
                if let badge = metric.badge {
                    Text(badge).font(.system(size: small ? 9 : 11, weight: .medium))
                        .foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(metric.value).font(.system(size: small ? 24 : 33, weight: .semibold)).monospacedDigit()
                Text(metric.unit).font(.system(size: small ? 10 : 13, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                ForEach(Array(accessories.prefix(small ? 2 : 3).enumerated()), id: \.offset) { _, item in
                    AccessoryGauge(battery: item)
                }
            }.lineLimit(1).minimumScaleFactor(0.68)
            Spacer(minLength: 0)
            if !metric.cores.isEmpty {
                GeometryReader { geometry in
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(metric.cores.indices, id: \.self) { index in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(metric.color.opacity(0.40 + metric.cores[index] * 0.6))
                                .frame(height: max(2, geometry.size.height * metric.cores[index]))
                        }
                    }.frame(maxHeight: .infinity, alignment: .bottom)
                }.frame(height: small ? 17 : 28).accessibilityLabel("每核 CPU 负载")
            } else if !metric.history.isEmpty {
                Spark(
                    data: metric.history, color: metric.color, network: metric.label == "网络",
                    other: metric.secondaryHistory
                ).frame(height: small ? 18 : 30)
            } else if let fraction = metric.fraction {
                GeometryReader { size in
                    Capsule().fill(.white.opacity(0.08)).overlay(alignment: .leading) {
                        Capsule().fill(metric.color.opacity(0.80)).frame(
                            width: size.size.width * min(1, max(0, fraction)))
                    }
                }.frame(height: small ? 4 : 5).accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Text(metric.note).font(.system(size: small ? 10 : 11)).foregroundStyle(.secondary).lineLimit(1)
                .minimumScaleFactor(0.76)
        }.padding(small ? 11 : 15)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: 0x203039).opacity(0.72), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.06)))
            .contentShape(Rectangle())
    }
}

struct AccessoryGauge: View {
    let battery: AccessoryBattery
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 2)
            Circle().trim(from: 0, to: Double(battery.percent) / 100)
                .stroke(battery.percent < 20 ? .orange : .mint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "battery.50").font(.system(size: 8))
        }.frame(width: 23, height: 23).help("\(battery.name) · \(battery.percent)%")
            .accessibilityLabel("\(battery.name) \(battery.percent)%")
    }
}

private struct ProcessSearchField: NSViewRepresentable {
    @Binding var text: String

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.placeholderString = "搜索名称或 PID"
        field.controlSize = .small
        field.sendsSearchStringImmediately = true
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.updateQuery(_:))
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        @Binding var text: String
        init(text: Binding<String>) { _text = text }

        @objc func updateQuery(_ field: NSSearchField) {
            if text != field.stringValue { text = field.stringValue }
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { updateQuery(field) }
        }
    }
}

struct ProcessRows: View {
    @EnvironmentObject var monitor: Monitor
    @State private var sort = 1
    @State private var reverse = false
    @State private var detail: AppUsage?
    @State private var query = ""
    @State private var pendingQuit: AppUsage?
    @State private var quitError = false
    var small = false
    var titles: [String] {
        [
            L10n.bi("名称", "Process"),
            L10n.bi("内存", "Memory"),
            "% CPU",
            L10n.bi("功耗", "Power"),
            "PID",
        ]
    }
    var rows: [AppUsage] {
        monitor.usage.filter {
            query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || String($0.id).contains(query)
        }.sorted { lhs, rhs in
            if monitor.pins.contains(ProcessKey(lhs)) != monitor.pins.contains(ProcessKey(rhs)) {
                return monitor.pins.contains(ProcessKey(lhs))
            }
            let a = reverse ? rhs : lhs
            let b = reverse ? lhs : rhs
            switch sort {
            case 1: return a.memory > b.memory
            case 2: return a.cpu > b.cpu
            case 3: return (a.energyWatts ?? -1) > (b.energyWatts ?? -1)
            case 4: return a.id > b.id
            default: return a.name < b.name
            }
        }
    }
    func width(_ i: Int) -> CGFloat { small ? (i == 1 ? 68 : 57) : (i == 2 ? 138 : i == 1 ? 104 : 81) }
    var body: some View {
        VStack(spacing: 0) {
            if !small {
                HStack {
                    Text(L10n.bi("进程", "Processes")).font(.system(size: 13, weight: .semibold))
                    Text("\(rows.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    ProcessSearchField(text: $query).frame(width: 185, height: 23)
                }.padding(.horizontal, 12).padding(.bottom, 7)
            }
            HStack {
                ForEach(0..<(small ? 3 : 5), id: \.self) { i in
                    Button((small && i == 0 ? "高占用进程" : titles[i]) + (i == sort ? (reverse ? " ↑" : " ↓") : "")) {
                        reverse = i == sort ? !reverse : false
                        sort = i
                    }
                    .buttonStyle(.plain).frame(width: i == 0 ? nil : width(i), alignment: .trailing)
                    if i == 0 { Spacer() }
                }
                if !small { Color.clear.frame(width: 32, height: 5) }
            }.font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 12).frame(height: 25)
            Divider().opacity(0.65)
            if rows.isEmpty {
                Text(query.isEmpty ? "正在读取进程…" : "没有匹配的进程")
                    .font(.caption).foregroundStyle(.secondary).frame(maxHeight: .infinity)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows.prefix(small ? 5 : rows.count)) { row in
                        HStack {
                            if monitor.pins.contains(ProcessKey(row)) {
                                Image(systemName: "pin.fill").foregroundStyle(Page.status.tint)
                            }
                            if !small {
                                if let icon = row.app?.icon {
                                    Image(nsImage: icon).resizable().frame(width: 17, height: 17)
                                } else {
                                    Image(systemName: "gearshape").foregroundStyle(.tertiary).frame(
                                        width: 17, height: 17)
                                }
                            }
                            Button(row.name) { detail = row }.buttonStyle(.plain).lineLimit(1)
                                .help("查看进程详情")
                            Spacer()
                            Text(bytes(row.memory)).frame(width: width(1), alignment: .trailing)
                            HStack(spacing: 8) {
                                if !small {
                                    Capsule().fill(.white.opacity(0.07)).frame(width: 55, height: 4)
                                        .overlay(alignment: .leading) {
                                            Capsule().fill(row.cpu > 40 ? .orange : .mint.opacity(0.65))
                                                .frame(width: 55 * min(1, row.cpu / 100))
                                        }
                                }
                                Text(String(format: "%.1f", row.cpu)).foregroundStyle(
                                    row.cpu > 40 ? Color.orange : .secondary
                                )
                                .frame(width: small ? 45 : 52, alignment: .trailing)
                            }.frame(width: width(2), alignment: .trailing)
                            if !small {
                                Text(row.energyWatts.map { String(format: "%.0f mW", $0 * 1000) } ?? "—").frame(
                                    width: width(3), alignment: .trailing)
                                Text(String(row.id)).frame(width: width(4), alignment: .trailing)
                                Menu {
                                    actions(row)
                                } label: {
                                    Image(systemName: "ellipsis")
                                }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 32)
                            }
                        }.monospacedDigit().font(.system(size: small ? 10 : 12)).frame(height: small ? 23 : 30)
                            .padding(.horizontal, 10).contentShape(Rectangle()).contextMenu { actions(row) }
                    }
                }
            }
        }.padding(.vertical, 8).panel()
            .alert(
                "退出应用？", isPresented: Binding(get: { pendingQuit != nil }, set: { if !$0 { pendingQuit = nil } }),
                presenting: pendingQuit
            ) { row in
                Button("取消", role: .cancel) {}
                Button("退出应用", role: .destructive) {
                    if !monitor.quitApplication(row) { quitError = true }
                }
            } message: { row in
                Text("向“\(row.name)”发送普通退出请求。请先保存正在编辑的文件。")
            }
            .alert("应用已退出或无法发送退出请求", isPresented: $quitError) { Button("好") {} }
            .popover(isPresented: Binding(get: { detail != nil }, set: { if !$0 { detail = nil } })) {
                if let detail {
                    processDetails(monitor.usage.first { $0.id == detail.id && $0.start == detail.start } ?? detail)
                }
            }
    }
    func processDetails(_ row: AppUsage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(row.name).font(.headline)
            LabeledContent("进程", value: "PID \(row.id) · \(row.threads) 个线程")
            LabeledContent("CPU", value: String(format: "%.1f %%", row.cpu))
            LabeledContent("驻留内存", value: bytes(row.memory))
            LabeledContent("功耗", value: row.energyWatts.map { String(format: "%.0f mW", $0 * 1000) } ?? "无读数")
            LabeledContent("累计磁盘读取", value: row.bytesRead.map { bytes(Int64(clamping: $0)) } ?? "无读数")
            LabeledContent("累计磁盘写入", value: row.bytesWritten.map { bytes(Int64(clamping: $0)) } ?? "无读数")
            actions(row)
        }.padding().frame(width: 300)
    }
    @ViewBuilder func actions(_ row: AppUsage) -> some View {
        Button(monitor.pins.contains(ProcessKey(row)) ? "取消置顶" : "置顶") {
            if monitor.pins.contains(ProcessKey(row)) {
                monitor.pins.remove(ProcessKey(row))
            } else {
                monitor.pins.insert(ProcessKey(row))
            }
        }
        if let url = row.app?.bundleURL { Button("在访达中显示") { url.reveal() } }
        if let app = row.app {
            Button("切换到应用") { app.activate() }
            if row.start != 0, row.id != ProcessInfo.processInfo.processIdentifier, app.activationPolicy == .regular
            {
                Button("退出应用…") {
                    detail = nil
                    pendingQuit = row
                }
            }
        }
    }
}

struct Dashboard: View {
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var state: Workspace
    var body: some View {
        GeometryReader { geometry in
            let height = min(151, max(105, (geometry.size.height - 130) * 0.28))
            let primaryWidth = geometry.size.width * 0.28
            let metrics = monitor.metrics
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    HealthOverview().frame(width: primaryWidth)
                    ForEach(0..<3, id: \.self) { Meter(metric: metrics[$0]) }
                }.frame(height: height)
                HStack(spacing: 10) {
                    BatteryMeter(metric: metrics[3], batteries: monitor.battery.accessories).frame(
                        width: primaryWidth)
                    Meter(metric: metrics[4])
                    NetworkMeter(metric: metrics[5])
                    ThermalMeter(metric: metrics[6])
                }.frame(height: height)
                ProcessRows()
                ActivityLine()
            }
        }.padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 13)
            .onAppear { monitor.watch(true) }.onDisappear { monitor.watch(false) }
    }
}

private struct ThermalMeter: View {
    let metric: Metric
    var small = false
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var state: Workspace
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: small ? 3 : 7) {
            HStack {
                Button {
                    openWindow(id: "main")
                    state.utility = .thermal
                } label: {
                    Label("风扇", systemImage: "fan").foregroundStyle(metric.color)
                }.buttonStyle(.plain).help("查看温度与风扇详情")
                Spacer(minLength: 4)
                if let badge = metric.badge { Text(badge).foregroundStyle(.secondary).lineLimit(1) }
            }.font(.system(size: small ? 10 : 12, weight: .semibold))
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(metric.value).font(.system(size: small ? 21 : 32, weight: .semibold)).monospacedDigit()
                Text(metric.unit).font(.system(size: small ? 9 : 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            FanModePicker(controller: monitor.fanControl)
            FanStatusText(controller: monitor.fanControl)
                .font(.system(size: small ? 9 : 11))
        }.padding(small ? 9 : 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(hex: 0x203039).opacity(0.72), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.06)))
    }
}

struct FanStatusText: View {
    @ObservedObject var controller: FanController
    var body: some View {
        Text(controller.status).foregroundStyle(.secondary).lineLimit(1).help(controller.status)
    }
}

struct HealthOverview: View {
    @EnvironmentObject private var monitor: Monitor
    var compact = false
    private var grade: String {
        monitor.score >= 88
            ? L10n.tr("status.health.good")
            : monitor.score >= 65 ? L10n.tr("status.health.watch") : L10n.tr("status.health.high")
    }
    private var tint: Color { monitor.score >= 88 ? MonsterTheme.mint : monitor.score >= 65 ? MonsterTheme.amber : MonsterTheme.coral }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: compact ? 4 : 8) {
                Label(L10n.tr("status.health.title"), systemImage: "waveform.path.ecg").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(monitor.score)").font(.system(size: compact ? 32 : 43, weight: .semibold))
                        .monospacedDigit()
                    Text(grade).font(.system(size: compact ? 10 : 12, weight: .medium)).foregroundStyle(tint)
                }
                Text(monitor.chip + " · " + String(format: "%.0f GiB", Double(monitor.ram) / 1_073_741_824))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Text("已运行 " + monitor.uptime).font(.system(size: 10)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            ZStack {
                Circle().strokeBorder(tint.opacity(0.18), lineWidth: 2)
                Circle().trim(from: 0, to: Double(monitor.score) / 100)
                    .stroke(tint.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(
                        .degrees(-90))
                MonsterMascot(mood: monitor.score >= 75 ? .healthy : .busy, size: compact ? 28 : 44)
            }.frame(width: compact ? 42 : 66, height: compact ? 42 : 66)
                .accessibilityHidden(true)
        }.padding(compact ? 12 : 15).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(tint.opacity(0.22), lineWidth: 1))
    }
}

private struct ActivityLine: View {
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var state: Workspace
    var compact = false
    var body: some View {
        HStack(spacing: compact ? 9 : 13) {
            sensor("video", monitor.camera, active: L10n.bi("摄像头活动", "Camera Active"), inactive: L10n.bi("摄像头空闲", "Camera Idle"))
            sensor("mic", monitor.audio, active: L10n.bi("麦克风活动", "Mic Active"), inactive: L10n.bi("麦克风空闲", "Mic Idle"))
            Spacer(minLength: 1)
            Button {
                monitor.toggleAwake()
            } label: {
                Label(monitor.awake ? L10n.bi("常亮中", "Awake") : L10n.bi("常亮", "Keep Awake"), systemImage: "cup.and.saucer")
                    .foregroundStyle(monitor.awake ? MonsterTheme.mint : .secondary)
            }.buttonStyle(.plain).help(L10n.bi("保持屏幕常亮 30 分钟", "Prevent display sleep for 30 minutes"))
            Button {
                state.screens.startCleaning()
            } label: {
                Label(L10n.bi("清洁", "Clean Screen"), systemImage: "paintbrush")
            }
            .buttonStyle(.plain).help(L10n.bi("进入屏幕清洁模式", "Enter screen cleaning lock"))
        }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).frame(height: 32)
    }

    private func sensor(_ image: String, _ status: SensorActivity, active: String, inactive: String) -> some View {
        let title = status == .inUse ? active : status == .idle ? inactive : "状态未知"
        return Label(title, systemImage: image).foregroundStyle(status == .inUse ? Color.orange : .secondary)
            .lineLimit(1).minimumScaleFactor(0.85)
    }
}
