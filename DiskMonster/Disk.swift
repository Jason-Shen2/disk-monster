import SwiftUI
import UniformTypeIdentifiers

struct Tile: Identifiable {
    let id: Int
    let files: [DiskItem]
    var size: Int64 { files.reduce(0) { $0 + $1.size } }
    var title: String { files.count == 1 ? files[0].name : "\(files.count) 项" }
    var color: Color {
        if files.count > 1 { return Color(hex: 0x978572) }
        return Color(
            hex: [
                0xa47b65, 0xaf7e45, 0xc06641, 0xa67049, 0x926849, 0x968573, 0x66574a, 0x897263, 0x995f45, 0x7e6e58,
            ][id % 10])
    }
    static func make(_ entries: [DiskItem]) -> [Tile] {
        if entries.isEmpty { return [] }
        let total = entries.reduce(Int64(0)) { $0 + $1.size }
        let count = max(1, entries.prefix(11).prefix { $0.size > total / 32 }.count)
        var tiles = entries.prefix(count).enumerated().map { Tile(id: $0.offset, files: [$0.element]) }
        if entries.count > count { tiles.append(Tile(id: count, files: Array(entries.dropFirst(count)))) }
        return tiles
    }
}

enum TreeLayout {
    static func rectangles(_ weights: [Double], in box: CGRect) -> [CGRect] {
        guard !weights.isEmpty else { return [] }
        // Greedily add siblings to a strip while doing so improves its worst aspect ratio.
        let total = weights.reduce(0, +)
        let scale = box.width * box.height / max(total, 0.00000001)
        let areas = weights.map { total > 0 ? $0 * scale : box.width * box.height / Double(weights.count) }
        var remaining = box
        var cursor = 0
        var result: [CGRect] = []
        while cursor < areas.count {
            let vertical = remaining.width >= remaining.height
            let side = vertical ? remaining.height : remaining.width
            var count = 0
            var sum = 0.0
            var worst = Double.infinity
            for i in cursor..<areas.count {
                let next = sum + areas[i]
                let thickness = next / max(0.000001, side)
                let square = thickness * thickness
                let ratio = max(areas[cursor] / max(square, 0.000001), square / max(areas[i], 0.000001))
                if count > 0 && ratio > worst { break }
                sum = next
                worst = ratio
                count += 1
            }
            let width = sum / max(0.000001, side)
            let halves = remaining.divided(atDistance: width, from: vertical ? .minXEdge : .minYEdge)
            var strip = halves.slice
            for i in cursor..<(cursor + count) {
                let piece = strip.divided(
                    atDistance: areas[i] / max(0.000001, width), from: vertical ? .minYEdge : .minXEdge)
                result.append(i == cursor + count - 1 ? strip : piece.slice)
                strip = piece.remainder
            }
            remaining = halves.remainder
            cursor += count
        }
        return result
    }
}

