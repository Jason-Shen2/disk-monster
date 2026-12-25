import QuickLook
import SwiftUI

enum Page: Int, CaseIterable, Identifiable {
    case clean, disk, ai, apps, optimize, status

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .clean: return L10n.tr("nav.clean")
        case .disk: return L10n.tr("nav.disk")
        case .ai: return L10n.tr("nav.ai")
        case .apps: return L10n.tr("nav.apps")
        case .optimize: return L10n.tr("nav.optimize")
        case .status: return L10n.tr("nav.status")
        }
    }

    var hint: String {
        switch self {
        case .clean: return L10n.tr("nav.clean.hint")
        case .disk: return L10n.tr("nav.disk.hint")
        case .ai: return L10n.tr("nav.ai.hint")
        case .apps: return L10n.tr("nav.apps.hint")
        case .optimize: return L10n.tr("nav.optimize.hint")
        case .status: return L10n.tr("nav.status.hint")
        }
    }

    var symbol: String {
        switch self {
        case .clean: return "sparkles"
        case .disk: return "chart.pie.fill"
        case .ai: return "cpu"
        case .apps: return "square.grid.2x2.fill"
        case .optimize: return "wrench.and.screwdriver.fill"
        case .status: return "waveform.path.ecg"
        }
    }

    var tint: Color {
        switch self {
        case .clean: return MonsterTheme.amber
        case .disk: return MonsterTheme.sky
        case .ai: return MonsterTheme.violet
        case .apps: return MonsterTheme.coral
        case .optimize: return MonsterTheme.mint
        case .status: return MonsterTheme.mint
        }
    }

    static let storageGroup: [Page] = [.clean, .disk, .ai]
    static let systemGroup: [Page] = [.apps, .optimize, .status]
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
    @StateObject private var l10n = LocalizationStore.shared

    var body: some Scene {
        Window("Disk Monster", id: "main") {
            MainScreen()
                .background(BarInstaller(controller: statusBar))
                .environmentObject(workspace)
                .environmentObject(monitor)
                .environmentObject(l10n)
                .frame(minWidth: 1020, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 780)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(L10n.tr("about.menu")) { workspace.about = true }
                Button(L10n.tr("updater.button")) {
                    workspace.about = true
                    Task { await AppUpdater.shared.check() }
                }
            }
            CommandMenu(L10n.tr("about.goto")) {
                ForEach(Page.allCases) { page in
                    Button(page.label) { workspace.navigate(page) }
                        .keyboardShortcut(KeyEquivalent(Character(String(page.id + 1))))
                }
            }
        }
        Settings {
            Preferences()
                .environmentObject(workspace)
                .environmentObject(l10n)
                .preferredColorScheme(.dark)
        }
    }
}

struct MainScreen: View {
    @EnvironmentObject var state: Workspace
    @EnvironmentObject var l10n: LocalizationStore
    @State private var targeted = false

    var body: some View {
        WorkbenchShell()
            .tint(state.page.tint)
            .quickLookPreview($state.preview)
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(MonsterTheme.sky, lineWidth: 3)
                        .padding(8)
                        .overlay {
                            Label(L10n.tr("disk.quick.folder.desc"), systemImage: "folder.badge.plus")
                                .font(.headline)
                                .padding(.horizontal, 20)
                                .padding(.vertical, 14)
                                .background(.regularMaterial, in: Capsule())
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
                "处理结果",
                isPresented: Binding(get: { state.message != nil }, set: { if !$0 { state.message = nil } })
            ) {
                Button("好") {}
            } message: {
                Text(state.message ?? "")
            }
    }
}

private struct WorkbenchShell: View {
    @EnvironmentObject private var state: Workspace
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var l10n: LocalizationStore

