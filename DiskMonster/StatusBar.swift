import Combine
import SwiftUI

enum BarValue: String, CaseIterable {
    case cpu = "CPU"
    case memory = "内存"
    case gpu = "GPU"
    case swap = "交换"
    case disk = "磁盘"
    case battery = "电池"
    case temperature = "温度"
    case fans = "风扇"
    static func selection(_ string: String) -> [Self] {
        var values = [Self]()
        for key in string.split(separator: ",") {
            if let value = Self(rawValue: String(key)), !values.contains(value), values.count < 4 {
                values.append(value)
            }
        }
        return values.isEmpty ? [.cpu, .memory] : values
    }
}

enum BarMode: String, CaseIterable {
    case icon = "仅图标"
    case data = "实时数据"
    case both = "图标与数据"
    case speed = "仅网速"
}

struct BarPreferences: View {
    @AppStorage("barMode") private var mode = BarMode.icon
    @AppStorage("barValues") private var values = "CPU,内存"
    @AppStorage("trafficHistory") private var record = false
    @AppStorage("barHideDock") private var hideDock = false
    var body: some View {
        Picker("菜单栏样式", selection: $mode) {
            ForEach(BarMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if mode == .data || mode == .both {
            let chosen = BarValue.selection(values)
            LabeledContent("显示指标") {
                Menu(chosen.map(\.rawValue).joined(separator: " · ")) {
                    ForEach(BarValue.allCases, id: \.self) { item in
                        let selected = chosen.contains(item)
                        Button {
                            let result = selected ? chosen.filter { $0 != item } : chosen + [item]
                            values = result.map(\.rawValue).joined(separator: ",")
                        } label: {
                            if selected {
                                Label(item.rawValue, systemImage: "checkmark")
                            } else {
                                Text(item.rawValue)
                            }
                        }.disabled(selected ? chosen.count <= 1 : chosen.count >= 4)
                    }
                }.help("按选择顺序显示一到四项")
            }
        }
        Toggle("隐藏程序坞图标", isOn: $hideDock)
        Toggle("在本机保留 30 天分应用流量记录", isOn: $record)
    }
}

// Capture SwiftUI's window actions while the main scene is alive. The item outlives that window.
struct BarInstaller: View {
    let controller: StatusBarController
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var state: Workspace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Color.clear.onAppear {
            controller.install(
                state, monitor: monitor, open: { openWindow(id: "main") }, settings: { openSettings() })
        }
    }
}

@MainActor final class StatusBarController: NSObject, ObservableObject, NSPopoverDelegate {
    private var item: NSStatusItem?
    private let popover = NSPopover()
    private var state: Workspace!
    private var monitor: Monitor!
    private var open: (() -> Void)?
    private var settings: (() -> Void)?
    private var observer: AnyCancellable?
    private var timer: Timer?
    private var mode = BarMode.icon
    private var values: [BarValue] = []
    private var lastSample: (DMSample, Double)?
    private let history = TrafficStore()
    private var recording: Task<Void, Never>?
    private var reading = false
    private var observing = false

    func install(_ state: Workspace, monitor: Monitor, open: @escaping () -> Void, settings: @escaping () -> Void) {
        self.open = open
        self.settings = settings
        guard observer == nil else { return }
        self.state = state
        self.monitor = monitor
        popover.behavior = .transient
        popover.animates = false
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self
        observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.configure() }
        configure()
    }

