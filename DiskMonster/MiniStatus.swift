import SwiftUI

struct PanelButton: ButtonStyle {
    var card = false
    func makeBody(configuration: Configuration) -> some View {
        Surface(configuration: configuration, card: card)
    }

    private struct Surface: View {
        let configuration: ButtonStyleConfiguration
        let card: Bool
        @State private var hover = false
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: card ? 12 : 7, style: .continuous)
            configuration.label
                .contentShape(Rectangle())
                .background(
                    .white.opacity(configuration.isPressed ? 0.16 : hover ? 0.105 : card ? 0.058 : 0), in: shape
                )
                .overlay(shape.strokeBorder(.white.opacity(hover ? 0.16 : card ? 0.062 : 0)))
                .onHover { hover = $0 }
        }
    }
}

enum Instrument: Int, CaseIterable, Identifiable {
    case cpu, gpu, memory, battery, storage, network, fan
    var id: Int { rawValue }
    var name: String { ["CPU", "GPU", "内存", "电池与配件", "磁盘", "网络", "温度与风扇"][id] }
}

struct MiniStatus: View {
    static let width: CGFloat = 370
    static func duration(_ minutes: Int) -> String {
        if minutes == 0 { return "不限" }
        return minutes < 60 ? "\(minutes)分" : "\(minutes / 60)h"
    }
    let height: CGFloat
    let history: TrafficStore
    unowned let controller: StatusBarController
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var state: Workspace
    @State private var selected: Instrument?
    @State private var process: AppUsage?
    @AppStorage("barSortCPU") private var byCPU = true
    @State private var reverse = false
    @State private var awakeOptions = false
    @State private var hasEjectable = false
    @State private var showingAll = false
    @State private var onlyQuiet = false
    @State private var search = ""

