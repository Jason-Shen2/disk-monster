import AppKit
import SwiftUI

let home = FileManager.default.homeDirectoryForCurrentUser
extension URL {
    var short: String { (path as NSString).abbreviatingWithTildeInPath }
    func inside(_ root: URL) -> Bool {
        path == root.path || path.hasPrefix(root.path == "/" ? "/" : root.path + "/")
    }
    func reveal() { NSWorkspace.shared.activateFileViewerSelecting([self]) }
}
func bytes(_ count: Int64) -> String {
    let value = Double(count)
    let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    let i = min(5, max(0, Int(log10(max(1, value)) / 3)))
    let number = value / pow(1000, Double(i))
    return String(
        format: i == 0 || number >= 100 ? "%.0f %@" : number >= 10 ? "%.1f %@" : "%.2f %@", number, units[i])
}

struct Identity: Equatable, Codable {
    let device: dev_t
    let inode: ino_t
    let birthSeconds: Int
    let created: Int
    let directory: Bool
    let link: Bool
    init?(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
        birthSeconds = info.st_birthtimespec.tv_sec
        created = info.st_birthtimespec.tv_nsec
        directory = info.st_mode & S_IFMT == S_IFDIR
        link = info.st_mode & S_IFMT == S_IFLNK
    }
}
struct Entry: Identifiable {
    var id: String { url.path }
    let url: URL
    let identity: Identity
    let size: Int64
    let group: String
    let hint: String
    let skipped: Int
    var policy: FilePolicy? = nil
    var reviewedModification: Date? = nil
    var name: String { url.lastPathComponent }
    var directory: Bool { identity.directory }
    var app: Bool { url.pathExtension == "app" }
}

final class ScanToken: @unchecked Sendable {
    let handle = dm_new()!
    var cancelled: Bool { dm_cancelled(handle) }
    func cancel() { dm_cancel(handle) }
    deinit { dm_free(handle) }

    func item(_ url: URL, _ group: String = "", _ hint: String = "", policy: FilePolicy? = nil) -> Entry? {
        guard !cancelled, let identity = Identity(url), !identity.link else { return nil }
        var skipped: Int32 = 0
        let size = dm_size(url.path, handle, &skipped)
        guard !cancelled, Identity(url) == identity else { return nil }
        return Entry(
            url: url, identity: identity, size: size, group: group, hint: hint, skipped: Int(skipped),
            policy: policy)
    }
}

func children(_ folder: URL) -> [URL] {
    guard Identity(folder)?.directory == true else { return [] }
    return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
}

enum ScanKind {
    case clean
    case ai(Int, claude: Int? = nil)
    case disk(URL)
    case apps

