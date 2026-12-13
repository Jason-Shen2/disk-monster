import QuickLook
import SwiftUI

enum Page: Int, CaseIterable, Identifiable {
    case clean, apps, optimize, disk, status, ai
    var id: Int { rawValue }
    var label: String { ["清理", "软件", "优化", "分析", "状态", "AI 清理"][id] }
    var planet: String { ["earth_daymap", "mars", "mercury", "jupiter", "sun", "moon"][id] }
    var name: String { ["地球", "火星", "水星", "木星", "太阳", "月亮"][id] }
    var hint: String {
        ["扫描缓存、日志和安装包", "卸载软件、检查更新和管理启动项", "维护系统服务与快速预览", "探索文件夹的空间占用", "实时查看系统资源和进程", "检查 AI 工具的缓存和旧会话"][id]
    }
    var tint: Color { Color(hex: [0x94badc, 0xd29987, 0xc5b6ad, 0xd6af7f, 0x83d3c1, 0x96bad6][id]) }
    var backdrop: LinearGradient {
        let start = [0x29324e, 0x3c201e, 0x3c3937, 0x4b2e19, 0x172a31, 0x24353a][id]
        let end = [0x1e2334, 0x291c1e, 0x282627, 0x2f2118, 0x10191e, 0x1b242a][id]
        return LinearGradient(
            stops: [
                .init(color: Color(hex: start), location: 0),
                .init(color: Color(hex: end), location: self == .status ? 0.85 : 0.51),
            ], startPoint: .top, endPoint: .bottom)
    }
}
extension Color {
    init(hex: Int) {
        self.init(
            .sRGB, red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255)
    }
}
@MainActor final class Workspace: ObservableObject {
    let maintenance = Maintenance()
    @Published var appsTab = 0
    let screens = ScreenTools()
    @Published var utility: UtilitySheet?
    @Published private(set) var totals = ActivityTotals.load()
    @Published var page: Page = .clean
    @Published var about = false
    @Published var preview: URL?
    @Published var details = false
    @Published var pending: [Entry] = []
    @Published var removing = false
    @Published var message: String?
    @Published var diskNotice: String?
    @Published private(set) var undoMoves = [TrashReceipt]()
    @Published var protected: [String] = UserDefaults.standard.stringArray(forKey: "protected") ?? [] {
        didSet { UserDefaults.standard.set(protected, forKey: "protected") }
    }
    let clean = Scan(), ai = Scan(), apps = Scan(), disk = Analyzer()
    @Published var appSelection = Set<String>()
    @Published var extras = [String: [Entry]]()
    @Published var expanded = Set<String>()
    func recordTrash(_ entries: [Entry]) {
        for entry in entries {
            if entry.group == "App" { totals.apps += 1 } else if !entry.group.isEmpty { totals.bytes += entry.size }
        }
        totals.save()
    }
    func navigate(_ target: Page) {
        about = false
        maintenance.details = false
        details = false
        page = target
    }
    func analyze(_ url: URL) {
        disk.go(url)
    }
    func protect(_ url: URL) {
        if protected.contains(url.path) {
            protected.removeAll { $0 == url.path }
        } else {
            protected.append(url.path)
        }
    }
    func remove() { move(pending, fromAnalysis: false) }
    func trashFromAnalysis(_ entries: [Entry]) {
        guard pending.isEmpty, entries.allSatisfy({ $0.group.isEmpty && $0.policy == nil }) else { return }
        move(entries, fromAnalysis: true)
    }
    func undoDiskTrash() {
        guard !removing, !undoMoves.isEmpty else { return }
        let moves = undoMoves
        let paths = protected
        removing = true
        Task {
            let failed = await Task.detached(priority: .userInitiated) {
                moves.filter { receipt in
                    do {
                        try receipt.restore(protected: paths)
                        return false
                    } catch { return true }
                }
            }.value
            undoMoves = failed
            removing = false
            diskNotice = failed.isEmpty ? "已放回 \(moves.count) 项" : "\(failed.count) 项无法放回，请检查废纸篓和原位置"
            disk.restored(moves.map { $0.original })
        }
    }
    private func move(_ entries: [Entry], fromAnalysis: Bool) {
        guard !removing, !entries.isEmpty else { return }
        removing = true
        let paths = protected
        let processes = NSWorkspace.shared.runningApplications
        let running = processes.compactMap(\.bundleURL)
        let runningIDs = Set(processes.compactMap(\.bundleIdentifier))
        DispatchQueue.global(qos: .userInitiated).async {
            var failed = [String]()
            var removed = Set<String>()
            var blocked = Set<String>()
            var receipts = [TrashReceipt]()
            for entry in entries {
                if !Safety.valid(entry, protected: paths)
                    || entry.policy?.inUse(runningIDs) == true
                    || running.contains(where: {
                        $0.inside(entry.url) || ($0.path == entry.policy?.applicationPath)
                    }) || blocked.contains(entry.policy?.applicationPath ?? "")
                {
                    failed.append("\(entry.name) 受保护、正在使用或已变更")
                    if entry.app { blocked.insert(entry.id) }
                    continue
                }
                do {
                    if let dest = try Safety.moveToTrash(entry, protected: paths), fromAnalysis {
                        receipts.append(TrashReceipt(original: entry.url, moved: dest, identity: entry.identity))
                    }
                    removed.insert(entry.id)
                } catch {
                    if entry.app { blocked.insert(entry.id) }
                    failed.append("\(entry.name) · \(error.localizedDescription)")
                }
            }
            let done = removed
            let problems = failed
            let undo = receipts
            DispatchQueue.main.async {
                self.removing = false
                if !fromAnalysis { self.pending = [] }
                self.recordTrash(entries.filter { done.contains($0.id) })
                self.disk.removed(done)
                for scan in [self.clean, self.ai, self.apps] {
                    scan.entries.removeAll { done.contains($0.id) }
                    scan.selected.subtract(done)
                }
                self.appSelection.subtract(done)
                self.extras = self.extras.mapValues { $0.filter { !done.contains($0.id) } }
                if fromAnalysis {
                    if !done.isEmpty {
                        self.diskNotice = "已移入废纸篓 \(done.count) 项"
                        self.undoMoves = undo
                    }
                    if !problems.isEmpty { self.message = problems.prefix(5).joined(separator: "\n") }
                    return
                }
                self.message =
                    "已移入废纸篓 \(done.count) 项。清空废纸篓后才会释放空间。"
                    + (problems.isEmpty
                        ? "" : "\n未处理 \(problems.count) 项\n" + problems.prefix(5).joined(separator: "\n"))
            }
        }
    }
}

