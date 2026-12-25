import SwiftUI

struct CommandResult {
    let code: Int32
    let output: String
}

func execute(_ executable: String, _ arguments: [String], timeout: Double = 60) async -> CommandResult {
    await Task.detached(priority: .utility) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging([
            "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_ANALYTICS": "1",
        ]) { _, new in new }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return CommandResult(
                code: process.terminationStatus,
                output: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        } catch { return CommandResult(code: -1, output: error.localizedDescription) }
    }.value
}

enum MaintenanceJob: String, CaseIterable, Identifiable, Codable {
    case input = "输入法切换"
    case spotlight = "Spotlight"
    case notifications = "通知中心"
    case clipboard = "通用剪贴板"
    case preview = "重新载入快速查看生成器"
    case thumbnails = "重建文件缩略图缓存"
    case openWith = "整理打开方式列表"
    case windows = "检查 30 天前的窗口状态"
    case preferences = "检查损坏的偏好设置"
    case recent = "检查最近使用与边栏列表"
    case agents = "检查失效的后台服务"
    case commands = "查找已卸载应用留下的命令链接"
    case importers = "检查 Spotlight 导入器"
    case images = "检查已挂载的磁盘映像"
    case memory = "检查内存压力"
    case permissions = "检查个人文件夹读写权限"
    case defaults = "检查 App 休眠与镜像验证设置"
    case databases = "检查邮件和信息数据库维护条件"
    case startup = "检查登录项与后台项"
    case dns = "刷新目录服务缓存"
    case finder = "重新启动访达"
    case dock = "重新启动程序坞"

    var id: String { rawValue }
    enum Group: String, CaseIterable, Identifiable {
        case services = "系统服务", workspace = "文件与索引", health = "状态与配置"
        var id: Self { self }
        var icon: String {
            switch self {
            case .services: return "switch.2"
            case .workspace: return "doc.text.magnifyingglass"
            case .health: return "gauge.with.dots.needle.33percent"
            }
        }
    }
    var group: Group {
        switch self {
        case .input, .notifications, .clipboard, .dns, .finder, .dock, .startup, .agents: return .services
        case .spotlight, .preview, .thumbnails, .openWith, .recent, .importers, .windows, .databases, .images:
            return .workspace
        case .preferences, .memory, .permissions, .defaults, .commands: return .health
        }
    }
    var repair: Bool { [.input, .spotlight, .notifications, .clipboard].contains(self) }
    var serviceLabel: String? {
        switch self {
        case .input: return "com.apple.TextInputMenuAgent"
        case .notifications: return "com.apple.notificationcenterui.agent"
        case .clipboard: return "com.apple.pboard"
        default: return nil
        }
    }
    func serviceCheck(_ listing: String) -> MaintenanceResult {
        guard let serviceLabel,
            let fields = listing.split(whereSeparator: \.isNewline).map({ $0.split(whereSeparator: \.isWhitespace) }
            )
            .first(where: { $0.count == 3 && $0[2] == serviceLabel })
        else { return MaintenanceResult(self, .skipped, "无法确认服务状态，未重启") }
        if let pid = Int(fields[0]), pid > 0 {
            return MaintenanceResult(self, .checked, "服务正在运行，未重启")
        }
        guard fields[0] == "-", let code = Int(fields[1]) else {
            return MaintenanceResult(self, .skipped, "服务状态未知，未重启")
        }
        return code == 0
            ? MaintenanceResult(self, .skipped, "服务按需启动，当前无需重启")
            : MaintenanceResult(self, .review, "服务未运行，上次退出码 \(code)，可单独修复")
    }
    var optional: Bool { [.input, .notifications, .clipboard, .dns, .finder, .dock].contains(self) }
    var routine: Bool { [.preview, .thumbnails, .openWith].contains(self) }
    var note: String {
        switch self {
        case .input: return "重启输入菜单进程，请先完成正在输入的文字"
        case .notifications: return "重启通知中心，暂时关闭通知界面"
        case .clipboard: return "重启剪贴板服务，将清空当前剪贴板"
        case .finder: return "窗口会暂时消失，请先完成文件传输"
        case .dock: return "程序坞和调度中心会暂时关闭并重新载入"
        case .dns: return "刷新本机目录查询缓存"
        case .spotlight: return "查看启动盘索引是否开启"
        case .preview: return "重新加载 Quick Look 插件"
        case .thumbnails: return "下次浏览时由访达重新生成"
        case .openWith: return "让 Launch Services 回收过时的应用注册信息"
        case .startup: return "核对常见启动服务的系统登记状态"
        case .databases: return "查询空闲页，达到条件时可备份并整理"
        case .windows: return "核对超过 30 天的窗口恢复状态"
        case .preferences: return "检查个人偏好文件的结构"
        case .recent: return "核对最近使用和访达边栏列表"
        case .agents: return "查找启动程序缺失的个人服务"
        case .commands: return "检查命令链接的目标应用"
        case .importers: return "核对个人 Spotlight 导入器"
        case .images: return "列出仍挂载的磁盘映像"
        case .memory: return "读取 macOS 当前内存压力"
        case .permissions: return "核对主目录、资源库与缓存的访问权限"
        case .defaults: return "检查休眠和磁盘映像验证配置"
        }
    }
    var command: (String, [String])? {
        switch self {
        case .input, .notifications, .clipboard:
            let service =
                self == .input ? "TextInputMenuAgent" : self == .notifications ? "NotificationCenter" : "pboard"
            return ("/usr/bin/killall", ["-u", NSUserName(), "-TERM", service])
        case .preview: return ("/usr/bin/qlmanage", ["-r"])
        case .thumbnails: return ("/usr/bin/qlmanage", ["-r", "cache"])
        case .openWith:
            return (
                "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                ["-gc"]
            )
        case .dns: return ("/usr/bin/dscacheutil", ["-flushcache"])
        case .spotlight: return ("/usr/bin/mdutil", ["-s", "/"])
        default: return nil
        }
    }
}