extension DiskItem {
    var explanation: String? {
        if let rule = AppRule.catalog.first(where: {
            $0.ids.contains(name) || $0.engine == name || $0.browser == name
        }) {
            return rule.advice
        }
        if let note = [
            "/Users": "本机各账户的个人文件夹，进入自己的账户查看文稿和下载内容。",
            "/Users/Shared": "账户之间共享的文件，更改也会影响其他使用者。",
            "/Library": "所有账户共用的应用数据、驱动和设置。",
            "/System": "macOS 系统文件，受系统保护。",
            "/private": "系统服务数据、日志和临时文件，建议交给系统管理。",
            "/private/tmp": "临时工作文件，运行中的程序可能正在使用。",
            "/opt": "Homebrew 等工具安装的程序和依赖，建议用原包管理器卸载。",
            "/Applications": "所有用户可用的应用。卸载时可在软件页核对附属文件。",
        ][id] {
            return note
        }
        if let owner, name.contains(".") && !name.hasPrefix(".") {
            return "\(owner) 的本地数据。移除前请先检查是否有未同步的文稿或设置。"
        }
        return [
            "Documents": "个人文稿。使用 iCloud 时移除也会同步到其他设备。",
            "Desktop": "桌面上的文件，可能由 iCloud 同步。",
            "Pictures": "照片图库和图片原件，建议先在照片中检查。",
            "Movies": "视频和剪辑工程，可能包含原始素材。",
            "Music": "音乐资料库、本地音频和下载内容。",
            "Preferences": "应用偏好设置，移除可能使应用恢复默认设置。",
            "Mail": "邮件、附件与离线邮箱，本地邮箱可能没有服务器副本。",
            "Messages": "信息历史记录及附件，删除可能影响所有同步设备。",
            "CoreSimulator": "模拟器设备、运行时和测试数据，建议从 Xcode 管理。",
            "iOS DeviceSupport": "调试真机所需的符号和支持文件。",
            "pnpm": "多个项目共用的依赖存储，请用 pnpm 管理。",
            ".gradle": "Gradle 依赖、配置与构建缓存，可能含凭据。",
            ".npm": "npm 包缓存和命令日志，清理后可能需要重新下载。",
            ".cargo": "Rust 工具、依赖索引和配置，可能含有本地安装的程序。",
            ".docker": "Docker 配置与本地数据，建议通过 Docker 管理镜像和卷。",
            ".claude": "Claude Code 项目、会话和配置，可在 AI 清理页逐项检查。",
            "Library": "个人资源库保存应用设置和数据，建议进入子目录逐项检查。",
            "Developer": "Xcode 归档、构建缓存与模拟器。归档和模拟器数据可能是唯一副本。",
            "Application Support": "应用在这里保存数据库、离线内容和个人设置。",
            "Containers": "沙盒应用的文稿与本地数据库，可能包含聊天记录。",
            "Caches": "应用缓存可能需要联网下载或重新编译。请先退出对应应用。",
            "Android": "可能包含 Android SDK 与模拟器数据。",
            "Mobile Documents": "iCloud 云盘内容，删除可能同步到其他设备。",
            "CloudStorage": "第三方云盘目录，文件变更可能同步到其他设备。",
            "Group Containers": "应用与扩展共用的容器，请勿按单个应用的名称删除。",
            "DerivedData": "Xcode 构建产物和索引。移除后需重新编译。",
            "Archives": "Xcode 发布归档，可能包含排查崩溃需要的符号文件。",
            "node_modules": "项目依赖。请确认有锁文件且依赖仍然可下载。",
            ".codex": "Codex 会话、配置和工作树。可在 AI 清理页检查历史会话。",
            ".ollama": "模型文件可能被多个模型共用，请通过模型管理工具操作。",
            ".git": "版本历史与本地分支。移除会丢失未推送的提交。",
            "MobileSync": "iPhone 与 iPad 的本地备份。",
            "Downloads": "安装包也可能与文稿共存，建议先按类型查看。",
            "Logs": "历史诊断记录，正在排查故障时建议保留。",
        ][name]
    }
    var owner: String? {
        switch name {
        case "Developer", "Archives", "DerivedData", "CoreSimulator": return "Xcode"
        case ".codex": return "Codex"
        case ".claude": return "Claude Code"
        case ".ollama": return "Ollama"
        case "MobileSync": return "设备备份"
        default:
            if let rule = AppRule.catalog.first(where: { $0.ids.contains(name) || $0.engine == name }) {
                return rule.displayName
            }
            return nil
        }
    }
}

enum FileGrouping: String, CaseIterable {
    case size = "大小"
    case type = "类型"
    case date = "修改时间"
    func section(_ item: DiskItem) -> String {
        switch self {
        case .type:
            if item.folder { return item.url.pathExtension == "app" ? "应用" : "文件夹" }
            let ext = item.url.pathExtension
            guard !ext.isEmpty else { return "无扩展名" }
            if let type = UTType(filenameExtension: ext) {
                for (kind, name) in [
                    (UTType.image, "图片"), (.movie, "视频"), (.audio, "音频"), (.archive, "压缩包"),
                    (.diskImage, "磁盘映像"), (.pdf, "PDF"), (.text, "文档"),
                ]
                where type.conforms(to: kind) { return name }
            }
            return ext.uppercased()
        case .size:
            if item.size >= 1_000_000_000 { return "1 GB 以上" }
            if item.size >= 100_000_000 { return "100 MB 至 1 GB" }
            if item.size >= 10_000_000 { return "10 至 100 MB" }
            return "10 MB 以下"
        case .date:
            let age = Date().timeIntervalSince(item.modified) / 86400
            return age < 7 ? "最近 7 天" : age < 30 ? "最近 30 天" : age < 365 ? "最近一年" : "一年以前"
        }
    }
}

private enum DiskSort: String, CaseIterable {
    case name = "名称"
    case date = "修改时间"
    case size = "占用"
    func ordered(_ first: DiskItem, _ second: DiskItem) -> Bool {
        switch self {
        case .name: return first.name.localizedStandardCompare(second.name) == .orderedAscending
        case .date: return first.modified > second.modified
        case .size: return DiskWalker.order(first, second)
        }
    }
}

private struct FileGroupSummary: Identifiable {
    let name: String
    let count: Int
    let size: Int64
    var id: String { name }
}

