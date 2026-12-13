import AppKit
import CoreGraphics
import SwiftUI

@MainActor final class ScreenTools: ObservableObject {
    @Published private(set) var cleaning = false
    @Published private(set) var desktopHidden = false
    @Published private(set) var externalDark = false
    private var overlays: [NSWindow] = []
    private var desktopWindows: [NSWindow] = []
    private var externalWindows: [NSWindow] = []
    private var eventMonitor: Any?
    private var timeout: Timer?
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.endCleaning() }
            })
        observers.append(
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.endCleaning()
                    self.setDesktop(hidden: self.desktopHidden)
                    self.setExternal(dark: self.externalDark)
                }
            })
        observers.append(
            center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated {
                    self?.endCleaning()
                    self?.setDesktop(hidden: false)
                    self?.setExternal(dark: false)
                }
            })
    }

    func startCleaning() {
        guard !cleaning, let primary = NSScreen.main else { return }
        cleaning = true
        for screen in NSScreen.screens {
            let window = overlay(on: screen, level: .screenSaver)
            if screen == primary {
                window.contentView = NSHostingView(
                    rootView: VStack(spacing: 16) {
                        Image(systemName: "display").font(.system(size: 28))
                        Text("屏幕清洁").font(.title2.weight(.medium))
                        Text("按 Esc 退出 · 90 秒后自动退出").font(.callout).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(.white)
                        .background(.black).preferredColorScheme(.dark))
            }
            overlays.append(window)
            window.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
        overlays.first?.makeKeyAndOrderFront(nil)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .flagsChanged,
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp,
            .scrollWheel,
        ]) { [weak self] event in
            if event.type == .keyDown && event.keyCode == 53 { self?.endCleaning() }
            return nil
        }
        timeout = Timer.scheduledTimer(withTimeInterval: 90, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.endCleaning() }
        }
    }

    func endCleaning() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        timeout?.invalidate()
        timeout = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        cleaning = false
    }

    func setDesktop(hidden: Bool) {
        desktopWindows.forEach { $0.orderOut(nil) }
        desktopWindows = []
        desktopHidden = hidden
        guard hidden else { return }
        for screen in NSScreen.screens {
            let level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            let window = overlay(on: screen, level: level)
            if let url = NSWorkspace.shared.desktopImageURL(for: screen), let image = NSImage(contentsOf: url) {
                window.contentView = NSHostingView(
                    rootView: GeometryReader { geometry in
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    })
            } else {
                window.backgroundColor = NSColor(srgbRed: 0.09, green: 0.13, blue: 0.15, alpha: 1)
            }
            desktopWindows.append(window)
            window.orderBack(nil)
        }
    }

    var hasExternal: Bool { !externalScreens.isEmpty }

    func setExternal(dark: Bool) {
        externalWindows.forEach { $0.orderOut(nil) }
        externalWindows = []
        let screens = externalScreens
        externalDark = dark && !screens.isEmpty
        guard externalDark else { return }
        for screen in screens {
            let window = overlay(
                on: screen, level: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1))
            externalWindows.append(window)
            window.orderFrontRegardless()
        }
    }

    private var externalScreens: [NSScreen] {
        let screens = NSScreen.screens
        let builtIns = screens.filter {
            guard let number = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(number.uint32Value) != 0
        }
        let keeper = builtIns.first ?? screens.first
        return screens.filter { screen in screen !== keeper && !builtIns.contains(where: { $0 === screen }) }
    }

    private func overlay(on screen: NSScreen, level: NSWindow.Level) -> NSWindow {
        let window = UtilityOverlay(
            contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = level
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return window
    }
}

private final class UtilityOverlay: NSWindow {
    override var canBecomeKey: Bool { level == .screenSaver }
}

enum UtilitySheet: String, Identifiable {
    case diagnostics, network, thermal
    var id: String { rawValue }
}

struct UtilityActions: View {
    @EnvironmentObject private var state: Workspace
    @EnvironmentObject private var monitor: Monitor
    @ObservedObject var screens: ScreenTools