    private func configure() {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: "menu") as? Bool ?? true
        let policy: NSApplication.ActivationPolicy =
            enabled && defaults.bool(forKey: "barHideDock") ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
        if enabled && defaults.bool(forKey: "trafficHistory") {
            if recording == nil { recording = Task { [history] in await history.record() } }
        } else {
            recording?.cancel()
            recording = nil
        }
        guard enabled else {
            if let item {
                close()
                NSStatusBar.system.removeStatusItem(item)
                self.item = nil
            }
            timer?.invalidate()
            timer = nil
            return
        }
        let newMode = BarMode(rawValue: defaults.string(forKey: "barMode") ?? "") ?? .icon
        let newValues = BarValue.selection(defaults.string(forKey: "barValues") ?? "")
        if item != nil && mode == newMode && values == newValues { return }
        mode = newMode
        values = newValues
        if item == nil { item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
        guard let button = item?.button else { return }
        button.target = self
        button.action = #selector(toggle(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "Disk Monster · 点击查看状态，右键打开工具"
        button.setAccessibilityLabel("Disk Monster 系统状态")
        button.image =
            mode == .icon || mode == .both
            ? NSImage(systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "系统状态") : nil
        button.imagePosition = mode == .icon ? .imageOnly : mode == .both ? .imageLeading : .noImage
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        button.title = ""
        timer?.invalidate()
        timer = nil
        lastSample = nil
        guard mode != .icon else { return }
        updateTitle()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateTitle() }
        }
        timer.tolerance = 0.35
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    // Keep full process enumeration, accessory checks and privacy sampling off the idle menu bar.
    private func updateTitle() {
        guard !reading, let button = item?.button, mode != .icon else { return }
        let sample = dm_sample()
        let now = ProcessInfo.processInfo.systemUptime
        let baseline = lastSample
        lastSample = (sample, now)
        if mode == .speed {
            guard let (old, time) = baseline, now > time else {
                button.title = "↓ —  ↑ —"
                return
            }
            func rate(_ a: UInt64, _ b: UInt64) -> String {
                bytes(Int64(max(0, Double(a) - Double(b)) / max(0.1, now - time))).replacingOccurrences(
                    of: " ", with: "")
            }
            button.title = "↓" + rate(sample.received, old.received) + " ↑" + rate(sample.sent, old.sent) + "/s"
            return
        }
        let chosen = values
        reading = true
        Task {
            let text = await Task.detached(priority: .utility) {
                let sensors = chosen.contains(.temperature) || chosen.contains(.fans) ? ThermalSensors.read() : nil
                return chosen.map { key -> String in
                    switch key {
                    case .cpu:
                        guard let old = baseline?.0, sample.total > old.total, sample.busy >= old.busy else {
                            return "CPU —"
                        }
                        return
                            "CPU \(min(100,Int(Double(sample.busy-old.busy)*100/Double(sample.total-old.total))))%"
                    case .gpu: return "GPU " + (gpuSample().map { "\(Int($0))%" } ?? "—")
                    case .memory:
                        return "内存 \(Int(Double(sample.used)*100/Double(ProcessInfo.processInfo.physicalMemory)))%"
                    case .temperature: return sensors?.cpu.map { "\(Int($0))°C" } ?? "温度 —"
                    case .fans: return sensors?.fans.max().map { "\(Int($0)) RPM" } ?? "风扇 —"
                    case .swap: return "交换 " + bytes(Int64(sample.swap))
                    case .battery: return "电池 " + (Power().percent.map { "\($0)%" } ?? "—")
                    case .disk:
                        guard
                            let info = try? home.resourceValues(forKeys: [
                                .volumeAvailableCapacityKey, .volumeTotalCapacityKey,
                            ]),
                            let free = info.volumeAvailableCapacity, let total = info.volumeTotalCapacity, total > 0
                        else { return "磁盘 —" }
                        return "磁盘 \(Int((1 - Double(free)/Double(total))*100))%"
                    }
                }.joined(separator: "  ")
            }.value
            reading = false
            if values == chosen && (mode == .data || mode == .both) { button.title = text }
        }
    }

    @objc private func toggle(_ button: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true
        {
            close()
            tools(button)
        } else if popover.isShown {
            close()
        } else {
            let height = min(776, max(280, (button.window?.screen?.visibleFrame.height ?? 800) - 32))
            let panel = MiniStatus(height: height, history: history, controller: self)
                .environmentObject(monitor).environmentObject(state).environmentObject(LocalizationStore.shared)
                .environment(\.colorScheme, .dark).foregroundStyle(Color.white.opacity(0.96))
            let host = NSHostingController(rootView: panel)
            host.sizingOptions = []
            popover.contentViewController = host
            popover.contentSize = NSSize(width: MiniStatus.width, height: height)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            host.view.window?.makeKey()
        }
    }

    func popoverWillShow(_ notification: Notification) {
        if !observing {
            observing = true
            monitor.watch(true)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        if observing {
            observing = false
            monitor.watch(false)
        }
        popover.contentViewController = nil
    }

    func close() { popover.performClose(nil) }

    func show(_ page: Page, utility: UtilitySheet? = nil) {
        close()
        state.navigate(page)
        open?()
        NSApp.activate(ignoringOtherApps: true)
        if let utility { state.utility = utility }
    }

    @objc func preferences() {
        close()
        settings?()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func clean() {
        close()
        state.screens.startCleaning()
    }

    private func tools(_ button: NSStatusBarButton) {
        let menu = NSMenu()
        func add(_ name: String, _ selector: Selector) {
            menu.addItem(withTitle: name, action: selector, keyEquivalent: "").target = self
        }
        add("打开 Disk Monster", #selector(main))
        menu.addItem(.separator())
        add(monitor.awake ? "结束常亮" : "保持常亮 30 分钟", #selector(awake))
        add("清洁屏幕", #selector(clean))
        add(state.screens.desktopHidden ? "显示桌面" : "隐藏桌面", #selector(desktop))
        if state.screens.hasExternal { add(state.screens.externalDark ? "恢复外屏" : "遮黑外屏", #selector(external)) }
        if monitor.fanControl.supported {
            let parent = menu.addItem(withTitle: "风扇模式", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            for profile in FanProfile.allCases where !monitor.fanControl.unownedManualMode || profile == .automatic
            {
                let title = monitor.fanControl.unownedManualMode ? "恢复自动" : profile.label
                let option = submenu.addItem(withTitle: title, action: #selector(chooseFan(_:)), keyEquivalent: "")
                option.target = self
                option.representedObject = profile.rawValue
                option.state =
                    monitor.fanControl.profile == profile && !monitor.fanControl.unownedManualMode ? .on : .off
            }
            parent.submenu = submenu
        }
        add("温度与风扇", #selector(thermal))
        add("网络与测速", #selector(network))
        menu.addItem(.separator())
        add("设置", #selector(preferences))
        add("退出 Disk Monster", #selector(quit))
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
    }

    @objc private func chooseFan(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let profile = FanProfile(rawValue: raw) else { return }
        monitor.fanControl.select(profile)
    }
    @objc private func main() { show(.status) }
    @objc private func awake() { monitor.toggleAwake() }
    @objc private func desktop() { state.screens.setDesktop(hidden: !state.screens.desktopHidden) }
    @objc private func external() { state.screens.setExternal(dark: !state.screens.externalDark) }
    @objc private func network() { show(.status, utility: .network) }
    @objc private func thermal() { show(.status, utility: .thermal) }
    @objc func quit() { NSApp.terminate(nil) }
}