struct MaintenanceResult: Identifiable, Codable {
    enum Outcome: String, Codable, CaseIterable {
        case done = "已完成"
        case review = "需要确认"
        case planned = "待执行"
        case checked = "已检查"
        case skipped = "跳过"
        case failed = "未完成"

        var symbol: String {
            switch self {
            case .done: return "checkmark.circle.fill"
            case .review: return "exclamationmark.circle"
            case .planned: return "clock"
            case .checked: return "checkmark.circle"
            case .skipped: return "minus.circle"
            case .failed: return "xmark.circle"
            }
        }
        var color: Color {
            switch self {
            case .done, .checked: return Color(hex: 0x91c6b8)
            case .review: return Color(hex: 0xe0b585)
            case .planned: return Page.optimize.tint
            case .skipped: return .secondary
            case .failed: return Color(hex: 0xe98b87)
            }
        }
    }
    let job: MaintenanceJob
    let outcome: Outcome
    let reason: String
    var paths: [URL]
    var elapsed: TimeInterval?
    var id: MaintenanceJob { job }
    init(_ job: MaintenanceJob, _ outcome: Outcome, _ reason: String, _ paths: [URL] = []) {
        self.job = job
        self.outcome = outcome
        self.reason = reason
        self.paths = paths
    }
}

struct MaintenanceAudit {
    var base: URL = home
    var active: Set<String>
    var now = Date()
    typealias Job = MaintenanceJob
    typealias Result = MaintenanceResult
    func check(_ job: Job) -> Result {
        let fm = FileManager.default
        func list(_ path: String) throws -> [URL] {
            let url = base.appendingPathComponent(path)
            guard AppRule.physical(url, base) else { throw CocoaError(.fileReadNoPermission) }
            do {
                return try fm.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            } catch CocoaError.fileReadNoSuchFile { return [] }
        }
        func identified(_ urls: [URL], _ none: String, _ found: String) -> Result {
            urls.isEmpty ? Result(job, .checked, none) : Result(job, .review, "\(urls.count) 项 · " + found, urls)
        }
        do {
            switch job {
            case .windows:
                let stale = try list("Library/Saved Application State").filter { file in
                    guard file.pathExtension == "savedState", Identity(file)?.directory == true,
                        !active.contains(file.deletingPathExtension().lastPathComponent),
                        let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                            .contentModificationDate
                    else { return false }
                    return now.timeIntervalSince(changed) > 30 * 86400
                }
                return identified(stale, "没有符合条件的旧状态", "可能含有窗口恢复信息，请逐项核对")
            case .preferences, .agents, .recent:
                let dir =
                    job == .agents
                    ? "Library/LaunchAgents"
                    : job == .recent
                        ? "Library/Application Support/com.apple.sharedfilelist" : "Library/Preferences"
                let candidates = try list(dir).filter {
                    if job == .recent { return ["sfl2", "sfl3", "sfl4"].contains($0.pathExtension) }
                    guard $0.pathExtension == "plist" else { return false }
                    let name = $0.lastPathComponent.lowercased()
                    return job != .preferences
                        || (!name.hasPrefix("com.apple.") && !name.hasPrefix("group.com.apple."))
                }
                var issues = [URL]()
                var unreadable = 0
                for file in candidates {
                    guard
                        let meta = try? file.resourceValues(forKeys: [
                            .isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey,
                        ]),
                        meta.isRegularFile == true, meta.isSymbolicLink != true,
                        (meta.fileSize ?? Int.max) < 4 * 1024 * 1024,
                        let data = try? Data(contentsOf: file)
                    else {
                        unreadable += 1
                        continue
                    }
                    guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
                        issues.append(file)
                        continue
                    }
                    if job == .preferences, !(plist is [String: Any]) {
                        issues.append(file)
                        continue
                    }
                    if job == .agents, let config = plist as? [String: Any],
                        let target = config["Program"] as? String
                            ?? (config["ProgramArguments"] as? [String])?.first,
                        target.hasPrefix("/"), target.contains(".app/"), !fm.fileExists(atPath: target)
                    {
                        issues.append(file)
                    }
                }
                let note = unreadable > 0 ? "，\(unreadable) 项过大或不可读" : ""
                return identified(issues, "已核对 \(candidates.count-unreadable) 项" + note, "格式异常或目标缺失" + note)
            case .commands:
                var dirs = [base.appendingPathComponent(".local/bin"), base.appendingPathComponent("bin")]
                if base == home {
                    dirs += [URL(fileURLWithPath: "/usr/local/bin"), URL(fileURLWithPath: "/opt/homebrew/bin")]
                }
                let links = dirs.flatMap(children).filter { url in
                    guard let dest = try? fm.destinationOfSymbolicLink(atPath: url.path) else { return false }
                    return dest.contains(".app/") && !fm.fileExists(atPath: url.path)
                }
                return identified(links, "没有指向缺失应用的链接", "目标应用不存在，建议检查链接归属")
            case .importers:
                let stale = try list("Library/Spotlight").filter { url in
                    guard url.pathExtension == "mdimporter" else { return false }
                    return !fm.fileExists(atPath: url.path) || Bundle(url: url)?.executableURL == nil
                }
                return identified(stale, "未发现失效的个人导入器", "导入器缺少可执行文件")
            case .permissions:
                let urls = [
                    base, base.appendingPathComponent("Library"), base.appendingPathComponent("Library/Caches"),
                ]
                let failed = urls.filter {
                    !fm.isReadableFile(atPath: $0.path) || !fm.isWritableFile(atPath: $0.path)
                }
                return identified(failed, "个人目录、资源库与缓存均可读写", "路径缺失或权限不足")
            case .memory:
                var level: Int32 = 0
                var size = MemoryLayout<Int32>.size
                guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else {
                    return Result(job, .skipped, "系统未提供压力读数")
                }
                return level == 1 ? Result(job, .checked, "内存压力正常") : Result(job, .review, "内存压力偏高，建议在状态页查看高占用应用")
            case .defaults:
                let sleep = UserDefaults.standard.bool(forKey: "NSAppSleepDisabled")
                let skip =
                    UserDefaults.standard.persistentDomain(forName: "com.apple.frameworks.diskimages")?[
                        "skip-verify"] as? Bool == true
                return sleep || skip
                    ? Result(job, .review, "发现非默认设置，已保留用户偏好") : Result(job, .checked, "未发现禁用休眠或跳过镜像验证的设置")
            case .databases:
                if !active.isDisjoint(with: ["com.apple.mail", "com.apple.MobileSMS", "com.apple.iChat"]) {
                    return Result(job, .skipped, "邮件或信息正在运行")
                }
                let messages = base.appendingPathComponent("Library/Messages/chat.db")
                let mail =
                    (try? list("Library/Mail"))?.filter { $0.lastPathComponent.hasPrefix("V") }.map {
                        $0.appendingPathComponent("MailData/Envelope Index")
                    } ?? []
                let databases = (mail + [messages]).filter { file in
                    AppRule.physical(file, base) && fm.isReadableFile(atPath: file.path)
                }
                guard !databases.isEmpty else { return Result(job, .skipped, "没有可读取的数据库") }
                let idle = databases.filter { file in
                    !["-wal", "-shm", "-journal"].contains { fm.fileExists(atPath: file.path + $0) }
                }
                guard !idle.isEmpty else { return Result(job, .skipped, "候选数据库仍有写入日志") }
                let inspected = idle.compactMap { file -> (URL, Int64)? in
                    guard let summary = try? DatabaseMaintenance.inspect(file) else { return nil }
                    return (file, summary.reclaimable)
                }
                guard !inspected.isEmpty else { return Result(job, .skipped, "无法读取数据库空闲页") }
                let ready = inspected.filter { $0.1 >= 10_000_000 }
                guard !ready.isEmpty else {
                    return Result(job, .checked, "已核对 \(inspected.count) 个数据库，空闲页均低于 10 MB")
                }
                return Result(job, .review, "可整理约 " + bytes(ready.reduce(0) { $0 + $1.1 }), ready.map { $0.0 })
            default: return Result(job, .skipped, "此项不适用")
            }
        } catch { return Result(job, .skipped, error.localizedDescription) }
    }
}