    var body: some View {
        HStack(spacing: 0) {
            SidebarPanel()
                .frame(width: 228)
                .background(MonsterTheme.sidebar)
                .overlay(alignment: .trailing) {
                    Rectangle().fill(MonsterTheme.border).frame(width: 1)
                }

            ZStack {
                MonsterTheme.canvas.ignoresSafeArea()
                Group {
                    switch state.page {
                    case .clean:
                        if state.details {
                            Results(scan: state.clean, isAI: false)
                        } else {
                            Landing(scan: state.clean)
                        }
                    case .disk:
                        DiskView(model: state.disk)
                    case .ai:
                        Results(scan: state.ai, isAI: true)
                    case .apps:
                        AppsView(scan: state.apps)
                    case .optimize:
                        OptimizeView(model: state.maintenance)
                    case .status:
                        Dashboard()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .ignoresSafeArea(.all, edges: .top)
    }
}

private struct SidebarPanel: View {
    @EnvironmentObject private var state: Workspace
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var l10n: LocalizationStore

    private var sidebarMood: MonsterMood {
        if state.clean.busy || state.disk.busy || state.ai.busy { return .scanning }
        if state.page == .ai { return .ai }
        if state.page == .optimize { return .tuning }
        if state.page == .disk { return .explorer }
        if state.page == .status { return monitor.score >= 70 ? .healthy : .busy }
        if state.clean.finished && state.clean.total > 0 { return .hungry }
        return .ready
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand header (leaves room for macOS traffic lights)
            HStack(spacing: 10) {
                MonsterMascot(mood: sidebarMood, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(L10n.tr("app.name"))
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    Text(L10n.tr("app.subtitle"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 42)
            .padding(.bottom, 18)

            // Navigation groups
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    navSection(title: L10n.tr("sidebar.group.storage"), pages: Page.storageGroup)
                    navSection(title: L10n.tr("sidebar.group.system"), pages: Page.systemGroup)
                }
                .padding(.horizontal, 12)
            }

            Spacer(minLength: 8)

            // Live storage card
            SidebarStorageCard()
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            Divider().overlay(MonsterTheme.border)

            // Bottom utility bar
            HStack(spacing: 4) {
                Menu {
                    UtilityActions(screens: state.screens)
                } label: {
                    Label(L10n.tr("sidebar.quick_actions"), systemImage: "bolt.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help(L10n.tr("sidebar.quick_actions"))

                Spacer()

                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("sidebar.settings"))

                Button {
                    state.about = true
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .padding(.leading, 6)
                .help(L10n.tr("sidebar.about"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func navSection(title: String, pages: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

            ForEach(pages) { item in
                let active = state.page == item
                Button {
                    state.navigate(item)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(active ? item.tint : .secondary)
                            .frame(width: 20)
                        Text(item.label)
                            .font(.system(size: 13, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .primary : .secondary)
                        Spacer()
                        if let badge = badgeText(for: item) {
                            Text(badge)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(item.tint.opacity(0.18), in: Capsule())
                                .foregroundStyle(item.tint)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        active ? item.tint.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? item.tint.opacity(0.28) : Color.clear, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(item.hint)  ⌘\(item.id + 1)")
            }
        }
    }

    private func badgeText(for page: Page) -> String? {
        switch page {
        case .clean where state.clean.finished && state.clean.total > 0:
            return bytes(state.clean.total)
        case .status where monitor.score > 0:
            return "\(monitor.score)"
        default:
            return nil
        }
    }
}

private struct SidebarStorageCard: View {
    @EnvironmentObject private var state: Workspace
    @EnvironmentObject private var monitor: Monitor
    @EnvironmentObject private var l10n: LocalizationStore

    private var stats: (free: Int64, total: Int64, ratio: Double) {
        let root = URL(fileURLWithPath: "/")
        let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let free = values?.volumeAvailableCapacityForImportantUsage ?? 0
        let used = max(0, total - free)
        let ratio = total > 0 ? min(1, max(0, Double(used) / Double(total))) : 0
        return (free, total, ratio)
    }

    var body: some View {
        let info = stats
        Button {
            state.navigate(.disk)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label(L10n.tr("sidebar.storage.title"), systemImage: "internaldrive")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(Int(round(info.ratio * 100)))%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(info.ratio > 0.85 ? MonsterTheme.coral : MonsterTheme.amber)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: info.ratio > 0.85
                                        ? [MonsterTheme.amber, MonsterTheme.coral]
                                        : [MonsterTheme.sky, MonsterTheme.amber],
                                    startPoint: .leading, endPoint: .trailing
                                )
                            )
                            .frame(width: max(6, geo.size.width * info.ratio))
                    }
                }
                .frame(height: 6)
                Text(L10n.tr("sidebar.storage.available", bytes(info.free), bytes(info.total)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(11)
            .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(MonsterTheme.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