@main enum DiskMonsterEntry {
    @MainActor static func main() {
        let args = CommandLine.arguments.dropFirst()
        if args.first == FanWorker.argument {
            exit(FanWorker.run(Array(args.dropFirst())))
        }
        DiskMonsterApp.main()
    }
}

struct DiskMonsterApp: App {
    @StateObject private var workspace = Workspace()
    @StateObject private var monitor = Monitor()
    @StateObject private var statusBar = StatusBarController()
    var body: some Scene {
        Window("Disk Monster", id: "main") {
            MainScreen().background(BarInstaller(controller: statusBar)).environmentObject(workspace)
                .environmentObject(monitor)
                .frame(minWidth: 960, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar).defaultSize(width: 1200, height: 774)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("关于 Disk Monster") { workspace.about = true } }
            CommandMenu("前往") {
                ForEach(Page.allCases) { page in
                    Button(page.label) { workspace.navigate(page) }.keyboardShortcut(
                        KeyEquivalent(Character(String(page.id + 1))))
                }
            }
        }
        Settings { Preferences().environmentObject(workspace).preferredColorScheme(.dark) }

    }
}

struct MainScreen: View {
    @EnvironmentObject var state: Workspace
    @State private var targeted = false
    var body: some View {
        PageLayout()
            .ignoresSafeArea()
            .tint(state.page.tint)
            .quickLookPreview($state.preview)
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 15).strokeBorder(state.page.tint, lineWidth: 3)
                        .overlay {
                            Text("松开以分析文件夹").font(.headline).padding(18).background(.regularMaterial, in: Capsule())
                        }
                        .allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard let folder = urls.first, folder.isFileURL, Identity(folder)?.directory == true else {
                    return false
                }
                state.navigate(.disk)
                state.analyze(folder)
                return true
            } isTargeted: {
                targeted = $0
            }
            .sheet(item: $state.utility) { UtilityDetails(mode: $0) }
            .sheet(isPresented: $state.about) { AboutView() }
            .sheet(isPresented: Binding(get: { !state.pending.isEmpty }, set: { if !$0 { state.pending = [] } })) {
                ConfirmTrash()
            }
            .alert(
                "处理结果", isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })
            ) {
                Button("好") {}
            } message: {
                Text(state.message ?? "")
            }
    }
}