@MainActor final class Maintenance: ObservableObject {
    typealias Job = MaintenanceJob
    typealias Result = MaintenanceResult
    @Published var results: [Result] = []
    @Published private(set) var finished = false
    @Published private(set) var stopped = false
    @Published private(set) var currentPlan = [Job]()
    @Published var active: Job?
    @Published var cancelling = false
    @Published var details = false
    @Published var lastRun: Date?
    @Published private(set) var totalJobs = 0
    @Published private(set) var excluded: Set<Job> = []
    @Published private(set) var inspectOnly = false
    @Published private(set) var isPreview = false
    @Published private(set) var completedActions = 0
    @Published var selection = Set(Job.allCases.filter { !$0.optional })
    private let store: UserDefaults
    var busy: Bool { active != nil }
    var done: Int { results.filter { $0.outcome == .done }.count }
    var defaultJobs: [Job] { Job.allCases.filter { !$0.optional && !excluded.contains($0) } }
    var diagnostics: [Job] { defaultJobs.filter { !$0.routine } }
    var summary: String {
        Result.Outcome.allCases.compactMap { status in
            let count = results.filter { $0.outcome == status }.count
            return count > 0 ? "\(status.rawValue) \(count) 项" : nil
        }.joined(separator: "  ·  ")
    }
    init(store: UserDefaults = .standard) {
        self.store = store
        completedActions = store.integer(forKey: "maintenance.completedActions")
        excluded = Set((store.stringArray(forKey: "maintenance.excluded") ?? []).compactMap(Job.init(rawValue:)))
        selection = Set(defaultJobs)
        restoreLastReport()
    }
    private func restoreLastReport() {
        if let data = store.data(forKey: "maintenance.report"),
            let saved = try? JSONDecoder().decode([Result].self, from: data)
        {
            results = saved
            lastRun = store.object(forKey: "maintenance.date") as? Date
            inspectOnly = store.bool(forKey: "maintenance.inspectOnly")
        }
    }
    func openLastReport() {
        guard !busy, lastRun != nil else { return }
        isPreview = false
        finished = false
        restoreLastReport()
        details = true
    }
    var previewActions: [Job] {
        guard isPreview, finished, !stopped else { return [] }
        return results.filter { $0.outcome == .planned }.map(\.job)
    }
    func applyPreview() {
        let jobs = previewActions
        run(jobs, mode: .applyPreview)
    }
    func preview() {
        run(plan(manual: false, inspect: false), mode: .preview)
    }
    func due(_ job: Job, now: Date = Date()) -> Bool {
        guard job.routine, let previous = store.object(forKey: "maintenance." + job.id) as? Date else {
            return true
        }
        return now.timeIntervalSince(previous) >= 86400
    }
    func toggleExcluded(_ job: Job) {
        if excluded.remove(job) == nil { excluded.insert(job) }
        store.set(excluded.map(\.rawValue).sorted(), forKey: "maintenance.excluded")
    }
    func reset() {
        guard !busy else { return }
        details = false
        finished = false
    }
    func plan(manual: Bool, inspect: Bool) -> [Job] {
        Job.allCases.filter { job in
            if inspect { return !job.optional && !job.routine }
            return manual ? selection.contains(job) : job.repair || !job.optional
        }
    }
    private enum RunMode {
        case standard, manual, inspect, preview, applyPreview
    }
    func start(manual: Bool = false, inspect: Bool = false) {
        let jobs = plan(manual: manual, inspect: inspect)
        run(jobs, mode: inspect ? .inspect : manual ? .manual : .standard)
    }
    private func run(_ jobs: [Job], mode: RunMode) {
        guard !busy, let first = jobs.first else { return }
        currentPlan = jobs
        let exclusions = mode == .manual ? [] : excluded
        finished = false
        stopped = false
        totalJobs = jobs.count
        inspectOnly = mode == .inspect
        isPreview = mode == .preview
        active = first
        cancelling = false
        results = []
        details = false
        Task {
            var services: String?
            for job in jobs {
                if cancelling {
                    results.append(Result(job, .skipped, "用户停止了后续任务"))
                    continue
                }
                active = job
                var result: Result
                if exclusions.contains(job) {
                    result = Result(job, .skipped, "已在维护计划中设为跳过")
                } else if mode != .manual && !due(job) {
                    result = Result(job, .skipped, "过去 24 小时已完成")
                } else if mode == .preview && job.routine {
                    result = Result(job, .planned, job.note)
                } else {
                    let began = ProcessInfo.processInfo.systemUptime
                    if mode != .manual && job.serviceLabel != nil {
                        if services == nil {
                            let list = await execute("/bin/launchctl", ["list"], timeout: 5)
                            services = list.code == 0 ? list.output : ""
                        }
                        result = job.serviceCheck(services ?? "")
                    } else {
                        result = await perform(job)
                    }
                    result.elapsed = ProcessInfo.processInfo.systemUptime - began
                }
                results.append(result)
                if result.outcome == .done && job.routine { store.set(Date(), forKey: "maintenance." + job.id) }
            }
            if mode != .preview {
                completedActions += done
                store.set(completedActions, forKey: "maintenance.completedActions")
                lastRun = Date()
                store.set(lastRun, forKey: "maintenance.date")
                store.set(inspectOnly, forKey: "maintenance.inspectOnly")
                store.set(try? JSONEncoder().encode(results), forKey: "maintenance.report")
            }
            stopped = cancelling
            finished = true
            active = nil
            cancelling = false
        }
    }
    fileprivate func perform(_ job: Job) async -> Result {
        if let service = job.serviceLabel {
            let response = await execute(
                "/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/" + service], timeout: 12)
            if response.code == 0 { return Result(job, .done, "已请求系统重新启动服务") }
            if job.serviceCheck((await execute("/bin/launchctl", ["list"])).output).outcome != .checked {
                return Result(job, .failed, "无法启动该服务 · " + String(response.output.prefix(130)))
            }
        }
        if let (tool, args) = job.command {
            guard FileManager.default.isExecutableFile(atPath: tool) else {
                return Result(job, .skipped, "系统工具不可用")
            }
            let output = await execute(tool, args)
            if job == .spotlight && output.code == 0 {
                let enabled = output.output.lowercased().contains("indexing enabled")
                return Result(
                    job, enabled ? .checked : .review, enabled ? "索引已启用" : String(output.output.prefix(160)))
            }
            if output.code != 0 {
                if output.output.localizedCaseInsensitiveContains("no matching processes") {
                    return Result(job, .skipped, "服务当前未运行")
                }
                return Result(
                    job, .failed, output.output.isEmpty ? "退出码 \(output.code)" : String(output.output.prefix(200)))
            }
            return Result(job, .done, job.repair ? "已请求系统重启服务" : "系统工具已完成")
        }
        if job == .finder || job == .dock {
            let bundleID = job == .finder ? "com.apple.finder" : "com.apple.dock"
            let application = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
            return application?.terminate() == true
                ? Result(job, .done, "已请求系统重新载入") : Result(job, .skipped, "进程未运行或拒绝退出")
        }
        if job == .startup {
            let items = await Task.detached(priority: .utility) { Startup.read() }.value
            let approval = items.filter { $0.status == .requiresApproval }
            return approval.isEmpty
                ? Result(job, .checked, "已核对 \(items.count) 项，未发现等待授权的服务")
                : Result(job, .review, "\(approval.count) 项等待授权 · 共核对 \(items.count) 项", approval.map(\.url))
        }
        if job == .images {
            let data = await execute("/usr/bin/hdiutil", ["info", "-plist"])
            guard data.code == 0,
                let info = try? PropertyListSerialization.propertyList(from: Data(data.output.utf8), format: nil)
                    as? [String: Any],
                let images = info["images"] as? [[String: Any]]
            else { return Result(job, .skipped, "未能读取磁盘映像") }
            let mounts = images.flatMap { $0["system-entities"] as? [[String: Any]] ?? [] }
                .compactMap { $0["mount-point"] as? String }.filter { $0.hasPrefix("/Volumes/") }.map {
                    URL(fileURLWithPath: $0)
                }
            return mounts.isEmpty
                ? Result(job, .checked, "没有挂载的用户磁盘映像")
                : Result(job, .review, "\(mounts.count) 个映像，请先确认是否仍在使用", mounts)
        }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return await Task.detached(priority: .utility) { MaintenanceAudit(active: running).check(job) }.value
    }
}