    private var overview: Bool { selected == nil && process == nil && !showingAll }
    private var header: some View {
        HStack(spacing: 4) {
            if overview {
                Button {
                    controller.show(.status)
                } label: {
                    HStack(spacing: 11) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.11), lineWidth: 3)
                            Circle().trim(from: 0, to: Double(monitor.score) / 100)
                                .stroke(
                                    monitor.score >= 85 ? Color.mint : .orange,
                                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                                )
                                .rotationEffect(.degrees(-90))
                            Text("\(monitor.score)").font(.system(size: 17, weight: .bold, design: .rounded))
                        }.frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text(monitor.chip.replacingOccurrences(of: "Apple ", with: ""))
                                Text("·").foregroundStyle(.white.opacity(0.74))
                                Text("\(monitor.ram / 1_073_741_824) GB")
                                Text("·").foregroundStyle(.white.opacity(0.74))
                                let os = ProcessInfo.processInfo.operatingSystemVersion
                                Text("macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
                            }.font(.system(size: 12, weight: .semibold))
                            Text(
                                (monitor.score >= 88 ? "良好" : monitor.score >= 65 ? "留意负载" : "负载偏高") + " · 已运行 "
                                    + monitor.uptime
                            ).font(.system(size: 11)).foregroundStyle(.white.opacity(0.74))
                        }.lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                    }.padding(5)
                }.help("健康度为本机估算 · 打开完整状态页")
            } else {
                Button {
                    if process != nil {
                        process = nil
                    } else {
                        selected = nil
                        showingAll = false
                        onlyQuiet = false
                        search = ""
                    }
                } label: {
                    HStack {
                        Image(systemName: "chevron.left")
                        Text("返回")
                    }.padding(7)
                }.foregroundStyle(.mint)
                Text(process?.name ?? selected?.name ?? "全部进程").font(.headline).lineLimit(1)
                Spacer()
            }
            Button {
                controller.show(.status)
            } label: {
                Image(systemName: "macwindow").frame(width: 26, height: 28)
            }.help("打开完整状态页").accessibilityLabel("打开完整状态页")
            Button {
                controller.preferences()
            } label: {
                Image(systemName: "gearshape").frame(width: 26, height: 28)
            }.help("设置菜单栏显示").accessibilityLabel("设置")
            Button {
                controller.quit()
            } label: {
                Image(systemName: "power").frame(width: 25, height: 28)
            }.help("退出 Disk Monster").accessibilityLabel("退出 Disk Monster")
        }.padding(.horizontal, 10).frame(height: 62)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let process {
                ProcessInspector(row: process, pins: $monitor.pins)
            } else if let selected {
                ReadingDetail(instrument: selected, history: history, controller: controller)
            } else if showingAll {
                HStack {
                    TextField("搜索名称或 PID", text: $search).textFieldStyle(.roundedBorder)
                    Toggle("仅闲置", isOn: $onlyQuiet)
                }.padding(10)
                if onlyQuiet {
                    Text("连续观察至少 60 秒，应用已隐藏、驻留内存 ≥ 100 MB、CPU 低于 0.5% 且未测得磁盘读写。请先确认没有后台工作。")
                        .font(.caption).foregroundStyle(.white.opacity(0.74)).padding(.horizontal, 12).padding(
                            .bottom, 8)
                }
                ScrollView { processTable.padding(.horizontal, 10) }
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        let metrics = monitor.metrics
                        HStack(spacing: 8) {
                            tile(.cpu, metrics[0])
                            tile(.gpu, metrics[1])
                        }
                        HStack(spacing: 8) {
                            tile(.memory, metrics[2])
                            tile(.storage, metrics[4])
                        }
                        HStack(spacing: 8) {
                            tile(.network, metrics[5])
                            fan(metrics[6])
                        }
                        if monitor.battery.percent != nil || !monitor.battery.accessories.isEmpty {
                            tile(.battery, metrics[3])
                        }
                        processTable
                        Totals(maintenance: state.maintenance, controller: controller)
                    }.padding(.horizontal, 10).padding(.vertical, 9)
                }.scrollBounceBehavior(.basedOnSize)
            }
            Divider()
            tools
        }.frame(width: Self.width, height: height)
            .background(
                LinearGradient(
                    colors: [Color(hex: 0x153538), Color(hex: 0x14232d), Color(hex: 0x101b24)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .tint(.mint).buttonStyle(PanelButton())
            .task { await refreshVolumes() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) {
                _ in Task { await refreshVolumes() }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) {
                _ in Task { await refreshVolumes() }
            }
    }

    private func refreshVolumes() async {
        hasEjectable = await Task.detached(priority: .utility) { MountedVolume.read().contains(where: \.canEject) }
            .value
    }

    private func metricHeader(_ name: String, _ symbol: String, _ tint: Color, _ badge: String?) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(name).fontWeight(.semibold)
            Spacer(minLength: 1)
            if let badge {
                Text(badge).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.74))
                    .padding(.horizontal, 5).padding(.vertical, 2).background(
                        .white.opacity(0.075), in: RoundedRectangle(cornerRadius: 5))
            }
        }.font(.system(size: 11)).lineLimit(1).frame(height: 16)
    }

    private func reading(_ value: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(unit).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.74))
        }.lineLimit(1).minimumScaleFactor(0.8).frame(height: 25)
    }

    private func tile(_ key: Instrument, _ m: Metric) -> some View {
        Button {
            selected = key
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                metricHeader(m.label, m.symbol, m.color, m.badge)
                HStack(spacing: 6) {
                    reading(m.value, m.unit)
                    Spacer(minLength: 0)
                    if key == .battery {
                        if let fraction = m.fraction {
                            ProgressView(value: fraction).tint(m.color).frame(maxWidth: 150)
                                .accessibilityHidden(true).allowsHitTesting(false)
                        }
                        ForEach(Array(monitor.battery.accessories.prefix(4).enumerated()), id: \.offset) {
                            _, battery in
                            AccessoryGauge(battery: battery)
                        }
                    }
                }
                if key != .battery { chart(m).frame(height: 18) }
                let note =
                    key == .memory
                    ? String(
                        format: "%.2f / %.0f GiB", Double(monitor.sample.used) / 1_073_741_824,
                        Double(monitor.ram) / 1_073_741_824) : m.note
                Text(note).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.74)).lineLimit(1)
                    .minimumScaleFactor(0.8).frame(height: 14)
            }.padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        }.buttonStyle(PanelButton(card: true)).help(m.note + " · 查看" + key.name + "详情")
            .accessibilityLabel(key.name).accessibilityValue(
                [m.value, m.unit, m.badge ?? "", m.note].joined(separator: " "))
    }

    @ViewBuilder private func chart(_ m: Metric) -> some View {
        if !m.cores.isEmpty {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(m.cores.indices, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(m.color.gradient)
                        .frame(height: max(2, 18 * m.cores[i]))
                }
            }.frame(maxHeight: .infinity, alignment: .bottom)
        } else if let fraction = m.fraction {
            GeometryReader { proxy in
                Capsule().fill(.white.opacity(0.1)).overlay(alignment: .leading) {
                    Capsule().fill(m.color.gradient).frame(width: proxy.size.width * max(0, min(1, fraction)))
                }.frame(height: 6).frame(maxHeight: .infinity)
            }
        } else if !m.history.isEmpty {
            Spark(data: m.history, color: m.color, network: !m.secondaryHistory.isEmpty, other: m.secondaryHistory)
        } else {
            Color.clear
        }
    }

    private func fan(_ m: Metric) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                selected = .fan
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    metricHeader(monitor.sensors.fans.isEmpty ? "温度" : "风扇", m.symbol, m.color, m.badge)
                    if monitor.sensors.fans.isEmpty {
                        reading(monitor.sensors.cpu.map { String(Int($0)) } ?? "—", "°C")
                    } else {
                        reading(m.value, m.unit)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.help("查看所有温度及风扇读数").accessibilityLabel("温度与风扇").accessibilityValue(m.value + m.unit)
            FanStrip(controller: monitor.fanControl, thermal: monitor.thermal)
        }.padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var processTable: some View {
        let rows = ProcessKey.sorted(monitor.usage, pins: monitor.pins, cpu: byCPU, reverse: reverse).filter {
            (!onlyQuiet || monitor.quiet.contains(ProcessKey($0)))
                && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                    || String($0.id).contains(search))
        }
        return VStack(spacing: 0) {
            HStack(spacing: 3) {
                Button {
                    showingAll = true
                } label: {
                    HStack(spacing: 5) {
                        Text(showingAll ? "\(rows.count) 个进程" : "高占用进程")
                        if !showingAll { Image(systemName: "chevron.right").font(.caption2) }
                    }.padding(.horizontal, 4).frame(height: 23)
                }.disabled(showingAll)
                Spacer(minLength: 0)
                ForEach([false, true], id: \.self) { cpu in
                    Button {
                        reverse = cpu == byCPU ? !reverse : false
                        byCPU = cpu
                    } label: {
                        Text((cpu ? "CPU %" : "内存") + (cpu == byCPU ? (reverse ? " ↑" : " ↓") : ""))
                            .foregroundStyle(cpu == byCPU ? Color.mint : Color.white.opacity(0.72))
                            .frame(width: cpu ? 62 : 72, height: 23, alignment: .trailing)
                    }
                }
                Color.clear.frame(width: 17)
            }.font(.system(size: 11, weight: .semibold)).padding(.bottom, 3)
            Divider()
            if rows.isEmpty {
                Text(onlyQuiet ? "暂无符合条件的后台应用" : search.isEmpty ? "正在采样…" : "没有匹配的进程").foregroundStyle(
                    .white.opacity(0.74)
                ).padding()
            }
            LazyVStack(spacing: 0) {
                ForEach(rows.prefix(showingAll ? rows.count : 5)) { row in
                    Button {
                        process = row
                    } label: {
                        HStack(spacing: 3) {
                            if monitor.pins.contains(ProcessKey(row)) {
                                Image(systemName: "pin.fill").foregroundStyle(.mint)
                            }
                            if let icon = row.app?.icon {
                                Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                            } else {
                                Image(systemName: "gearshape").foregroundStyle(.white.opacity(0.74)).frame(
                                    width: 15)
                            }
                            Text(row.name).lineLimit(1).padding(.leading, 3)
                            Spacer(minLength: 0)
                            Text(bytes(row.memory)).frame(width: 72, alignment: .trailing)
                            Text(String(format: "%.1f", row.cpu)).frame(width: 62, alignment: .trailing)
                                .foregroundStyle(row.cpu > 80 ? Color.orange : Color.white.opacity(0.8))
                            Image(systemName: "ellipsis").frame(width: 17).foregroundStyle(.white.opacity(0.74))
                        }.font(.system(size: 11.5, weight: .medium)).monospacedDigit().frame(height: 25)
                    }.help("查看 \(row.name) 详情和操作")
                }
            }
            if !showingAll && !monitor.quiet.isEmpty {
                let total = monitor.usage.filter { monitor.quiet.contains(ProcessKey($0)) }.reduce(Int64(0)) {
                    $0 + $1.memory
                }
                Button {
                    showingAll = true
                    onlyQuiet = true
                } label: {
                    HStack {
                        Text("\(monitor.quiet.count) 个闲置应用 · " + bytes(total))
                        Spacer()
                        Text("查看").foregroundStyle(.mint)
                    }.font(.system(size: 11)).padding(4)
                }
            }
        }.padding(.horizontal, 10).padding(.vertical, 7).panel()
    }

    private var tools: some View {
        VStack(spacing: 3) {
            if awakeOptions {
                HStack(spacing: 4) {
                    ForEach([15, 30, 60, 120, 240, 480, 720, 0], id: \.self) { minutes in
                        Button {
                            monitor.setAwake(minutes)
                            awakeOptions = false
                        } label: {
                            Text(Self.duration(minutes)).frame(maxWidth: .infinity).frame(height: 24)
                        }
                    }
                }.font(.system(size: 11)).padding(.horizontal, 8)
            }
            HStack(spacing: 4) {
                sensor("video", "摄像头", monitor.camera)
                sensor("mic", "麦克风", monitor.audio)
                Spacer(minLength: 0)
                if hasEjectable {
                    Button {
                        process = nil
                        selected = .storage
                        showingAll = false
                        onlyQuiet = false
                        search = ""
                    } label: {
                        Image(systemName: "eject").frame(width: 26, height: 26)
                    }.help("查看可弹出磁盘")
                }
                Button {
                    if monitor.awake {
                        monitor.setAwake(nil)
                        awakeOptions = false
                    } else {
                        awakeOptions.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "cup.and.saucer")
                        if let until = monitor.awakeUntil {
                            Text(until, style: .timer).monospacedDigit().fixedSize()
                        } else {
                            Text(monitor.awake ? "结束常亮" : "常亮")
                        }
                    }.padding(.horizontal, 6).frame(height: 26)
                }.foregroundStyle(monitor.awake ? Color.mint : .white).help(monitor.awake ? "结束常亮" : "选择常亮时长")
                Button {
                    controller.clean()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "paintbrush")
                        Text("清洁")
                    }.padding(.horizontal, 6).frame(height: 26)
                }.help("清洁屏幕 · 按 Esc 退出")
            }.font(.system(size: 11, weight: .medium)).padding(.horizontal, 12).frame(height: 38)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func sensor(_ icon: String, _ name: String, _ value: SensorActivity) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
            Text(value == .idle ? "空闲" : value == .unknown ? "未知" : "使用中")
        }.foregroundStyle(value == .inUse ? Color.orange : .white.opacity(0.72)).padding(.horizontal, 2).help(name)
            .accessibilityElement(children: .combine).accessibilityLabel(
                name + (value == .idle ? "空闲" : value == .unknown ? "未知" : "使用中"))
    }
}