private struct PageLayout: View {
    @EnvironmentObject private var state: Workspace
    @AppStorage("moon") private var moon = true

    private var showNavigation: Bool {
        state.page != .ai && !state.details
    }

    var body: some View {
        VStack(spacing: 0) {
            if showNavigation {
                NavigationBar()
                    .padding(.top, 36)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity)
            }
            Group {
                switch state.page {
                case .clean:
                    if state.details {
                        Results(scan: state.clean, isAI: false)
                    } else {
                        Landing(scan: state.clean)
                            .overlay(alignment: .topTrailing) {
                                if moon {
                                    Button {
                                        state.navigate(.ai)
                                    } label: {
                                        Globe(.ai, size: 32)
                                    }
                                    .buttonStyle(.plain).help("AI 清理与维护  ⌘6")
                                    .accessibilityLabel("AI 清理与维护")
                                    .padding(.top, 4).padding(.trailing, 100)
                                }
                            }
                    }
                case .apps: AppsView(scan: state.apps)
                case .optimize: OptimizeView(model: state.maintenance)
                case .disk: DiskView(model: state.disk)
                case .status: Dashboard()
                case .ai: Results(scan: state.ai, isAI: true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background { state.page.backdrop.ignoresSafeArea() }
    }
}

struct NavigationBar: View {
    @EnvironmentObject var state: Workspace
    @Namespace private var active
    @Environment(\.accessibilityReduceMotion) var reduce

    // A menu label can use the underlying NSImage's natural size instead of SwiftUI sizing.
    private static let menuIcon = NSImage(size: NSSize(width: 28, height: 28), flipped: false) { rect in
        NSBezierPath(ovalIn: rect).addClip()
        NSColor(calibratedRed: 0.984, green: 0.976, blue: 0.953, alpha: 1).setFill()
        rect.fill()
        Mark.icon.draw(in: rect.insetBy(dx: -2, dy: -2))
        return true
    }

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                UtilityActions(screens: state.screens)
            } label: {
                Image(nsImage: Self.menuIcon).accessibilityLabel("快捷操作")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .frame(width: 42, height: 36).help("快捷操作")

            ForEach(Page.allCases.prefix(5)) { item in
                let on = state.page == item
                Button {
                    withAnimation(reduce ? nil : .snappy(duration: 0.26)) { state.navigate(item) }
                } label: {
                    Text(item.label).font(.system(size: 12, weight: on ? .bold : .medium))
                        .foregroundStyle(on ? .black : .white.opacity(0.78)).frame(width: 70, height: 36)
                        .background {
                            if on {
                                Capsule().fill(.white).shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                                    .matchedGeometryEffect(id: "active", in: active)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain).help("\(item.hint)  ⌘\(item.id+1)")
            }
        }.frame(height: 36).padding(4).background(.white.opacity(0.067), in: Capsule()).overlay(
            Capsule().strokeBorder(.white.opacity(0.065)))
    }
}