struct OptimizeView: View {
    @ObservedObject var model: Maintenance
    @State private var picking = false
    @State private var warning = false
    @State private var advanced = false
    @State private var showingPlan = false
    var body: some View {
        Group {
            if model.details {
                MaintenanceReport(model: model)
            } else {
                ScrollView {
                    VStack(spacing: 24) {
                        HStack {
                            Spacer()
                            if !model.busy {
                                Menu {
                                    if model.lastRun != nil {
                                        Button(L10n.tr("optimize.action.last")) { model.openLastReport() }
                                    }
                                    Button(L10n.tr("optimize.action.inspect")) { model.start(inspect: true) }
                                        .disabled(model.diagnostics.isEmpty)
                                    Button(L10n.tr("optimize.action.plan")) { showingPlan = true }
                                    Button(L10n.tr("optimize.action.pick")) {
                                        model.selection = Set(model.defaultJobs)
                                        picking = true
                                    }
                                    Divider()
                                    Section("单项修复") {
                                        ForEach(MaintenanceJob.allCases.filter(\.repair)) { job in
                                            Button(job.rawValue) { repair(job) }
                                        }
                                    }
                                    Button(L10n.tr("optimize.action.advanced")) { advanced = true }
                                } label: {
                                    Label("更多操作", systemImage: "ellipsis.circle")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                .menuStyle(.borderlessButton).fixedSize()
                                .help("优化选项").accessibilityLabel("优化选项")
                            }
                        }
                        .frame(maxWidth: 680)

                        VStack(spacing: 20) {
                            MonsterMascot(
                                mood: model.busy ? .scanning : .tuning,
                                size: 132,
                                active: model.busy
                            )

                            VStack(spacing: 10) {
                                if let active = model.active {
                                    Text(
                                        model.cancelling
                                            ? "正在停止"
                                            : (model.inspectOnly || model.isPreview)
                                                ? "正在检查系统"
                                                : active.repair ? "正在检查常见问题" : "正在维护系统"
                                    )
                                    .font(.system(size: 22, weight: .bold, design: .rounded))
                                    HStack(spacing: 10) {
                                        ProgressView(value: Double(model.results.count), total: Double(model.totalJobs))
                                            .frame(width: 130).tint(MonsterTheme.mint)
                                        Text(active.rawValue)
                                        Text("\(model.results.count + 1) / \(model.totalJobs)").monospacedDigit()
                                    }
                                    .font(.callout).foregroundStyle(.secondary)
                                    HStack(spacing: 12) {
                                        Button("查看进度") { showingPlan = true }
                                            .buttonStyle(SecondaryActionStyle())
                                        Button("停止") { model.cancelling = true }
                                            .buttonStyle(SecondaryActionStyle())
                                            .disabled(model.cancelling)
                                    }
                                    .padding(.top, 4)
                                } else if model.finished {
                                    Text(
                                        model.stopped
                                            ? "已停止" : model.isPreview ? "预览完成" : model.inspectOnly ? "检查完成" : "维护完成"
                                    )
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                    Button {
                                        model.details = true
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(model.summary).monospacedDigit()
                                            Image(systemName: "chevron.right").font(.caption)
                                        }
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                    }
                                    .buttonStyle(PanelButton())
                                    .help("查看优化详情").accessibilityLabel("查看优化详情")
                                    .accessibilityValue(model.summary)

                                    HStack(spacing: 12) {
                                        if model.isPreview && !model.previewActions.isEmpty {
                                            Button("查看预览并继续") { model.details = true }
                                                .buttonStyle(Primary(accent: MonsterTheme.mint))
                                            Button("返回") { model.reset() }
                                                .buttonStyle(SecondaryActionStyle())
                                        } else {
                                            Button("完成") { model.reset() }
                                                .buttonStyle(Primary(accent: MonsterTheme.mint))
                                        }
                                    }
                                    .padding(.top, 4)
                                } else {
                                    Text(L10n.tr("optimize.hero.title"))
                                        .font(.system(size: 24, weight: .bold, design: .rounded))
                                    Text(L10n.tr("optimize.hero.subtitle"))
                                        .font(.callout).foregroundStyle(.secondary)
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: 480)
                                    HStack(spacing: 12) {
                                        Button(L10n.tr("optimize.action.start")) { model.start() }
                                            .buttonStyle(Primary(accent: MonsterTheme.mint))
                                            .help("检查常见问题并执行到期的维护任务")
                                            .accessibilityAction(named: "仅检查") { model.start(inspect: true) }
                                            .accessibilityAction(named: "查看计划") { showingPlan = true }
                                        Button(L10n.tr("optimize.action.preview")) { model.preview() }
                                            .buttonStyle(SecondaryActionStyle())
                                            .help("只检查系统并列出到期任务，查看后可以选择执行")
                                    }
                                    .padding(.top, 6)
                                }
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
                            LazyVGrid(
                                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                                spacing: 12
                            ) {
                                optimizeChip(icon: "eye.fill", color: MonsterTheme.mint, title: L10n.tr("optimize.chip.quicklook")) {
                                    showingPlan = true
                                }
                                optimizeChip(icon: "stethoscope", color: MonsterTheme.sky, title: L10n.tr("optimize.chip.services")) {
                                    model.start(inspect: true)
                                }
                                optimizeChip(icon: "cylinder.split.1x2.fill", color: MonsterTheme.amber, title: L10n.tr("optimize.chip.sqlite")) {
                                    showingPlan = true
                                }
                                optimizeChip(icon: "clock.arrow.trianglehead.counterclockwise.rotate.90", color: MonsterTheme.violet, title: L10n.tr("optimize.chip.snapshots")) {
                                    advanced = true
                                }
                            }
                            .frame(maxWidth: 680)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 28)
                    .padding(.top, 26)
                    .padding(.bottom, 32)
                }
            }
        }
        .sheet(isPresented: $picking) { picker }
        .sheet(isPresented: $advanced) { AdvancedMaintenanceView() }
        .sheet(isPresented: $showingPlan) {
            VStack(spacing: 12) {
                HStack {
                    Text(model.busy ? "正在优化" : "维护选项").font(.title3.bold())
                    Spacer()
                    Close { showingPlan = false }
                }
                taskBoard
                if !model.busy {
                    HStack {
                        Button("仅检查") {
                            showingPlan = false
                            model.start(inspect: true)
                        }
                        .disabled(model.diagnostics.isEmpty)
                        Spacer()
                        Button("选择维护项目…") {
                            showingPlan = false
                            model.selection = Set(model.defaultJobs)
                            picking = true
                        }
                    }
                }
            }.padding(20).frame(width: 655, height: 525)
        }
        .onChange(of: model.finished) { if model.finished { showingPlan = false } }
    }

    func repair(_ job: MaintenanceJob) {
        showingPlan = false
        if job == .spotlight {
            advanced = true
        } else {
            model.selection = [job]
            picking = true
        }
    }

    private func optimizeChip(icon: String, color: Color, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(MonsterTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(MonsterTheme.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @State private var common = false
    var taskBoard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !model.busy {
                Picker("选项", selection: $common) {
                    Text("默认维护计划").tag(false)
                    Text("常见问题").tag(true)
                }.labelsHidden().pickerStyle(.segmented)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if model.busy {
                        ForEach(model.currentPlan) { job in
                            let result = model.results.first { $0.job == job }
                            let active = model.active == job
                            boardRow(
                                job.rawValue, result?.reason ?? (active ? "正在处理" : "等待中"),
                                icon: result?.outcome.symbol ?? (active ? "hourglass" : "circle"),
                                color: result?.outcome.color ?? (active ? Page.optimize.tint : .secondary))
                        }
                    } else if common {
                        ForEach(MaintenanceJob.allCases.filter(\.repair)) { job in
                            Button {
                                repair(job)
                            } label: {
                                boardRow(
                                    job.rawValue, job == .spotlight ? "重建启动盘索引" : job.note,
                                    icon: job.group.icon, color: Page.optimize.tint, disclosure: true)
                            }.buttonStyle(PanelButton())
                        }
                    } else {
                        Text("点按任务可设置默认跳过。常见问题先检查服务状态，单项重启需要另行确认。")
                            .font(.caption).foregroundStyle(.secondary).padding(.bottom, 6)
                        ForEach(model.plan(manual: false, inspect: false)) { job in
                            let excluded = model.excluded.contains(job)
                            let note =
                                excluded
                                ? "已设为默认跳过"
                                : !model.due(job) ? "过去 24 小时已完成" : job.serviceLabel != nil ? "检查服务运行状态" : job.note
                            Button {
                                model.toggleExcluded(job)
                            } label: {
                                boardRow(
                                    job.rawValue, note, icon: excluded ? "minus.circle" : "checkmark.circle",
                                    color: excluded ? .secondary : Page.optimize.tint)
                            }.buttonStyle(PanelButton())
                        }
                    }
                }.padding(.trailing, 8)
            }
        }
    }
    func boardRow(_ title: String, _ label: String, icon: String, color: Color, disclosure: Bool = false)
        -> some View
    {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 16)
            Text(title).lineLimit(1)
            Spacer(minLength: 6)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if disclosure { Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary) }
        }.font(.callout).padding(.horizontal, 8).frame(minHeight: 31)
            .background(.white.opacity(0.022), in: RoundedRectangle(cornerRadius: 6)).help(label)
    }
    var picker: some View {
        VStack(spacing: 12) {
            HStack {
                Text("选择维护项目").font(.title2.bold())
                Spacer()
                Button("恢复默认") { model.selection = Set(model.defaultJobs) }
                Close { picking = false }
            }
            Text("手动执行会忽略 24 小时间隔。重启服务可能暂时中断输入或文件操作。").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(MaintenanceJob.Group.allCases) { group in
                        Label(group.rawValue, systemImage: group.icon).font(.headline).padding(.vertical, 8)
                        ForEach(MaintenanceJob.allCases.filter { $0.group == group }) { job in
                            Toggle(
                                isOn: Binding(
                                    get: { model.selection.contains(job) },
                                    set: {
                                        if $0 { model.selection.insert(job) } else { model.selection.remove(job) }
                                    })
                            ) {
                                HStack {
                                    Text(job.rawValue)
                                    Spacer()
                                    Text(job.note).font(.caption).foregroundStyle(
                                        job.optional ? Color.orange : .secondary)
                                }
                            }.padding(.vertical, 8)
                            Divider()
                        }
                    }
                }.padding(.horizontal, 6)
            }
            HStack {
                Text("已选 \(model.selection.count) 项")
                Spacer()
                Button("执行所选任务") {
                    if model.selection.contains(where: { $0.optional }) { warning = true } else { run() }
                }.buttonStyle(Primary()).disabled(model.selection.isEmpty)
            }
        }.padding(22).frame(width: 610, height: 530)
            .alert("确认执行服务维护？", isPresented: $warning) {
                Button("取消", role: .cancel) {}
                Button("继续") { run() }
            } message: {
                Text(model.selection.filter(\.optional).map(\.note).sorted().joined(separator: "\n"))
            }
    }
    func run() {
        picking = false
        model.start(manual: true)
    }
}

