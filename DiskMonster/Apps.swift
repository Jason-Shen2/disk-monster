import ServiceManagement
import SwiftUI

struct AppInfo {
    var name: String
    var bundleID: String
    var version: String
    var installed: Date
    var used: Date?
    var feed: URL?
    init(_ url: URL) {
        let bundle = Bundle(url: url)
        name = url.deletingPathExtension().lastPathComponent
        bundleID = bundle?.bundleIdentifier ?? ""
        version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        installed = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        if let meta = MDItemCreate(nil, url.path as CFString) {
            used = MDItemCopyAttribute(meta, kMDItemLastUsedDate) as? Date
        }
        if let path = bundle?.object(forInfoDictionaryKey: "SUFeedURL") as? String, let remote = URL(string: path),
            remote.scheme == "https"
        {
            feed = remote
        }
    }
    func leftovers(app: Entry) -> [Entry] {
        AppRule.leftovers(bundleID: bundleID, appPath: app.id)
    }
}

struct AppIcon: View {
    var url: URL
    var size: CGFloat = 32
    var body: some View {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
    }
}
struct AppsView: View {
    @ObservedObject var scan: Scan
    @EnvironmentObject var state: Workspace
    @State private var sort = 3
    @State private var reverse = false
    @State private var query = ""
    @State private var details = [String: AppInfo]()
    @State private var loading = Set<String>()
    @State private var searching = false
    var headings: [String] {
        [
            L10n.bi("名称", "Name"),
            L10n.bi("App 大小", "Size"),
            L10n.bi("最近使用", "Last Used"),
            L10n.bi("安装日期", "Installed"),
        ]
    }
    var visible: [Entry] {
        let filtered = scan.entries.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let items = filtered.sorted { a, b in
            switch sort {
            case 0: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case 1: return a.size > b.size
            case 2: return (details[a.id]?.used ?? .distantPast) > (details[b.id]?.used ?? .distantPast)
            default: return (details[a.id]?.installed ?? .distantPast) > (details[b.id]?.installed ?? .distantPast)
            }
        }
        return reverse ? items.reversed() : items
    }
    var selected: [Entry] {
        var seen = Set<String>()
        return scan.entries.flatMap { [$0] + (state.extras[$0.id] ?? []) }.filter {
            state.appSelection.contains($0.id) && Safety.canTrash($0, protected: state.protected)
                && seen.insert($0.id).inserted
        }
    }
    func refresh() {
        state.appSelection = []
        state.extras = [:]
        state.expanded = []
        scan.start(.apps)
    }
    func expand(_ item: Entry, _ info: AppInfo) {
        state.expanded.insert(item.id)
        if state.extras[item.id] == nil && loading.insert(item.id).inserted {
            Task {
                let files = await Task.detached(priority: .utility) { info.leftovers(app: item) }.value
                state.extras[item.id] = files
                loading.remove(item.id)
            }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Picker("", selection: $state.appsTab) {
                    Text(L10n.tr("apps.tab.uninstall")).tag(0)
                    Text(L10n.tr("apps.tab.updates")).tag(1)
                    Text(L10n.tr("apps.tab.startup")).tag(2)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                if state.appsTab == 0 {
                    RuleCatalogButton()
                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help("重新扫描")
                    Spacer()
                    if searching {
                        TextField("搜索应用", text: $query).textFieldStyle(.roundedBorder).frame(width: 160)
                    }
                    ForEach(headings.indices, id: \.self) { index in
                        Button(headings[index] + (sort == index ? (reverse ? " ↑" : " ↓") : "")) {
                            reverse = sort == index ? !reverse : false
                            sort = index
                        }.foregroundStyle(.white.opacity(index == sort ? 1 : 0.62))
                    }
                    Button {
                        searching.toggle()
                        query = ""
                    } label: {
                        Image(systemName: searching ? "xmark.circle.fill" : "magnifyingglass")
                    }.help("搜索")
                } else {
                    Spacer()
                }
            }.font(.system(size: 11)).buttonStyle(.plain).padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 12)
            if state.appsTab == 2 {
                Startup()
            } else if scan.busy {
                Busy(scan: scan)
            } else if state.appsTab == 1 {
                Updates(apps: scan.entries, info: details)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        Text(
                            L10n.bi(
                                "已安装 App   \(scan.entries.count) 个   ·   \(bytes(scan.total))",
                                "Installed Apps   \(scan.entries.count)   ·   \(bytes(scan.total))"
                            )
                        ).font(.caption)
                            .foregroundStyle(.secondary).padding(.leading, 14)
                        ForEach(visible) { item in
                            if let info = details[item.id] { row(item, info) }
                        }
                    }.padding(.horizontal, 20)
                }
                HStack {
                    ForEach(selected.filter(\.app).prefix(5)) { item in AppIcon(url: item.url, size: 21) }
                    Text(
                        L10n.bi(
                            "\(selected.count) 项 · \(bytes(selected.reduce(0){$0+$1.size}))",
                            "\(selected.count) selected · \(bytes(selected.reduce(0){$0+$1.size}))"
                        )
                    )
                    if !selected.isEmpty {
                        Button(L10n.tr("results.clear_selection")) { state.appSelection = [] }.buttonStyle(.plain)
                            .foregroundStyle(Page.apps.tint)
                    }
                    Spacer()
                    Button(L10n.bi("移除 \(selected.count) 项", "Remove \(selected.count)")) { state.pending = selected }
                        .buttonStyle(Primary(accent: MonsterTheme.coral)).disabled(selected.isEmpty)
                        .opacity(selected.isEmpty ? 0.45 : 1)
                }.padding(.horizontal, 20).frame(height: 68)
            }
        }.onAppear { if !scan.finished && !scan.busy { refresh() } }
            .task(id: scan.entries.map(\.id)) {
                let entries = scan.entries
                let data = await Task.detached(priority: .utility) {
                    Dictionary(uniqueKeysWithValues: entries.map { ($0.id, AppInfo($0.url)) })
                }.value
                if !Task.isCancelled { details = data }
            }
    }
    func row(_ item: Entry, _ info: AppInfo) -> some View {
        let open = state.expanded.contains(item.id)
        let allowed = Safety.canTrash(item, protected: state.protected)
        return VStack(spacing: 0) {
            HStack {
                Button {
                    if open { state.expanded.remove(item.id) } else { expand(item, info) }
                } label: {
                    HStack(spacing: 12) {
                        AppIcon(url: item.url)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(info.name).fontWeight(.medium)
                            HStack {
                                Text("\(info.version)  ·  \(bytes(item.size))")
                                if let date = info.used {
                                    Text(date, style: .relative)
                                    Text("前使用")
                                }
                                if sort == 3 && info.installed != .distantPast {
                                    Text("·  " + info.installed.formatted(date: .numeric, time: .omitted))
                                }
                            }.font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !allowed {
                            Text(item.policy?.kind == .vendor ? "使用自带卸载器" : "受保护").foregroundStyle(.secondary)
                        }
                        if open { Image(systemName: "chevron.up").font(.caption) }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                Toggle(
                    "",
                    isOn: Binding(
                        get: { state.appSelection.contains(item.id) && allowed },
                        set: { on in
                            if on {
                                state.appSelection.insert(item.id)
                                expand(item, info)
                            } else {
                                state.appSelection.remove(item.id)
                                for file in state.extras[item.id] ?? [] { state.appSelection.remove(file.id) }
                            }
                        })
                ).labelsHidden().disabled(!allowed).accessibilityLabel("选择 " + info.name)
            }.padding(.horizontal, 14).frame(height: 55)
                .contextMenu {
                    Button("在访达中显示") { item.url.reveal() }
                    Button("打开") { NSWorkspace.shared.open(item.url) }
                }
            if open {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle").foregroundStyle(Page.apps.tint)
                    Text(item.hint.isEmpty ? "仅按应用标识查找关联文件。请核实数据归属并提前备份。" : item.hint)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if item.policy?.kind == .vendor {
                        Button("打开应用") { NSWorkspace.shared.open(item.url) }
                    }
                }.padding(.horizontal, 18).padding(.bottom, 8)
                EntryLine(entry: item, selection: $state.appSelection)
                if loading.contains(item.id) { ProgressView().controlSize(.small).padding(6) }
                if let extras = state.extras[item.id], !extras.isEmpty && allowed {
                    ForEach([FilePolicy.Kind.cache, .log, .state, .keep], id: \.self) { kind in
                        let files = extras.filter { $0.policy?.kind == kind }
                        if !files.isEmpty {
                            HStack {
                                Text(kind.rawValue).fontWeight(.semibold)
                                Text(bytes(files.reduce(0) { $0 + $1.size })).monospacedDigit()
                                if kind == .keep { Text("保留本地数据，不计入移除大小") }
                                if kind == .state { Text("移除后可能重置设置或需要重新登录") }
                                Spacer()
                            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.top, 6)
                            ForEach(files) { EntryLine(entry: $0, selection: $state.appSelection) }
                        }
                    }
                }
            }
        }.background(.white.opacity(open ? 0.048 : 0), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct Startup: View {
    struct Item: Identifiable {
        let url: URL
        let status: SMAppService.Status
        var id: String { url.path }
        var label: String {
            switch status {
            case .enabled: return "已启用"
            case .requiresApproval: return "等待授权"
            case .notRegistered: return "未登记"
            case .notFound: return "未找到"
            @unknown default: return "状态未知"
            }
        }
    }

    @State private var files: [Item] = []
    @State private var loading = false
    @State private var query = ""

    nonisolated static func read() -> [Item] {
        [
            home.appendingPathComponent("Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchAgents"),
            URL(fileURLWithPath: "/Library/LaunchDaemons"),
        ].flatMap(children).filter { $0.pathExtension == "plist" && Identity($0)?.link == false }
            .sorted { $0.path < $1.path }.map { Item(url: $0, status: SMAppService.statusForLegacyPlist(at: $0)) }
    }

    private func refresh() async {
        loading = true
        files = await Task.detached(priority: .utility) { Self.read() }.value
        loading = false
    }

    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                TextField(L10n.bi("搜索启动项", "Filter login items"), text: $query).textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button {
                    Task { await refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help(L10n.bi("刷新状态", "Refresh")).disabled(loading)
                Button(L10n.bi("管理登录项与扩展…", "Open System Login Items…")) {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(
                        files.filter {
                            query.isEmpty || $0.url.lastPathComponent.localizedCaseInsensitiveContains(query)
                        }
                    ) { file in
                        HStack {
                            Image(systemName: "gearshape.2")
                            Text(file.url.short).font(.system(size: 12, design: .monospaced)).lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(file.label).font(.caption).foregroundStyle(.secondary).fixedSize()
                            Button("在访达中显示") { file.url.reveal() }
                        }.padding(10).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }.padding(.horizontal, 20).padding(.bottom, 14)
            .task { await refresh() }
    }
}