private struct FanStrip: View {
    @ObservedObject var controller: FanController
    let thermal: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                if !controller.supported {
                    Text("系统热状态 · " + thermal)
                } else if controller.unownedManualMode {
                    Button("恢复自动") { controller.select(.automatic) }.foregroundStyle(.mint)
                } else {
                    HStack(spacing: 3) {
                        ForEach(FanProfile.allCases) { profile in
                            Button {
                                controller.select(profile)
                            } label: {
                                Text(profile.label).frame(maxWidth: .infinity).frame(height: 20)
                                    .background(
                                        controller.profile == profile
                                            ? Color.mint.opacity(0.24) : .white.opacity(0.065), in: Capsule())
                            }.accessibilityAddTraits(controller.profile == profile ? .isSelected : [])
                        }
                    }
                }
            }.font(.system(size: 10.5, weight: .semibold)).frame(height: 18).disabled(controller.stopping)
            FanStatusText(controller: controller).font(.system(size: 10)).frame(height: 14)
        }
    }
}

private struct Totals: View {
    @EnvironmentObject private var state: Workspace
    @ObservedObject var maintenance: Maintenance
    unowned let controller: StatusBarController
    var body: some View {
        HStack(spacing: 4) {
            total(bytes(state.totals.bytes), "移入废纸篓", .clean)
            total(String(state.totals.apps), "移除应用", .apps)
            total(String(maintenance.completedActions), "完成维护", .optimize)
        }
    }
    private func total(_ value: String, _ title: String, _ page: Page) -> some View {
        Button {
            controller.show(page)
        } label: {
            VStack(spacing: 3) {
                Text(value).font(.system(size: 15, weight: .semibold, design: .rounded))
                Text(title).font(.system(size: 10)).foregroundStyle(.white.opacity(0.74))
            }.frame(maxWidth: .infinity).padding(.vertical, 4)
        }.help("打开" + page.label)
    }
}