struct MaintenanceReport: View {
    @ObservedObject var model: Maintenance
    @EnvironmentObject var state: Workspace
    @State private var expanded = Set<MaintenanceJob>()
    @State private var repairRequest: MaintenanceJob?
    @State private var advanced = false
    @State private var database: URL?
    @State private var compacting = false
    @State private var selectedOutcome: MaintenanceResult.Outcome?
    @State private var query = ""
    private var matching: [MaintenanceResult] {
        model.results.filter { result in
            (selectedOutcome == nil || result.outcome == selectedOutcome)
                && (query.isEmpty || result.job.rawValue.localizedCaseInsensitiveContains(query)
                    || result.reason.localizedCaseInsensitiveContains(query))
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    model.details = false
                } label: {
                    Label("返回", systemImage: "chevron.left")
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Spacer()
                Text(model.isPreview ? "维护预览" : model.inspectOnly ? "检查详情" : "优化详情").font(.headline)
                Spacer()
                TextField("筛选任务或原因", text: $query).textFieldStyle(.roundedBorder).frame(width: 154)
            }.padding(.horizontal, 24).padding(.bottom, 16)
            HStack(spacing: 8) {
                outcomeFilter(nil, label: "全部", count: model.results.count)
                ForEach(MaintenanceResult.Outcome.allCases.filter { model.isPreview || $0 != .planned }, id: \.self)
                { status in
                    outcomeFilter(
                        status, label: status.rawValue, count: model.results.filter { $0.outcome == status }.count)
                }
                Spacer()
            }.padding(.horizontal, 24).padding(.bottom, 10)
            Divider().padding(.horizontal, 24)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matching.isEmpty {
                        Text("没有符合条件的任务").foregroundStyle(.secondary).padding(.vertical, 28)
                    } else {
                        ForEach(MaintenanceResult.Outcome.allCases, id: \.self) { outcome in
                            section(outcome.rawValue, matching.filter { $0.outcome == outcome })
                        }
                    }
                }.padding(.horizontal, 24).padding(.bottom, 20)
            }
            HStack {
                if model.isPreview {
                    Text(model.stopped ? "预览已停止" : "预览仅检查并列出计划").foregroundStyle(.secondary)
                } else if let date = model.lastRun {
                    Text(date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("复制报告") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        model.results.map { "\($0.job.rawValue) · \($0.outcome.rawValue) · \($0.reason)" }.joined(
                            separator: "\n"), forType: .string)
                }
                if !model.previewActions.isEmpty {
                    Button("执行 \(model.previewActions.count) 项维护") { model.applyPreview() }
                        .buttonStyle(.borderedProminent).tint(Page.optimize.tint)
                }
                Button("完成") { model.details = false }
            }.padding(.horizontal, 24).frame(height: 44)
        }
        .sheet(isPresented: $advanced) { AdvancedMaintenanceView() }
        .alert(
            "单独修复这项服务？",
            isPresented: Binding(get: { repairRequest != nil }, set: { if !$0 { repairRequest = nil } }),
            presenting: repairRequest
        ) { job in
            Button("取消", role: .cancel) {}
            Button("重新启动服务") {
                model.selection = [job]
                model.start(manual: true)
            }
        } message: { job in
            Text(job.note)
        }
        .alert(
            "备份并整理数据库？",
            isPresented: Binding(
                get: { database != nil }, set: { if !$0 { database = nil } }
            ), presenting: database
        ) { file in
            Button("取消", role: .cancel) {}
            Button("开始整理") { compact(file) }
        } message: { file in
            Text(file.short + "\n请先退出邮件和信息。备份保存在磁盘小怪兽的应用支持目录。")
        }
    }

    func outcomeFilter(_ outcome: MaintenanceResult.Outcome?, label: String, count: Int) -> some View {
        Button {
            selectedOutcome = outcome
        } label: {
            HStack(spacing: 5) {
                if let outcome { Image(systemName: outcome.symbol).foregroundStyle(outcome.color) }
                Text(label)
                Text(count.formatted()).foregroundStyle(.secondary).monospacedDigit()
            }.font(.caption).padding(.vertical, 6).padding(.horizontal, 9)
                .background(
                    .white.opacity(selectedOutcome == outcome ? 0.12 : 0.035), in: RoundedRectangle(cornerRadius: 7)
                )
        }.buttonStyle(.plain).accessibilityAddTraits(selectedOutcome == outcome ? .isSelected : [])
    }
    @ViewBuilder func section(_ title: String, _ results: [MaintenanceResult]) -> some View {
        if !results.isEmpty {
            HStack {
                Text(title).fontWeight(.semibold)
                Spacer()
                Text(String(results.count)).foregroundStyle(.secondary)
            }.padding(.top, 20).padding(.bottom, 6)
            Divider().opacity(0.5)
            ForEach(results) { result in
                let open = expanded.contains(result.job)
                Button {
                    if open { expanded.remove(result.job) } else { expanded.insert(result.job) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: result.outcome.symbol).font(.system(size: 12))
                            .foregroundStyle(result.outcome.color).frame(width: 16)
                        Text(result.job.rawValue).fixedSize()
                        Spacer()
                        Text(result.reason).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(
                            open ? nil : 1)
                        Text(result.outcome.rawValue).font(.caption2.weight(.medium))
                            .foregroundStyle(result.outcome.color).frame(width: 52, alignment: .trailing)
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption)
                    }.padding(.horizontal, 8).frame(minHeight: 34).contentShape(Rectangle())
                }.buttonStyle(.plain).help(result.reason)
                if open {
                    if let elapsed = result.elapsed {
                        Text("用时 " + elapsed.formatted(.number.precision(.fractionLength(2))) + " 秒")
                            .font(.caption).foregroundStyle(.secondary).padding(.leading, 26).padding(.bottom, 4)
                    }
                    if !model.isPreview && result.job.serviceLabel != nil {
                        Button("单独修复…") { repairRequest = result.job }.padding(.leading, 24)
                    }
                    if !model.isPreview && result.job == .spotlight {
                        Button("重建索引…") { advanced = true }.padding(.leading, 24)
                    }
                    if result.job == .startup {
                        Button("打开启动项列表") {
                            state.navigate(.apps)
                            state.appsTab = 2
                        }.padding(.leading, 24)
                    }
                    if result.paths.isEmpty {
                        if result.job == .memory { Button("查看实时内存") { state.navigate(.status) } }
                        if result.job == .spotlight {
                            Button("在系统设置中查看 Spotlight") {
                                NSWorkspace.shared.open(
                                    URL(string: "x-apple.systempreferences:com.apple.Spotlight-Settings.extension")!
                                )
                            }
                        }
                        Text(result.job.note).font(.caption).foregroundStyle(.secondary).padding(.leading, 20)
                    }
                    ForEach(result.paths, id: \.path) { file in
                        HStack {
                            Text(file.short).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                            Spacer()
                            Button("在访达中显示") { file.reveal() }
                            if !model.isPreview && [.windows, .preferences, .agents].contains(result.job) {
                                Button("检查移除…") { reviewFile(file, job: result.job) }
                            }
                            if !model.isPreview && result.job == .databases {
                                Button("备份并整理…") { database = file }.disabled(compacting)
                            }
                            if !model.isPreview && result.job == .images {
                                Button("弹出…") { eject(file) }
                            }
                        }.font(.caption).padding(6).padding(.leading, 12).background(
                            .white.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
    }
    func compact(_ file: URL) {
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        compacting = true
        let protected = state.protected
        Task {
            let message = await Task.detached(priority: .utility) {
                guard let identity = Identity(file), !Safety.protected(file, by: protected),
                    MaintenanceAudit(active: ids).check(.databases).paths.contains(file)
                else {
                    return "数据库已变化、正在使用或受保护，请重新检查。"
                }
                do {
                    let root = home.appendingPathComponent(
                        "Library/Application Support/local.diskmonster.app/Database Backups")
                    let backup = try DatabaseMaintenance.compact(file, identity: identity, backupRoot: root)
                    return "整理完成。备份位于 \(backup.short)"
                } catch { return error.localizedDescription }
            }.value
            compacting = false
            state.message = message
        }
    }

    func reviewFile(_ file: URL, job: MaintenanceJob) {
        let active = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let audit = MaintenanceAudit(active: active)
        Task {
            let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let permitted = await canReview(file, job: job)
            let entry: Entry? = await Task.detached(priority: .utility) {
                guard permitted, let modified, audit.check(job).paths.contains(file) else { return nil }
                let owner = file.deletingPathExtension().lastPathComponent
                guard
                    var entry = ScanToken().item(
                        file, job == .agents ? "失效的用户后台服务" : "维护候选",
                        "复核文件路径和用途后可移入废纸篓",
                        policy: FilePolicy(kind: .state, bundleIDs: [owner], applicationPath: nil))
                else { return nil }
                entry.reviewedModification = modified
                return entry
            }.value
            if let entry, Safety.valid(entry, protected: state.protected) {
                state.pending = [entry]
            } else {
                state.message = "此项已变化、正在使用或属于受保护的系统配置。"
            }
        }
    }

    private func canReview(_ file: URL, job: MaintenanceJob) async -> Bool {
        if job == .preferences {
            return file.lastPathComponent.wholeMatch(of: #/[a-zA-Z0-9-]+(\.[a-zA-Z0-9_-]+){2,}\.plist/#) != nil
                && !file.lastPathComponent.lowercased().hasPrefix("com.apple.")
        }
        guard job == .agents else { return job == .windows }
        guard AppRule.physical(file, home), let identity = Identity(file), !identity.link,
            let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 4 * 1024 * 1024,
            let data = try? Data(contentsOf: file),
            let config = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let label = config["Label"] as? String, !label.lowercased().hasPrefix("com.apple."),
            label.wholeMatch(of: #/[A-Za-z0-9_.-]+/#) != nil
        else { return false }
        let status = await execute("/bin/launchctl", ["print", "gui/\(getuid())/" + label])
        return status.code != 0 && status.output.localizedCaseInsensitiveContains("could not find service")
    }

    func eject(_ file: URL) {
        let alert = NSAlert()
        alert.messageText = "弹出磁盘映像“" + file.lastPathComponent + "”？"
        alert.informativeText = "请先关闭映像中的应用和文件。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "弹出")
        if alert.runModal() == .alertSecondButtonReturn {
            Task {
                let current = await model.perform(.images)
                guard current.paths.contains(file) else {
                    state.message = "映像已变化，请重新检查。"
                    return
                }
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: file)
                    state.message = "已弹出磁盘映像"
                } catch { state.message = error.localizedDescription }
            }
        }
    }
}

struct AdvancedMaintenanceView: View {
    var snapshotsOnly = false
    @Environment(\.dismiss) private var dismiss
    @State private var reindex = false
    @State private var snapshots: [TimeMachineSnapshot] = []
    @State private var selection: Set<TimeMachineSnapshot> = []
    @State private var loading = true
    @State private var running = false
    @State private var confirming = false
    @State private var output = ""
    @State private var scanError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(snapshotsOnly ? "本地 Time Machine 快照" : "高级维护").font(.title2.bold())
                Spacer()
                Close { dismiss() }.disabled(running)
            }
            if !snapshotsOnly {
                GroupBox {
                    Toggle("重建启动磁盘的 Spotlight 索引", isOn: $reindex)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("重建完成前，搜索结果可能暂时不完整。")
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Text(snapshotsOnly ? "可用的本地恢复点" : "本地 Time Machine 快照").font(.headline)
                Spacer()
                if loading || running { ProgressView().controlSize(.small) }
                Button("刷新") { Task { await refresh() } }.disabled(loading || running)
            }
            if let scanError {
                Text(scanError).foregroundStyle(.secondary).textSelection(.enabled)
            } else if snapshots.isEmpty && !loading {
                Text("没有可选的本地快照").foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(snapshots) { snapshot in
                        Toggle(
                            snapshot.date,
                            isOn: Binding(
                                get: { selection.contains(snapshot) },
                                set: { if $0 { selection.insert(snapshot) } else { selection.remove(snapshot) } }
                            )
                        ).monospacedDigit()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 70, maxHeight: 150)
            Text("选择范围为启动盘的数据宗卷。删除会失去对应时间点的本地恢复能力。")
                .font(.caption).foregroundStyle(.secondary)
            if !output.isEmpty {
                ScrollView {
                    Text(output).font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 115)
            }
            HStack {
                Spacer()
                Button(running ? "等待系统授权或执行结果…" : "授权并执行…") { confirming = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(running || loading || (!reindex && selection.isEmpty))
            }
        }.padding(22).frame(width: 550)
            .interactiveDismissDisabled(running)
            .task { await refresh() }
            .alert("执行高级维护？", isPresented: $confirming) {
                Button("取消", role: .cancel) {}
                Button("继续", role: selection.isEmpty ? nil : .destructive) { Task { await run() } }
            } message: {
                Text(
                    (reindex ? "重建 Spotlight 索引。\n" : "")
                        + (selection.isEmpty ? "" : "永久移除 \(selection.count) 个所选快照。\n") + "请在 macOS 授权窗口确认所选操作。")
            }
    }

    private func refresh() async {
        loading = true
        let list = await TimeMachineSnapshot.current()
        snapshots = list.snapshots
        scanError = list.error
        selection.formIntersection(snapshots)
        loading = false
    }

    private func run() async {
        running = true
        let wanted = selection
        let index = reindex
        await refresh()
        let omitted = wanted.subtracting(selection).count
        let result = await AdminMaintenance.run(reindex: index, snapshots: selection)
        output =
            (omitted == 0 ? "" : "\(omitted) 个快照已经消失或无法核实。\n") + (result.code == 0 ? "执行完成\n" : "有任务未完成\n")
            + result.output
        reindex = false
        selection = []
        await refresh()
        running = false
    }
}