    func run(_ token: ScanToken, base: URL = home, progress: (String) -> Void) -> ([Entry], String?) {
        var targets: [(URL, String, String)] = []
        var policies: [String: FilePolicy] = [:]
        var error: String?
        func add(_ path: String, _ group: String, _ hint: String) {
            targets.append((base.appendingPathComponent(path), group, hint))
        }
        func folder(_ path: String, _ group: String, _ hint: String, filter: (URL) -> Bool = { _ in true }) {
            let url = base.appendingPathComponent(path)
            guard url.resolvingSymlinksInPath().inside(base) else { return }
            for child in children(url) where filter(child) {
                targets.append((child, group, hint))
            }
        }

        switch self {
        case .clean:
            folder("Library/Caches", "应用缓存", "应用下次打开时可能需要重新下载数据") {
                !$0.lastPathComponent.hasPrefix("com.apple.")
                    && !AppRule.sharedParents.contains($0.lastPathComponent.lowercased())
                    && !AppRule.retainCache("Library/Caches/" + $0.lastPathComponent)
            }
            folder("Library/Caches", "系统缓存", "系统按需重建，建议先退出相关应用") {
                $0.lastPathComponent.hasPrefix("com.apple.")
                    && !AppRule.sharedParents.contains($0.lastPathComponent.lowercased())
            }
            let downloadCutoff = Date().addingTimeInterval(-30 * 86400)
            folder("Library/Caches/Homebrew/downloads", "Homebrew 下载缓存", "较旧的已完成下载。下次安装时可能需要重新下载。") { url in
                guard !url.lastPathComponent.hasSuffix(".incomplete"),
                    let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                    values.isRegularFile == true, let date = values.contentModificationDate
                else { return false }
                return date < downloadCutoff
            }
            folder("Library/Logs", "日志与诊断", "移除后将失去历史诊断记录")
            folder("Library/Developer/Xcode/DerivedData", "Xcode 构建", "再次编译时会重新构建")
            folder("Library/Developer/Xcode/iOS DeviceSupport", "设备支持", "连接真机调试时可能需要重新生成")
            for path in [
                ".npm/_cacache", ".cache/pip", ".cache/uv", ".cargo/registry/cache", ".gradle/caches",
                ".cache/go-build", ".yarn/berry/cache",
            ] {
                add(path, "开发工具缓存", "下次构建可能需要联网")
            }
            folder("Downloads", "下载的安装包", "请确认已安装且不再需要保留") {
                ["dmg", "pkg", "xip"].contains($0.pathExtension.lowercased())
            }
            folder("Library/Application Support/MobileSync/Backup", "本地设备备份", "可能是唯一的设备备份，请谨慎选择")
            var existing = Set(targets.map { $0.0.path })
            for rule in AppRule.catalog where !rule.vendor {
                if token.cancelled { return ([], nil) }
                let policy = FilePolicy(kind: .cache, bundleIDs: rule.ids, applicationPath: nil)
                let title = AppGuide.all.first { $0.id == rule.slug }?.title ?? rule.slug
                let byID = rule.ids.flatMap { ["Caches/" + $0, "Caches/" + $0 + ".ShipIt"] }
                for path in rule.cachePaths(base: base) + byID {
                    let url = base.appendingPathComponent("Library/" + path)
                    guard !AppRule.retainCache("Library/" + path),
                        Identity(url) != nil, AppRule.physical(url, base)
                    else { continue }
                    policies[url.path] = policy
                    guard existing.insert(url.path).inserted else { continue }
                    targets.append((url, title + " 缓存", rule.advice))
                }
            }
        case .ai(let codexDays, let claudeDays):
            for tool in ["Claude", "Cursor", "Codex", "Windsurf", "ChatGPT", "Antigravity", "Kiro", "Zed"] {
                for path in [
                    "Cache", "Code Cache", "GPUCache", "CachedData", "CachedExtensionVSIXs", "DawnGraphiteCache",
                    "DawnWebGPUCache", "logs",
                ] {
                    add("Library/Application Support/\(tool)/\(path)", "缓存与临时文件", "\(tool) · 缓存可重建，日志无法恢复")
                }
            }
            for path in [
                ".codex/log", ".codex/tmp", ".claude/debug", ".claude/cache", ".cache/claude", ".cache/codex",
                ".cache/opencode", ".gemini/tmp/telemetry",
            ] {
                add(path, "缓存与临时文件", "退出相关工具后再处理")
            }
            for (path, name, days) in [
                (".codex/sessions", "Codex", codexDays), (".codex/archived_sessions", "Codex", codexDays),
                (".claude/projects", "Claude Code", claudeDays ?? codexDays),
            ] where days > 0 {
                let before = Date().addingTimeInterval(-Double(days) * 86400)
                let root = base.appendingPathComponent(path)
                guard AppRule.physical(root, base), Identity(root)?.directory == true,
                    let enumerator = FileManager.default.enumerator(
                        at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                        options: [.skipsPackageDescendants])
                else { continue }
                for case let file as URL in enumerator {
                    if token.cancelled { return ([], nil) }
                    guard file.pathExtension == "jsonl",
                        let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                            .contentModificationDate, modified < before
                    else { continue }
                    targets.append(
                        (
                            file, "\(name) 旧会话",
                            "最后修改于 \(modified.formatted(date: .abbreviated, time: .omitted)) · 移除后可能无法继续会话"
                        ))
                }
            }
            for path in [".codex/worktrees", ".claude/worktrees"] {
                folder(path, "工作树（仅查看）", "请在对应工具中检查未提交的更改后移除")
            }
            for path in [
                ".claude", ".codex", ".gemini", ".cursor", ".windsurf", ".ollama/models", ".lmstudio/models",
                ".config/opencode",
            ] {
                add(path, "工具与模型（仅查看）", "目录总量可能包含上方项目，不计入清理总量")
            }
        case .disk(let root):
            do {
                let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                targets = urls.map { ($0, "", "") }
            } catch let failure { error = failure.localizedDescription }
        case .apps:
            for root in [
                URL(fileURLWithPath: "/Applications"), base.appendingPathComponent("Applications"),
                URL(fileURLWithPath: "/System/Applications"),
            ] {
                for url in children(root) + children(root.appendingPathComponent("Utilities"))
                where url.pathExtension == "app" {
                    let id = Bundle(url: url)?.bundleIdentifier ?? ""
                    let rule = AppRule.match(id)
                    policies[url.path] = FilePolicy(
                        kind: rule?.vendor == true ? .vendor : .app, bundleIDs: rule?.ids ?? [id],
                        applicationPath: nil)
                    targets.append((url, "App", rule?.advice ?? ""))
                }
            }
        }
        var result = [Entry]()
        var last = Date.distantPast
        for (index, target) in targets.enumerated() {
            if token.cancelled { return ([], nil) }
            if Date().timeIntervalSince(last) > 0.1 {
                progress("\(index + 1) / \(targets.count)   ·   \(target.0.lastPathComponent)")
                last = Date()
            }
            switch self {
            case .clean, .ai:
                guard AppRule.physical(target.0, base) else { continue }
            default: break
            }
            if let entry = token.item(target.0, target.1, target.2, policy: policies[target.0.path]) {
                if case .clean = self, entry.size == 0 { continue }
                result.append(entry)
            }
        }
        return (result.sorted { $0.size > $1.size }, error)
    }
}