struct DiskView: View {
    @ObservedObject var model: Analyzer
    @EnvironmentObject var state: Workspace
    @State private var hover: String?
    @State private var listMode: Bool?
    @State private var grouping: FileGrouping = .size
    @State private var filter: String?
    @State private var groupedPaths: Set<String>?
    @State private var searching = false
    @FocusState private var focusSearch: Bool
    @State private var groupHover = false
    @State private var tileHover: String?
    @State private var changes = false
    @State private var choosingVolume = false
    @State private var coverage = false
    @State private var sort = DiskSort.size
    @State private var reversed = false
    @State private var query = ""
    var root: URL { model.root }
    var all: [DiskItem] { model.report?.items ?? [] }
    var files: [DiskItem] {
        all.filter {
            (groupedPaths?.contains($0.id) ?? true)
                && (filter == nil || grouping.section($0) == filter)
                && (query.isEmpty || $0.name.localizedStandardContains(query))
        }
    }
    var listing: Bool { listMode ?? (model.report?.mostlyFiles == true) }
    private var groupSummaries: [FileGroupSummary] {
        let itemsByGroup = Dictionary(
            grouping: all.filter { groupedPaths?.contains($0.id) ?? true }, by: grouping.section)
        let summaries = itemsByGroup.map { name, items in
            FileGroupSummary(name: name, count: items.count, size: items.reduce(0) { $0 + $1.size })
        }
        return summaries.sorted { $0.size == $1.size ? $0.name < $1.name : $0.size > $1.size }
    }
    var crumbs: [URL] {
        var result = [root]
        var cursor = root
        while cursor.path != "/" && cursor.pathComponents.count > 1 {
            cursor = cursor.deletingLastPathComponent()
            result.append(cursor)
        }
        return result.reversed()
    }
    func choose() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.directoryURL = root
        picker.prompt = "分析"
        if picker.runModal() == .OK, let url = picker.url { model.go(url) }
    }
    func open(_ file: DiskItem) {
        if file.folder { model.go(file.url) } else { state.preview = file.url }
    }
    func allowed(_ item: DiskItem) -> Bool {
        !item.pending && Safety.canTrash(item.entry, protected: state.protected)
    }
    func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }
    @ViewBuilder func menu(_ file: DiskItem) -> some View {
        if file.folder { Button("打开文件夹") { model.go(file.url) } }
        Button("快速预览") { state.preview = file.url }
        if file.folder { Button("在访达中打开") { NSWorkspace.shared.open(file.url) } }
        Button("在访达中显示") { file.url.reveal() }
        Button("复制路径") { copyPath(file.url) }
        Divider()
        if file.folder { Button("单独重新扫描此文件夹") { model.go(file.url, force: true) } }
        Button(state.protected.contains(file.id) ? "解除保护" : "加入保护清单") { state.protect(file.url) }
        Button(model.selection[file.id] == nil ? "选择" : "取消选择") {
            model.toggle(file, protected: state.protected)
        }.disabled(!allowed(file) && model.selection[file.id] == nil)
        Button("移到废纸篓", role: .destructive) { state.trashFromAnalysis([file.entry]) }
            .disabled(!allowed(file) || state.removing)
    }
    var body: some View {
        Group {
            if let report = model.report, !model.busy || report.total > 0 || report.remaining == 0 {
                GeometryReader { geo in
                    HStack(spacing: 10) {
                        sidebar(report).frame(width: min(228, max(195, geo.size.width * 0.187)))
                        VStack(spacing: 6) {
                            toolbar(report)
                            if model.busy || model.paused { scanProgress(report) }
                            if groupedPaths != nil {
                                HStack {
                                    Label("其他项目（树图合并项）", systemImage: "square.grid.2x2")
                                    Spacer()
                                    Button("返回树图") { returnToMap() }.buttonStyle(.plain)
                                }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6)
                            }
                            if searching {
                                HStack {
                                    TextField("筛选当前目录", text: $query).textFieldStyle(.roundedBorder)
                                        .focused($focusSearch).onSubmit { focusSearch = false }
                                    Button("完成") {
                                        searching = false
                                        query = ""
                                    }.buttonStyle(.plain)
                                }.onExitCommand {
                                    searching = false
                                    query = ""
                                }
                            }
                            if let earlier = model.baseline, model.volume.used - earlier.used >= 1_000_000_000 {
                                growth(earlier, report)
                            }
                            if let error = model.error {
                                Label(error, systemImage: "exclamationmark.triangle").font(.caption)
                                    .foregroundStyle(.secondary).lineLimit(2).frame(
                                        maxWidth: .infinity, alignment: .leading)
                            }
                            if listing { fileList } else { map }
                        }
                    }
                }.padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 12)
            } else {
                landing
            }
        }.onChange(of: root) {
            filter = nil
            listMode = nil
            query = ""
            searching = false
            hover = nil
            tileHover = nil
            groupHover = false
            groupedPaths = nil
            coverage = false
            changes = false
        }
        .sheet(isPresented: $choosingVolume) {
            VolumePicker(analyze: { model.go($0) }, chooseFolder: choose)
        }
        .onChange(of: grouping) { filter = nil }
    }
    var landing: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 18) {
                    MonsterMascot(mood: model.busy ? .scanning : .explorer, size: 132, active: model.busy)

                    if model.busy {
                        VStack(spacing: 8) {
                            Text(L10n.tr("disk.scanning.title"))
                                .font(.system(size: 22, weight: .bold, design: .rounded))
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("正在扫描 " + shortPath(model.livePath ?? root.path))
                                    .lineLimit(1).truncationMode(.middle)
                                Button {
                                    model.cancel()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                }
                                .buttonStyle(.plain).accessibilityLabel("取消扫描")
                            }
                            .font(.callout).foregroundStyle(.secondary)
                        }
                    } else {
                        VStack(spacing: 8) {
                            Text(L10n.tr("disk.hero.title"))
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                            if let error = model.error {
                                Text(error).lineLimit(2).foregroundStyle(MonsterTheme.coral)
                            } else {
                                Text(L10n.tr("disk.hero.subtitle"))
                                    .font(.callout).foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 480)
                            }
                        }

                        Button(model.error == nil ? L10n.tr("disk.action.scan_disk") : L10n.tr("disk.action.rescan")) {
                            if model.error != nil {
                                model.go(root, force: true)
                            } else {
                                model.go(URL(fileURLWithPath: "/", isDirectory: true))
                            }
                        }
                        .buttonStyle(Primary(accent: MonsterTheme.sky))
                        .accessibilityAction(named: "分析个人文件夹") { model.go(home) }
                        .accessibilityAction(named: "选择磁盘") { choosingVolume = true }
                    }
                }
                .padding(.vertical, 34)
                .padding(.horizontal, 28)
                .frame(maxWidth: 680)
                .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(MonsterTheme.border, lineWidth: 1)
                )

                if !model.busy {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        quickTargetCard(
                            icon: "internaldrive.fill",
                            color: MonsterTheme.sky,
                            title: L10n.tr("disk.quick.startup"),
                            subtitle: L10n.tr("disk.quick.startup.desc")
                        ) { model.go(URL(fileURLWithPath: "/", isDirectory: true)) }

                        quickTargetCard(
                            icon: "house.fill",
                            color: MonsterTheme.amber,
                            title: L10n.tr("disk.quick.home"),
                            subtitle: L10n.tr("disk.quick.home.desc")
                        ) { model.go(home) }

                        quickTargetCard(
                            icon: "externaldrive.fill",
                            color: MonsterTheme.mint,
                            title: L10n.tr("disk.quick.volumes"),
                            subtitle: L10n.tr("disk.quick.volumes.desc")
                        ) { choosingVolume = true }

                        quickTargetCard(
                            icon: "folder.badge.plus",
                            color: MonsterTheme.violet,
                            title: L10n.tr("disk.quick.folder"),
                            subtitle: L10n.tr("disk.quick.folder.desc")
                        ) { choose() }
                    }
                    .frame(maxWidth: 680)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            .padding(.top, 52)
            .padding(.bottom, 32)
        }
    }

    private func quickTargetCard(
        icon: String, color: Color, title: String, subtitle: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 38, height: 38)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(MonsterTheme.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    func shortPath(_ path: String) -> String {
        path == "/" ? "整个磁盘" : path.split(separator: "/").suffix(2).joined(separator: "/")
    }
    func toolbar(_ report: DiskReport) -> some View {
        HStack(spacing: 9) {
            if root.path != "/" {
                Button {
                    model.up()
                } label: {
                    Image(systemName: "arrow.up").frame(width: 18, height: 24)
                }.help("上一级文件夹").accessibilityLabel("上一级文件夹")
                    .keyboardShortcut(.upArrow, modifiers: .command)
            }
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(crumbs, id: \.path) { url in
                            if url.path != "/" {
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                            }
                            Button(url.path == "/" ? "整个磁盘" : url.lastPathComponent) {
                                if url.path != root.path {
                                    model.go(url)
                                } else {
                                    filter = nil
                                    query = ""
                                }
                            }.fontWeight(url.path == root.path ? .bold : .medium)
                                .foregroundStyle(.white.opacity(url.path == root.path ? 1 : 0.76))
                                .contextMenu {
                                    Button("在访达中打开") { NSWorkspace.shared.open(url) }
                                    Button("复制路径") { copyPath(url) }
                                    Button("重新扫描") { model.go(url, force: true) }
                                }.id(url.path)
                        }
                    }.frame(height: 26)
                }.frame(height: 26)
                    .onAppear { proxy.scrollTo(root.path, anchor: .trailing) }
                    .onChange(of: root) { proxy.scrollTo(root.path, anchor: .trailing) }
            }.frame(minWidth: 115)
            statusLine(report).fixedSize()
            Button {
                searching.toggle()
                if searching { focusSearch = true } else { query = "" }
            } label: {
                Image(systemName: searching ? "xmark.circle" : "magnifyingglass").frame(width: 20, height: 24)
            }.help(searching ? "关闭筛选" : "搜索当前目录").accessibilityLabel(searching ? "关闭筛选" : "搜索当前目录")
                .keyboardShortcut("f")
            Button(model.multi ? "完成" : "多选") {
                if model.multi { model.finishSelecting() } else { model.beginSelecting() }
            }.fontWeight(.semibold).foregroundStyle(model.multi ? Page.disk.tint : .white)
            Button {
                model.go(root, force: true)
            } label: {
                Image(systemName: "arrow.clockwise").frame(width: 20, height: 24)
            }.help("刷新当前文件夹").accessibilityLabel("刷新当前文件夹").keyboardShortcut("r")
            Menu {
                Button("返回") { model.back() }.keyboardShortcut("[").disabled(
                    root.path == "/" && model.trail.isEmpty)
                Button("前进") { model.forward() }.keyboardShortcut("]").disabled(model.forwardTrail.isEmpty)
                Button("选择磁盘或文件夹…") { choosingVolume = true }
                Button("返回分析首页") { model.showOverview() }
                Divider()
                if root.path != "/" {
                    Button("分析整个磁盘") { model.go(URL(fileURLWithPath: "/", isDirectory: true)) }
                }
                Button(listing ? "显示树图" : "显示列表") {
                    if listing { returnToMap() } else { listMode = true }
                }
                if model.busy { Button("停止扫描") { model.cancel() } }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 20, height: 24)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("浏览选项")
        }.buttonStyle(.plain).font(.system(size: 12)).frame(height: 28).padding(.horizontal, 5)
    }

    private func returnToMap() {
        groupedPaths = nil
        listMode = false
        filter = nil
        hover = nil
        tileHover = nil
        groupHover = false
    }

    func scanProgress(_ report: DiskReport) -> some View {
        HStack(spacing: 7) {
            if model.busy {
                let complete = report.items.count - report.remaining
                if !model.cached && report.remaining > 0 {
                    ProgressView(value: Double(complete), total: Double(report.items.count))
                        .frame(width: 53).tint(Page.disk.tint).accessibilityHidden(true)
                    Text("本层 \(complete)/\(report.items.count)")
                } else {
                    ProgressView().controlSize(.small).scaleEffect(0.7).accessibilityHidden(true)
                }
                Text(model.cached ? "正在更新缓存" : (model.livePath.map(shortPath) ?? "正在刷新"))
                    .lineLimit(1).truncationMode(.middle)
                    .help(model.livePath ?? root.path)
            } else {
                Label("扫描已暂停", systemImage: "pause.circle")
            }
            Spacer(minLength: 3)
            if !model.cached, let scanned = report.scannedEntries {
                Text("已读取 \(scanned.formatted()) 项").monospacedDigit()
            }
            if model.busy, let size = model.expectedSize, size > report.total {
                Text("整体约 " + bytes(size))
            }
            if model.busy {
                Button("停止") { model.cancel() }.buttonStyle(.plain).help("停止扫描并保留已读取的内容")
            } else {
                Button("重新扫描") { model.go(root, force: true) }.buttonStyle(.plain)
            }
        }.font(.caption).foregroundStyle(.white.opacity(0.79)).lineLimit(1).padding(.horizontal, 6)
            .frame(height: 23).background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 5))
    }

    func statusLine(_ report: DiskReport) -> some View {
        HStack(spacing: 6) {
            Text("文件 " + report.prefix + bytes(report.total))
            if report.skipped > 0 {
                Button {
                    coverage.toggle()
                } label: {
                    Image(systemName: "exclamationmark.circle.fill")
                }
                .foregroundStyle(Page.disk.tint).help("\(report.skipped) 处受限，点按查看或重试")
                .accessibilityLabel("读取受限").popover(isPresented: $coverage) { coveragePanel(report) }
            }
            if model.volume.total > 0 {
                Circle().fill(Page.disk.tint).frame(width: 4, height: 4)
                Text("已用 " + bytes(model.volume.used) + " / " + bytes(model.volume.total))
                    .help("可用 " + bytes(max(0, model.volume.total - model.volume.used)))
            }
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.74)).lineLimit(1)
    }

    func coveragePanel(_ report: DiskReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("读取受限").font(.headline)
            Text("这些目录只统计了能读取的部分。带 ≥ 的占用是下限。")
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                ForEach(report.restricted) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.name).lineLimit(1)
                            Text("\(item.skipped) 处受限 · " + item.label).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if item.folder {
                            Button("单独扫描") {
                                coverage = false
                                model.go(item.url, force: true)
                            }
                        }
                    }.padding(.vertical, 4)
                }
            }.frame(maxHeight: 218)
            if report.missing > 0 { Text("\(report.missing) 个条目在读取期间消失或无法识别").font(.caption) }
            Divider()
            HStack {
                Button("完全磁盘访问设置") {
                    if let url = URL(
                        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
                    {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
                Button("重试当前目录") {
                    coverage = false
                    model.go(root, force: true)
                }
            }
        }.padding(16).frame(width: 350)
    }
    func growth(_ baseline: DiskBaseline, _ report: DiskReport) -> some View {
        Button {
            changes.toggle()
        } label: {
            HStack {
                Image(systemName: "chart.line.uptrend.xyaxis")
                Text(
                    "自 " + baseline.date.formatted(date: .abbreviated, time: .omitted) + " 起，宗卷已用空间增加 "
                        + bytes(model.volume.used - baseline.used))
                Spacer()
                Text("查看当前目录变化")
                Image(systemName: "chevron.down")
            }.font(.callout).foregroundStyle(Page.disk.tint).padding(.horizontal, 6)
        }.buttonStyle(.plain).popover(isPresented: $changes) {
            VStack(alignment: .leading, spacing: 10) {
                Text("空间增长详情").font(.headline)
                Text("比较两次均已完整测量的项目。宗卷还包括未归类数据和快照。")
                    .font(.caption).foregroundStyle(.secondary)
                let owners = baseline.growthByOwner(in: report)
                let rows = baseline.changes(in: report)
                if rows.isEmpty && owners.isEmpty {
                    Text("暂无可比较的增长项目")
                } else {
                    ScrollView {
                        if !owners.isEmpty {
                            Text("应用与已知数据位置").font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(owners, id: \.path) { row in
                            growthRow(row.label, row.growth, path: row.path) {
                                model.go(URL(fileURLWithPath: row.path, isDirectory: true))
                            }
                        }
                        if !rows.isEmpty {
                            Text("当前目录的直接子项").font(.caption.bold()).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(rows.indices, id: \.self) { i in
                            let item = rows[i].0
                            growthRow(item.name, rows[i].1, path: item.id) { open(item) }
                        }
                    }.frame(height: 200)
                }
            }.padding().frame(width: 390)
        }
    }
    func growthRow(_ name: String, _ amount: Int64, path: String, action: @escaping () -> Void) -> some View {
        Button {
            changes = false
            action()
        } label: {
            HStack {
                Text(name).lineLimit(1)
                Spacer()
                Text("+" + bytes(amount)).monospacedDigit()
                Image(systemName: "chevron.right")
            }.padding(5).contentShape(Rectangle())
        }.buttonStyle(.plain).help(path)
    }

    func itemInfo(_ item: DiskItem, report: DiskReport) -> String {
        let share =
            report.total > 0
            ? " · " + (Double(item.size) / Double(report.total)).formatted(.percent.precision(.fractionLength(0)))
            : ""
        var lines = [item.name + " · " + rowSize(item) + share, item.explanation ?? item.url.short]
        if item.containsSharedStorage == true {
            lines.append("共享数据在本次扫描中只计入一次。移除其中一个文件后，实际释放空间可能更少。")
        }
        return lines.joined(separator: "\n")
    }

    func sidebar(_ report: DiskReport) -> some View {
        VStack(spacing: 10) {
            Button {
                choosingVolume = true
            } label: {
                let ratio = model.volume.total > 0 ? Double(model.volume.used) / Double(model.volume.total) : 0
                DiskVolumeBadge(usedRatio: ratio, accent: MonsterTheme.sky, size: 88)
            }.buttonStyle(.plain).help("选择磁盘或文件夹").accessibilityLabel("选择磁盘或文件夹")
            Text(
                "\(all.count) 项 · " + report.prefix
                    + bytes(all.reduce(0) { $0 + $1.size })
            )
            .font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
            HStack {
                if model.cached {
                    Text("缓存于 " + report.updated.formatted(date: .omitted, time: .shortened))
                } else if model.paused {
                    Text("已暂停")
                }
            }.font(.caption).foregroundStyle(.secondary).frame(height: 14)
            HStack(spacing: 13) {
                Button("当前目录") {
                    model.largest = false
                    model.reviewing = false
                }
                .foregroundStyle(.white.opacity(model.largest || model.reviewing ? 0.6 : 1))
                if model.reviewing {
                    Text("已选")
                } else {
                    Button("最大文件") { model.largest = true }
                        .foregroundStyle(.white.opacity(model.largest ? 1 : 0.6))
                }
                Spacer()
            }.buttonStyle(.plain).font(.system(size: 12, weight: .semibold))
            if model.reviewing {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(model.selection.values.sorted { $0.size > $1.size }) { item in
                            Button {
                                model.selection.removeValue(forKey: item.id)
                                if model.selection.isEmpty { model.reviewing = false }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "checkmark.square.fill").foregroundStyle(Page.disk.tint)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name).lineLimit(1)
                                        HStack {
                                            Text(item.url.deletingLastPathComponent().short).truncationMode(.middle)
                                            Spacer(minLength: 2)
                                            Text(bytes(item.size))
                                        }.lineLimit(1).font(.caption).foregroundStyle(.secondary)
                                    }
                                }.padding(5).frame(height: 48)
                            }.buttonStyle(PanelButton()).help(item.url.path).accessibilityLabel("取消选择 " + item.name)
                        }
                    }
                }
            } else if listing && !model.largest {
                Picker("分组", selection: $grouping) {
                    ForEach(FileGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                ScrollView {
                    LazyVStack(alignment: .leading) {
                        Button("全部项目") { filter = nil }.buttonStyle(.plain).padding(.vertical, 5)
                        ForEach(groupSummaries) { group in
                            Button {
                                filter = group.name
                            } label: {
                                HStack(alignment: .top) {
                                    Text(group.name)
                                    Spacer()
                                    VStack(alignment: .trailing) {
                                        Text(bytes(group.size)).monospacedDigit()
                                        Text("\(group.count) 项").font(.caption)
                                    }.foregroundStyle(.secondary)
                                }
                                .padding(7).background(
                                    .white.opacity(filter == group.name ? 0.1 : 0),
                                    in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            } else {
                let sideItems = model.largest ? report.largest : files
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(sideItems) { item in row(item, full: false).id(item.id) }
                            if sideItems.isEmpty {
                                Text(model.busy ? "正在查找…" : "没有可显示的项目").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.id(model.largest ? "large" : root.path)
                        .onChange(of: tileHover) {
                            if let id = tileHover, !model.largest { proxy.scrollTo(id) }
                        }
                }
            }
            if !model.selection.isEmpty {
                selectionBar
            } else if let notice = state.diskNotice {
                HStack {
                    Text(notice).lineLimit(2)
                    Spacer()
                    if !state.undoMoves.isEmpty {
                        Button("撤销") { state.undoDiskTrash() }.buttonStyle(.plain).foregroundStyle(Page.disk.tint)
                    }
                    Button {
                        state.diskNotice = nil
                    } label: {
                        Image(systemName: "xmark.circle")
                    }.buttonStyle(.plain)
                }.font(.caption)
            } else {
                Text(model.largest ? "按占用排序 · 前 100 个文件" : "右键可复制路径、移到废纸篓等")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }.padding(.horizontal, 9).padding(.top, 6)
    }
    var fileList: some View {
        VStack(spacing: 8) {
            HStack {
                sortButton(.name)
                Spacer()
                sortButton(.date)
                sortButton(.size).frame(width: 100, alignment: .trailing)
            }.padding(.horizontal, 6).font(.caption).foregroundStyle(.secondary)
            Divider()
            if files.isEmpty {
                Text(query.isEmpty ? "这个目录没有可显示的项目" : "没有符合条件的项目")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(files.sorted { reversed ? sort.ordered($1, $0) : sort.ordered($0, $1) }) { item in
                            row(item, full: true)
                        }
                    }
                }
            }
        }.padding(12).background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
    }
    private func sortButton(_ field: DiskSort) -> some View {
        Button {
            if sort == field {
                reversed.toggle()
            } else {
                sort = field
                reversed = false
            }
        } label: {
            HStack(spacing: 5) {
                Text(field.rawValue)
                if sort == field { Image(systemName: reversed ? "chevron.up" : "chevron.down").font(.caption2) }
            }
        }.buttonStyle(.plain)
    }
    func row(_ item: DiskItem, full: Bool) -> some View {
        let annotation = model.largest && !full ? shortPath(item.url.deletingLastPathComponent().path) : item.owner
        return HStack(spacing: 8) {
            if model.multi { check(item) }
            Button {
                if NSEvent.modifierFlags.contains(.command) && allowed(item) {
                    model.toggle(item, protected: state.protected)
                } else {
                    open(item)
                }
            } label: {
                HStack(spacing: 9) {
                    if !model.multi {
                        Image(systemName: item.folder ? "folder" : "doc").foregroundStyle(Page.disk.tint)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(
                            0.8
                        ).truncationMode(.middle)
                        if !full {
                            Text(
                                rowSize(item) + (item.dormant ? " · 一年未用" : "")
                                    + (annotation.map { " · " + $0 } ?? "")
                            ).font(.system(size: 11))
                                .lineLimit(1).foregroundStyle(.white.opacity(0.77))
                        }
                    }
                    Spacer(minLength: 1)
                    if full {
                        if item.dormant { Text("一年未用").font(.caption).foregroundStyle(Page.disk.tint) }
                        Text(item.modified.formatted(date: .numeric, time: .omitted)).foregroundStyle(.secondary)
                        Text(rowSize(item)).monospacedDigit().frame(width: 100, alignment: .trailing)
                    }
                    if item.skipped > 0 { Image(systemName: "exclamationmark.triangle").font(.caption) }
                    if item.folder { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel(item.name)
                .accessibilityValue(model.report.map { itemInfo(item, report: $0) } ?? rowSize(item))
                .accessibilityAction(named: "复制路径") { copyPath(item.url) }
                .accessibilityAction(named: "在访达中显示") { item.url.reveal() }
        }.padding(.horizontal, 5).frame(height: full ? 36 : 49)
            .background(.white.opacity(hover == item.id ? 0.11 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contextMenu { menu(item) }.onHover { on in
                if on { hover = item.id } else if hover == item.id { hover = nil }
            }.help(model.report.map { itemInfo(item, report: $0) } ?? item.id)
    }
    private func rowSize(_ item: DiskItem) -> String {
        guard item.pending else {
            if item.containsSharedStorage == true && model.report?.assigningSharedStorage == true {
                return "≥ " + bytes(item.size)
            }
            return item.label
        }
        if item.estimated == true { return item.label }
        if !model.busy { return item.size > 0 ? item.label : "未测量" }
        if item.size > 0 { return "计算中 · " + bytes(item.size) }
        return model.report?.activePaths?.contains(item.id) == true ? "计算中…" : "排队中"
    }
    @ViewBuilder func check(_ file: DiskItem) -> some View {
        if allowed(file) || model.selection[file.id] != nil {
            Button {
                model.toggle(file, protected: state.protected)
            } label: {
                Image(systemName: model.selection[file.id] == nil ? "square" : "checkmark.square.fill")
            }.buttonStyle(.plain).accessibilityLabel("选择 " + file.name)
        } else {
            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary).help("受保护、未完成或读取受限")
        }
    }
    var selectionBar: some View {
        let entries = model.selection.values.sorted { $0.id < $1.id }
        return VStack(spacing: 8) {
            HStack {
                Text("已选 \(entries.count) 项 · " + bytes(entries.reduce(0) { $0 + $1.size })).lineLimit(1)
                Spacer(minLength: 2)
                if !model.reviewing {
                    Button("查看") {
                        model.reviewing = true
                        model.largest = false
                    }
                } else {
                    Button("清空") {
                        model.selection = [:]
                        model.reviewing = false
                    }
                }
            }.font(.caption.weight(.medium)).buttonStyle(.plain)
            Button {
                state.trashFromAnalysis(entries)
            } label: {
                Text(state.removing ? "正在移入…" : "移到废纸篓").font(.system(size: 11, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 28).foregroundStyle(.black).background(
                        .white, in: Capsule())
            }.buttonStyle(.plain).disabled(
                state.removing || entries.contains { !Safety.canTrash($0, protected: state.protected) })
        }.padding(10).panel()
    }
    var map: some View {
        GeometryReader { geo in
            let list = Tile.make(files.filter { $0.size > 0 })
            let rects = TreeLayout.rectangles(
                list.map { Double($0.size) }, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                if list.isEmpty {
                    VStack(spacing: 14) {
                        if model.busy { ProgressView().controlSize(.small) }
                        Text(model.busy ? "正在计算磁盘占用…" : "没有可绘制的内容")
                        if !model.busy { Button("查看列表") { listMode = true } }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(list) { tile in
                    let area = rects[tile.id]
                    let width = max(0, area.width - 4)
                    let height = max(0, area.height - 4)
                    tileBody(tile, width: width, height: height)
                        .frame(width: width, height: height).position(x: area.midX, y: area.midY)
                }
            }
        }
    }
    func tileBody(_ tile: Tile, width: CGFloat, height: CGFloat) -> some View {
        let item = tile.files[0]
        let grouped = tile.files.count > 1
        let selected = !grouped && model.selection[item.id] != nil
        let icon = grouped ? "folder.badge.questionmark" : item.folder ? "folder" : "doc"
        let help =
            grouped
            ? (["点按查看全部"] + tile.files.prefix(6).map { $0.name + "  " + $0.label }).joined(separator: "\n")
            : model.report.map { itemInfo(item, report: $0) } ?? item.id
        let highlighted = grouped ? groupHover || tile.files.contains { $0.id == hover } : hover == item.id
        return Button {
            if grouped {
                groupedPaths = Set(tile.files.map(\.id))
                listMode = true
                filter = nil
                groupHover = false
                return
            }
            if ((model.multi && !item.folder) || NSEvent.modifierFlags.contains(.command)) && allowed(item) {
                model.toggle(item, protected: state.protected)
            } else {
                open(item)
            }
        } label: {
            RoundedRectangle(cornerRadius: 8).fill(tile.color)
                .brightness(highlighted ? 0.07 : 0)
                .overlay(
                    RoundedRectangle(cornerRadius: 8).strokeBorder(
                        .white.opacity(selected ? 0.94 : highlighted ? 0.78 : 0), lineWidth: selected ? 3 : 1.5)
                )
                .overlay {
                    if width > 48 && height > 32 {
                        VStack(spacing: 5) {
                            Label(tile.title, systemImage: icon).font(.system(size: 13, weight: .semibold))
                                .lineLimit(1).truncationMode(.middle)
                            Text(grouped ? bytes(tile.size) : rowSize(item)).font(
                                .system(size: 11, weight: .medium, design: .monospaced))
                            if !grouped, let prior = model.previous[item.id], item.size > prior, !item.pending,
                                height > 80
                            {
                                Text("增加 " + bytes(item.size - prior)).font(.caption)
                            }
                        }.padding(6).foregroundStyle(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    }
                }.clipped().contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(grouped ? "查看其他 " + tile.title : item.name + "、" + rowSize(item))
            .overlay(alignment: .topLeading) {
                if !grouped && model.multi && width > 40 && height > 50 { check(item).padding(10) }
            }
            .help(help).onHover { on in
                if grouped {
                    groupHover = on
                } else if on {
                    hover = item.id
                    tileHover = item.id
                } else {
                    if hover == item.id { hover = nil }
                    if tileHover == item.id { tileHover = nil }
                }
            }
            .contextMenu { if !grouped { menu(item) } }
    }
}