    var body: some View {
        Menu {
            if monitor.awake { Button("结束常亮") { monitor.setAwake(nil) } }
            ForEach([15, 30, 60, 120], id: \.self) { minutes in
                Button("\(minutes) 分钟") { monitor.setAwake(minutes) }
            }
        } label: {
            Label(monitor.awake ? "屏幕常亮中" : "保持常亮", systemImage: "cup.and.saucer")
        }

        Button {
            screens.startCleaning()
        } label: {
            Label("清洁屏幕", systemImage: "paintbrush")
        }
        if screens.hasExternal {
            Button {
                screens.setExternal(dark: !screens.externalDark)
            } label: {
                Label(screens.externalDark ? "恢复外屏显示" : "遮黑外接屏幕", systemImage: "display.2")
            }
        }
        FanMenu(controller: monitor.fanControl)
        Button {
            screens.setDesktop(hidden: !screens.desktopHidden)
        } label: {
            Label(screens.desktopHidden ? "恢复桌面图标" : "隐藏桌面图标", systemImage: "rectangle.on.rectangle")
        }

        Divider()
        Button {
            state.utility = .network
        } label: {
            Label("网络与测速", systemImage: "network")
        }
        Button {
            state.navigate(.ai)
        } label: {
            Label("AI 工具清理", systemImage: "moon")
        }
        Button {
            state.utility = .diagnostics
        } label: {
            Label("运行诊断", systemImage: "stethoscope")
        }

        Divider()
        SettingsLink { Label("设置", systemImage: "gearshape") }
        Button {
            state.appsTab = 1
            state.navigate(.apps)
        } label: {
            Label("检查软件更新", systemImage: "arrow.clockwise")
        }
        Button {
            state.about = true
        } label: {
            Label("关于 Disk Monster", systemImage: "info.circle")
        }
    }
}

struct UtilityDetails: View {
    let mode: UtilitySheet
    @EnvironmentObject private var monitor: Monitor
    @Environment(\.dismiss) private var dismiss
    @State private var quality: String?
    @State private var running = false

    private var title: String { mode == .diagnostics ? "运行诊断" : mode == .network ? "网络与测速" : "温度与风扇" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title2.weight(.semibold))
                Spacer()
                Close { dismiss() }
            }
            if mode == .network {
                LabeledContent("连接", value: monitor.interface)
                LabeledContent("下载", value: bytes(Int64(monitor.download)) + "/s")
                LabeledContent("上传", value: bytes(Int64(monitor.upload)) + "/s")
                NetworkMeter(metric: monitor.metrics[5]).frame(height: 104)
                Text("测速会连接 Apple 的测试服务器并使用网络流量。").font(.caption).foregroundStyle(.secondary)
                Button(running ? "测速中…" : "运行 macOS 网络测速") {
                    running = true
                    Task {
                        let result = await execute("/usr/bin/networkQuality", ["-s"], timeout: 40)
                        quality = result.output.isEmpty ? "测速未返回数据" : result.output
                        running = false
                    }
                }.disabled(running)
                if let quality {
                    ScrollView {
                        Text(quality).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                }
            } else {
                ForEach(readings, id: \.0) { key, value in LabeledContent(key, value: value) }
                if mode == .thermal {
                    FanModePicker(controller: monitor.fanControl)
                    FanStatusText(controller: monitor.fanControl)
                    Text("降温按温度加速。降温和强冷最长运行 15 分钟。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("复制诊断摘要") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(
                            readings.map { "\($0.0)  \($0.1)" }.joined(separator: "\n"), forType: .string)
                    }
                }
            }
        }.padding(23).frame(width: 460)
            .onAppear { monitor.watch(true) }.onDisappear { monitor.watch(false) }
    }

    private var readings: [(String, String)] {
        let thermal: [(String, String)] = [
            ("系统热状态", monitor.thermal), ("CPU 温度", monitor.sensors.cpu.map { "\(Int($0)) °C" } ?? "未提供读数"),
            ("GPU 温度", monitor.sensors.gpu.map { "\(Int($0)) °C" } ?? "未提供读数"),
            (
                "风扇转速",
                monitor.sensors.fans.isEmpty
                    ? "未提供读数" : monitor.sensors.fans.map { "\(Int($0)) RPM" }.joined(separator: " / ")
            ),
        ]
        if mode == .thermal { return thermal }
        return [
            ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
            ("设备", monitor.chip),
            ("CPU", "\(Int(monitor.cpu))%"),
            ("内存", bytes(Int64(monitor.sample.used)) + " / " + bytes(Int64(monitor.ram))),
            ("可用空间", bytes(monitor.free)),
            ("当前进程", String(monitor.usage.count)),
        ] + thermal
    }
}

struct ActivityTotals: Codable {
    var bytes: Int64 = 0
    var apps = 0

    static func load() -> Self {
        guard let data = UserDefaults.standard.data(forKey: "operationTotals"),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self() }
        return value
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "operationTotals")
    }
}