@MainActor final class Scan: ObservableObject {
    @Published var entries: [Entry] = []
    @Published var progress: String?
    @Published var finished = false
    @Published var error: String?
    @Published var selected: Set<String> = []
    private var current: ScanToken?
    var busy: Bool { progress != nil }
    var total: Int64 { entries.filter { !$0.group.contains("仅查看") }.reduce(0) { $0 + $1.size } }
    func cancel() {
        current?.cancel()
        current = nil
        progress = nil
    }
    func start(_ kind: ScanKind) {
        cancel()
        let token = ScanToken()
        current = token
        progress = "正在准备…"
        selected = []
        error = nil
        finished = false
        entries = []
        DispatchQueue.global(qos: .userInitiated).async {
            let result = kind.run(token) { line in
                DispatchQueue.main.async { if !token.cancelled { self.progress = line } }
            }
            DispatchQueue.main.async {
                guard !token.cancelled else { return }
                self.entries = result.0
                self.error = result.1
                self.progress = nil
                self.finished = true
            }
        }
    }
}

enum Safety {
    static func protected(_ url: URL, by paths: [String]) -> Bool {
        paths.contains {
            let other = URL(fileURLWithPath: $0)
            return url.inside(other) || other.inside(url)
        }
    }
    static func canTrash(_ entry: Entry, protected paths: [String]) -> Bool {
        let url = entry.url.standardizedFileURL
        guard entry.policy?.locked != true, entry.skipped == 0, !entry.group.contains("仅查看"),
            !protected(url, by: paths),
            !Bundle.main.bundleURL.inside(url), !entry.identity.link
        else { return false }
        let apps = URL(fileURLWithPath: "/Applications")
        if url.inside(apps) { return entry.app && url != apps && entry.group == "App" }
        guard url.inside(home), url != home else { return false }
        let relative = String(url.path.dropFirst(home.path.count + 1))
        if AppRule.retainCache(relative) { return false }
        let parts = relative.split(separator: "/")
        guard let first = parts.first, ![".Trash", ".ssh", ".gnupg", ".aws", ".config", ".kube"].contains(first)
        else { return false }
        if first == "Library" {
            if entry.policy?.kind == .cache, entry.policy?.bundleIDs == ["com.tencent.xinWeChat"],
                AppRule.allowedWeChatCache(relative)
            {
                return true
            }
            if entry.group == "失效的用户后台服务" {
                return parts.count == 3 && parts[1] == "LaunchAgents" && url.pathExtension == "plist"
            }
            if parts.count == 3, parts[1] == "Caches", AppRule.sharedParents.contains(parts[2].lowercased()) {
                return false
            }
            guard parts.count >= 3,
                [
                    "Caches", "Logs", "Developer", "Application Support", "Preferences", "Saved Application State",
                    "HTTPStorages", "WebKit",
                ].contains(parts[1])
            else { return false }
            if entry.group.isEmpty { return ["Caches", "Logs"].contains(parts[1]) }
        }
        if first.hasPrefix(".") && entry.group.isEmpty { return false }
        return parts.count > 1
            || (!first.hasPrefix(".")
                && ![
                    "Desktop", "Documents", "Downloads", "Applications", "Music", "Movies", "Pictures", "Public",
                    "Sites", "Library",
                ].contains(first))
    }

    // Recheck the file identity and parent path immediately before handing off to Finder.
    @discardableResult
    static func moveToTrash(_ entry: Entry, protected paths: [String]) throws -> URL? {
        guard valid(entry, protected: paths) else { throw CocoaError(.fileWriteNoPermission) }
        var result: NSURL?
        try FileManager.default.trashItem(at: entry.url, resultingItemURL: &result)
        return result as URL?
    }

    static func valid(_ entry: Entry, protected paths: [String]) -> Bool {
        let url = entry.url
        guard canTrash(entry, protected: paths), Identity(url) == entry.identity,
            url.resolvingSymlinksInPath().path == url.standardizedFileURL.path
        else { return false }
        if let reviewedModification = entry.reviewedModification {
            return (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                == reviewedModification
        }
        return true
    }
}

struct TrashReceipt {
    let original: URL
    let moved: URL
    let identity: Identity

    func restore(protected: [String]) throws {
        let parent = original.deletingLastPathComponent()
        guard !Safety.protected(original, by: protected), !identity.link,
            Identity(moved) == identity, Identity(original) == nil,
            parent.resolvingSymlinksInPath().path == parent.standardizedFileURL.path,
            moved.resolvingSymlinksInPath().path == moved.standardizedFileURL.path,
            Identity(parent)?.device == identity.device
        else { throw CocoaError(.fileWriteNoPermission) }
        // RENAME_EXCL ensures a newly created file at the destination is never overwritten.
        guard renamex_np(moved.path, original.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
