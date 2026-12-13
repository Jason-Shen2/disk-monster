import AppKit
import CryptoKit
import SwiftUI

struct DiskItem: Identifiable, Codable {
    let url: URL
    let identity: Identity
    var size: Int64
    var skipped: Int
    let modified: Date
    let lastActivity: Date
    var pending = false
    var estimated: Bool?
    var containsSharedStorage: Bool?
    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var folder: Bool { identity.directory }
    var dormant: Bool { !folder && lastActivity < Date().addingTimeInterval(-365 * 86400) }
    var entry: Entry { Entry(url: url, identity: identity, size: size, group: "", hint: "", skipped: skipped) }
    var label: String {
        if pending && estimated == true { return "约 " + bytes(size) }
        if pending && size == 0 { return "计算中…" }
        if skipped > 0 && size == 0 { return "无法读取" }
        return (pending || skipped > 0 ? "≥ " : "") + bytes(size)
    }
    init?(_ url: URL, size: Int64? = nil) {
        var info = stat()
        guard let key = Identity(url), !key.link, lstat(url.path, &info) == 0 else { return nil }
        self.url = url
        identity = key
        self.size = size ?? Int64(info.st_blocks) * 512
        skipped = 0
        modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec))
        lastActivity = Date(
            timeIntervalSince1970: Double(
                max(info.st_atimespec.tv_sec, info.st_mtimespec.tv_sec, info.st_ctimespec.tv_sec)))
    }
}

struct DiskReport: Codable {
    static let currentMeasurementVersion = 2
    var root: URL
    var measurementVersion: Int? = Self.currentMeasurementVersion
    var items: [DiskItem] = []
    var largest: [DiskItem] = []
    var missing = 0
    var updated = Date()
    var attribution: [String: Int64]?
    var measuringPath: String?
    var scannedEntries: Int?
    var activePaths: Set<String>?
    var measuredFolders: [String: Int64]?
    var assigningSharedStorage: Bool?
    var approximate: Bool { items.contains { $0.estimated == true } }
    var prefix: String {
        approximate ? "约 " : remaining + skipped > 0 || assigningSharedStorage == true ? "≥ " : ""
    }
    func seeded(from prior: DiskReport?) -> DiskReport {
        guard let prior else { return self }
        var copy = self
        let earlier = Dictionary(prior.items.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for i in items.indices where items[i].pending {
            let item = items[i]
            let match = earlier[item.id].flatMap { $0.identity == item.identity ? $0.size : nil }
            if let bytes = match ?? prior.measuredFolders?[item.id], bytes > item.size {
                copy.items[i].size = bytes
                copy.items[i].estimated = true
            }
        }
        return copy
    }
    var total: Int64 { items.reduce(0) { $0 + $1.size } }
    var skipped: Int { missing + items.reduce(0) { $0 + $1.skipped } }
    var remaining: Int { items.reduce(0) { $0 + ($1.pending ? 1 : 0) } }
    var mostlyFiles: Bool { !items.isEmpty && items.filter { !$0.folder }.count * 3 >= items.count * 2 }
    var restricted: [DiskItem] { items.filter { $0.skipped > 0 } }
}

enum DiskAttribution {
    static let locations: [String: String] = [
        ".Trash": "废纸篓",
        "Library/Application Support/MobileSync/Backup": "iPhone 与 iPad 备份",
        "Library/Developer": "Xcode",
        "Library/Android": "Android SDK",
        ".codex": "Codex",
        ".claude": "Claude Code",
        ".ollama/models": "Ollama 模型",
        ".cache/lm-studio/models": "LM Studio 模型",
        "Library/Containers/com.docker.docker": "Docker Desktop",
    ]

    static func label(_ path: String, homeFolder: URL = home) -> String? {
        let personalPrefix = homeFolder.path + "/"
        if path.hasPrefix(personalPrefix), let label = locations[String(path.dropFirst(personalPrefix.count))] {
            return label
        }
        for prefix in ["/Applications/", personalPrefix + "Applications/"] where path.hasPrefix(prefix) {
            let name = path.dropFirst(prefix.count)
            if name.hasSuffix(".app"), !name.contains("/") { return String(name.dropLast(4)) }
        }
        return nil
    }
}

/// A bounded leaderboard receives a callback only when a regular file could enter the top 100.
final class DiskWalker {
    let token: ScanToken
    private var last = Date.distantPast
    private var report: DiskReport
    private let lock = NSLock()
    private var nextDirectory = 0
    private var measurements = [String: Int64]()
    private struct Inode: Hashable {
        let device: Int32
        let number: UInt64
    }
    private struct Clone: Hashable {
        let device: Int32
        let identifier: UInt64
        let bytes: Int64
    }
    private struct SharedFile {
        let url: URL
        let allocation: DMSharedAllocation
    }
    private var sharedFiles = [Inode: SharedFile]()
    private final class Branch {
        unowned let owner: DiskWalker
        let index: Int
        var visited = 0
        init(_ owner: DiskWalker, _ index: Int) {
            self.owner = owner
            self.index = index
        }
    }
    private var attributedBytes: [String: Int64] = [:]
    private let homeFolder: URL
    private let publish: (DiskReport) -> Void
    private var threshold: Int64 { report.largest.count < 100 ? 0 : report.largest.last?.size ?? 0 }
    init(root: URL, token: ScanToken, homeFolder: URL = home, progress: @escaping (DiskReport) -> Void) {
        self.token = token
        self.publish = progress
        self.report = DiskReport(root: root)
        self.homeFolder = homeFolder
    }
    private func rank(_ url: URL, size: Int64, shared: Bool? = nil) {
        guard size > threshold, var item = DiskItem(url, size: size), !item.folder else { return }
        item.containsSharedStorage = shared
        let n = report.largest.firstIndex { $0.size < size } ?? report.largest.count
        report.largest.insert(item, at: n)
        if report.largest.count > 100 { report.largest.removeLast() }
    }
    private func emit() {
        guard !token.cancelled, Date().timeIntervalSince(last) > 0.25 else { return }
        last = Date()
        var copy = report
        copy.measuredFolders = measurements
        copy.assigningSharedStorage = !sharedFiles.isEmpty
        copy.items.sort(by: Self.order)
        publish(copy)
    }
    static func order(_ a: DiskItem, _ b: DiskItem) -> Bool { a.size == b.size ? a.id < b.id : a.size > b.size }

    func run() throws -> DiskReport {
        let root = report.root
        let urls = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let checkClones = dm_supports_clones(root.path)
        for url in urls {
            if token.cancelled { throw CancellationError() }
            // Other mounted filesystems have their own picker entry.
            if root.path == "/" && ["Volumes", "dev", "net", "home"].contains(url.lastPathComponent) { continue }
            guard var node = DiskItem(url) else {
                if Identity(url)?.link != true { report.missing += 1 }
                continue
            }
            if node.folder {
                node.pending = true
                node.size = 0
            } else if node.size > 0 {
                let allocation = dm_shared_allocation(url.path, checkClones)
                if allocation.allocated_bytes > 0,
                    allocation.inode == node.identity.inode, allocation.device == node.identity.device
                {
                    deferSharedFile(url, allocation)
                    node.size = 0
                    node.containsSharedStorage = true
                } else {
                    rank(url, size: node.size)
                }
            }
            report.items.append(node)
        }
        // One lane begins the biggest branch immediately while others finish smaller siblings.
        let late = [
            "Library", "Users", "Applications", "System", "Containers", "Application Support", "Developer", ".git",
            "node_modules",
        ]
        var sorted = report.items.indices.filter { report.items[$0].folder }.sorted {
            (late.firstIndex(of: report.items[$0].name) ?? -1) < (late.firstIndex(of: report.items[$1].name) ?? -1)
        }
        if let primary = sorted.firstIndex(where: {
            report.items[$0].name == (root.path == "/" ? "Users" : "Library")
        }) {
            sorted.insert(sorted.remove(at: primary), at: 0)
        }
        let jobs = sorted
        report.activePaths = []
        report.scannedEntries = report.items.count - jobs.count
        emit()
        if !jobs.isEmpty {
            DispatchQueue.concurrentPerform(iterations: min(3, jobs.count)) { _ in
                while !self.token.cancelled {
                    let job: (Int, URL, Int64)? = self.lock.withLock {
                        guard self.nextDirectory < jobs.count else { return nil }
                        let pos = jobs[self.nextDirectory]
                        self.nextDirectory += 1
                        let url = self.report.items[pos].url
                        self.report.activePaths?.insert(url.path)
                        self.report.measuringPath = url.path
                        self.emit()
                        return (pos, url, self.threshold)
                    }
                    guard let (position, url, limit) = job else { return }
                    self.measure(url, position: position, limit: limit)
                }
            }
        }
        if token.cancelled { throw CancellationError() }
        try attributeSharedFiles()
        report.measuredFolders = measurements
        report.measuringPath = nil
        report.items.sort(by: Self.order)
        report.attribution = Dictionary(
            attributedBytes.sorted { $0.value > $1.value }.prefix(120).map { ($0.key, $0.value) },
            uniquingKeysWith: max)
        report.updated = Date()
        return report
    }
    // Keep the first path in lexical order for each inode. Once all branches finish,
    // charge a shared APFS data fork to just one of the inodes that reference it.
    // Delaying attribution keeps directory totals independent of worker scheduling.
    private func deferSharedFile(_ url: URL, _ allocation: DMSharedAllocation) {
        let key = Inode(device: allocation.device, number: allocation.inode)
        if let existing = sharedFiles[key], existing.url.path <= url.path { return }
        sharedFiles[key] = SharedFile(url: url, allocation: allocation)
    }

    private func attributeSharedFiles() throws {
        guard !sharedFiles.isEmpty else { return }
        let positions = Dictionary(uniqueKeysWithValues: report.items.enumerated().map { ($1.id, $0) })
        var clones = Set<Clone>()
        for file in sharedFiles.values.sorted(by: { $0.url.path < $1.url.path }) {
            if token.cancelled { throw CancellationError() }
            let allocation = file.allocation
            var size = allocation.allocated_bytes
            if allocation.clone_id != 0 {
                let key = Clone(
                    device: allocation.device, identifier: allocation.clone_id, bytes: allocation.shared_data_bytes)
                if !clones.insert(key).inserted { size -= allocation.shared_data_bytes }
            }
            guard size > 0 else { continue }
            rank(file.url, size: size, shared: true)
            var cursor = file.url
            while cursor.path != report.root.path {
                let path = cursor.path
                if let bytes = measurements[path] { measurements[path] = bytes + size }
                if let bytes = attributedBytes[path] { attributedBytes[path] = bytes + size }
                if let position = positions[path] { report.items[position].size += size }
                let parent = cursor.deletingLastPathComponent()
                if parent.path == path { break }
                cursor = parent
            }
        }
        sharedFiles.removeAll()
    }

    // Callback contexts live for exactly one synchronous descriptor walk. All shared
    // report mutations and publications run in lock order, never during filesystem IO.
    private func measure(_ url: URL, position: Int, limit: Int64) {
        var skipped: Int32 = 0
        let branch = Branch(self, position)
        let size = withExtendedLifetime(branch) {
            dm_analyze(
                url.path, token.handle, &skipped, Unmanaged.passUnretained(branch).toOpaque(),
                { ctx, path, amount in
                    let walker = Unmanaged<Branch>.fromOpaque(ctx!).takeUnretainedValue().owner
                    return walker.lock.withLock {
                        if let path, let value = String(validatingUTF8: path) {
                            walker.rank(URL(fileURLWithPath: value, isDirectory: false), size: amount)
                        }
                        return walker.threshold
                    }
                },
                { ctx, amount, errors, visited, path in
                    let branch = Unmanaged<Branch>.fromOpaque(ctx!).takeUnretainedValue()
                    let walker = branch.owner
                    walker.lock.withLock {
                        walker.report.items[branch.index].size = amount
                        walker.report.items[branch.index].skipped = Int(errors)
                        let count = Int(clamping: visited)
                        walker.report.scannedEntries = (walker.report.scannedEntries ?? 0) + count - branch.visited
                        branch.visited = count
                        if let path, let value = String(validatingUTF8: path) {
                            walker.report.measuringPath = (value as NSString).deletingLastPathComponent
                        }
                        walker.emit()
                    }
                },
                { ctx, path, amount, depth in
                    let walker = Unmanaged<Branch>.fromOpaque(ctx!).takeUnretainedValue().owner
                    guard let path, let name = String(validatingUTF8: path) else { return }
                    let attributed = DiskAttribution.label(name, homeFolder: walker.homeFolder) != nil
                    guard attributed || depth == 1 || amount >= 16_000_000 else { return }
                    walker.lock.withLock {
                        if attributed { walker.attributedBytes[name] = amount }
                        if walker.measurements.count < 2048 { walker.measurements[name] = amount }
                    }
                },
                { ctx, path, allocation in
                    let branch = Unmanaged<Branch>.fromOpaque(ctx!).takeUnretainedValue()
                    guard let path, let value = String(validatingUTF8: path) else { return false }
                    let walker = branch.owner
                    walker.lock.withLock {
                        walker.deferSharedFile(URL(fileURLWithPath: value, isDirectory: false), allocation)
                        walker.report.items[branch.index].containsSharedStorage = true
                    }
                    return true
                }, limit)
        }
        let identity = Identity(url)
        lock.withLock {
            report.items[position].size = size
            report.items[position].skipped = Int(skipped) + (identity == report.items[position].identity ? 0 : 1)
            report.items[position].pending = false
            report.activePaths?.remove(url.path)
            emit()
        }
    }

}

struct AnalysisCache {
    static let shared = AnalysisCache(
        directory: home.appendingPathComponent("Library/Caches/local.diskmonster.app/Analysis"))
    let directory: URL
    func file(_ root: URL) -> URL {
        let hash = SHA256.hash(data: Data(root.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(hash + ".json")
    }
    func read(_ root: URL) -> DiskReport? {
        guard let data = try? Data(contentsOf: file(root)),
            let result = try? JSONDecoder().decode(DiskReport.self, from: data),
            result.measurementVersion == DiskReport.currentMeasurementVersion,
            result.root.path == root.path, result.remaining == 0, result.assigningSharedStorage != true,
            result.items.allSatisfy({ $0.url.deletingLastPathComponent().path == root.path }),
            result.largest.allSatisfy({ root.path == "/" || $0.url.inside(root) })
        else { return nil }
        return result
    }
    func invalidate(_ roots: Set<String>) {
        guard directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path else { return }
        for path in roots {
            let snapshot = file(URL(fileURLWithPath: path, isDirectory: true))
            if Identity(snapshot)?.directory == false { try? FileManager.default.removeItem(at: snapshot) }
        }
    }
    func write(_ report: DiskReport) {
        guard report.remaining == 0, report.assigningSharedStorage != true, report.items.count < 20000 else {
            return
        }
        let fm = FileManager.default
        guard directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path else { return }
        do {
            try fm.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(report).write(to: file(report.root), options: .atomic)
            let entries = children(directory).filter {
                $0.pathExtension == "json" && $0.deletingPathExtension().lastPathComponent.count == 64
            }
            let sorted = entries.sorted { ($0.changed ?? .distantPast) > ($1.changed ?? .distantPast) }
            for old in sorted.dropFirst(20) {
                let history = old.deletingPathExtension().appendingPathExtension("history")
                for file in [old, history] where Identity(file)?.directory == false {
                    try? fm.removeItem(at: file)
                }
            }
        } catch { return }
    }
}
extension URL {
    fileprivate var changed: Date? {
        try? resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

@MainActor final class Analyzer: ObservableObject {
    @Published var root = home
    @Published var report: DiskReport?
    @Published var previous: [String: Int64] = [:]
    @Published var baseline: DiskBaseline?
    @Published var busy = false
    @Published var error: String?
    @Published var multi = false
    @Published var selection: [String: Entry] = [:]
    @Published var cached = false
    @Published var volume: (total: Int64, used: Int64) = (0, 0)
    @Published var trail: [URL] = []
    @Published private(set) var forwardTrail: [URL] = []
    @Published private(set) var paused = false
    @Published var largest = false
    @Published var reviewing = false
    @Published private(set) var livePath: String?
    @Published private(set) var expectedSize: Int64?
    private var recent = [DiskReport]()
    func finishSelecting() {
        reviewing = false
        multi = false
        selection.removeAll()
    }
    func beginSelecting() {
        reviewing = false
        multi = true
    }
    func showOverview() {
        token?.cancel()
        report = nil
        busy = false
        paused = false
        error = nil
        livePath = nil
        trail = []
        forwardTrail = []
        finishSelecting()
    }
    private var token: ScanToken?
    private var dirty = Set<String>()
    private let worker = DispatchQueue(label: "diskmonster.analysis", qos: .utility)
    private let cache: AnalysisCache
    init(cache: AnalysisCache = .shared) { self.cache = cache }
    func go(_ url: URL, force: Bool = false, record: Bool = true) {
        let url = url.standardizedFileURL
        if force {
            var ancestor = url
            while ancestor.path != "/" {
                ancestor = ancestor.deletingLastPathComponent()
                dirty.insert(ancestor.path)
            }
        }
        if record && url.path != root.path {
            if report != nil { trail.append(root) }
            forwardTrail = []
        }
        token?.cancel()
        let job = ScanToken()
        token = job
        let refresh = force || dirty.contains(url.path)
        let source = report
        if let source, !dirty.contains(source.root.path), source.items.count < 10000 {
            recent.removeAll { $0.root.path == source.root.path }
            recent.insert(source, at: 0)
            recent = Array(recent.prefix(10))
        }
        let remembered = recent.first { $0.root.path == url.path }
        let parent = source.flatMap { url.inside($0.root) && url.path != $0.root.path ? $0 : nil }
        let known = parent?.items.first { $0.id == url.path && !$0.pending && $0.skipped == 0 }?.size
        expectedSize = known ?? parent?.measuredFolders?[url.path]
        livePath = url.path
        report = remembered
        reviewing = false
        if url.path != root.path { volume = (0, 0) }
        root = url
        error = nil
        paused = false
        cached = remembered != nil
        busy = true
        if source?.root.path != url.path { largest = false }
        previous = [:]
        baseline = nil
        worker.async { [weak self, cache] in
            guard !job.cancelled else { return }
            let old = cache.read(url)
            let seed = remembered ?? old ?? parent
            let fresh =
                !refresh
                && old.map {
                    Date().timeIntervalSince($0.updated) < 6 * 3600 && $0.skipped == 0 && $0.attribution != nil
                        && ((try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                            ?? .distantFuture) <= $0.updated
                } == true
            let values = try? url.resourceValues(forKeys: [
                .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeUUIDStringKey,
            ])
            let capacity = Int64(values?.volumeTotalCapacity ?? 0)
            let free = Int64(values?.volumeAvailableCapacity ?? 0)
            let volumeID = values?.volumeUUIDString ?? ""
            let older = cache.history(url, volumeID: volumeID, at: Date()).last {
                Date().timeIntervalSince($0.date) >= 86400
            }
            let before = Dictionary(
                (old?.items ?? []).filter { $0.skipped == 0 }.map { ($0.id, $0.size) }, uniquingKeysWith: max)
            DispatchQueue.main.async { [weak self] in
                guard !job.cancelled, let self else { return }
                self.volume = (capacity, max(0, capacity - free))
                self.previous = before
                self.baseline = older
                if let old, !refresh, remembered == nil || fresh {
                    self.report = old
                    self.cached = true
                }
                if fresh {
                    self.busy = false
                    self.livePath = nil
                }
            }
            guard !fresh else { return }
            do {
                let result = try DiskWalker(root: url, token: job) { [weak self] partial in
                    let preview = partial.seeded(from: seed)
                    DispatchQueue.main.async { [weak self] in
                        guard !job.cancelled, let self else { return }
                        self.livePath = partial.measuringPath
                        self.report = preview
                        self.cached = false
                    }
                }.run()
                if !job.cancelled {
                    cache.write(result)
                    cache.record(result, used: capacity - free, volumeID: volumeID)
                }
                DispatchQueue.main.async { [weak self] in
                    guard !job.cancelled, let self else { return }
                    self.livePath = nil
                    self.report = result
                    self.cached = false
                    self.dirty.remove(url.path)
                    self.busy = false
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    guard !job.cancelled, let self else { return }
                    self.error = message
                    self.busy = false
                    self.cached = self.report != nil
                }
            }
        }
    }
    func cancel() {
        token?.cancel()
        busy = false
        paused = true
        if report == nil { error = "已停止扫描" }
    }
    func back() {
        if let last = trail.popLast() {
            forwardTrail.append(root)
            go(last, record: false)
        } else if root.path != "/" {
            forwardTrail.append(root)
            go(root.deletingLastPathComponent(), record: false)
        }
    }
    func up() {
        guard root.path != "/" else { return }
        go(root.deletingLastPathComponent())
    }
    func forward() {
        guard let next = forwardTrail.popLast() else { return }
        trail.append(root)
        go(next, record: false)
    }
    func toggle(_ item: DiskItem, protected: [String]) {
        if selection.removeValue(forKey: item.id) != nil {
            if selection.isEmpty { reviewing = false }
            return
        }
        guard !item.pending, Safety.canTrash(item.entry, protected: protected),
            !selection.values.contains(where: { item.url.inside($0.url) })
        else { return }
        selection = selection.filter { !$0.value.url.inside(item.url) }
        selection[item.id] = item.entry
        multi = true
    }
    private func pathsThroughRoot(_ paths: Set<String>) -> Set<String> {
        var affected = Set<String>()
        for path in paths {
            var current = URL(fileURLWithPath: path, isDirectory: true)
            while affected.insert(current.path).inserted && current.path != "/" {
                current = current.deletingLastPathComponent()
            }
        }
        return affected
    }
    @discardableResult private func invalidate(_ paths: Set<String>) -> Set<String> {
        let affected = pathsThroughRoot(paths)
        dirty.formUnion(affected)
        recent.removeAll { affected.contains($0.root.path) }
        // Order invalidation after any outstanding writes and before the next read.
        worker.async { [cache] in cache.invalidate(affected) }
        return affected
    }
    func restored(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        guard !paths.isEmpty else { return }
        invalidate(paths)
        if report != nil && dirty.contains(root.path) { go(root, force: true) }
    }
    func removed(_ paths: Set<String>) {
        guard !paths.isEmpty else { return }
        func moved(_ url: URL) -> Bool {
            var current = url
            while !paths.contains(current.path) {
                if current.path == "/" { return false }
                current = current.deletingLastPathComponent()
            }
            return true
        }
        let invalidatedRoots = (recent.map(\.root) + [root] + trail + forwardTrail).filter(moved)
        let affected = invalidate(paths.union(invalidatedRoots.map(\.path)))
        selection = selection.filter { !affected.contains($0.key) && !moved($0.value.url) }
        if selection.isEmpty { finishSelecting() }
        trail.removeAll(where: moved)
        forwardTrail.removeAll(where: moved)
        if moved(root) {
            var ancestor = root
            while ancestor.path != "/" && (moved(ancestor) || Identity(ancestor) == nil) {
                ancestor = ancestor.deletingLastPathComponent()
            }
            if trail.last?.path == ancestor.path { trail.removeLast() }
            go(ancestor, force: true, record: false)
        } else if report != nil && dirty.contains(root.path) {
            go(root, force: true)
        }
    }
}

/// One baseline per day and folder. A volume delta and the observed changes under this
/// folder have different scopes, so the UI reports them separately.
struct DiskBaseline: Codable {
    let date: Date
    let used: Int64
    let volumeID: String
    let measurementVersion: Int?
    let sizes: [String: Int64]
    let attribution: [String: Int64]?
    init(_ report: DiskReport, used: Int64, volumeID: String) {
        self.date = report.updated
        self.used = used
        self.volumeID = volumeID
        measurementVersion = report.measurementVersion
        attribution = report.attribution
        // Exclude incomplete measurements and avoid retaining a full file listing for history.
        self.sizes = Dictionary(
            report.items.prefix(60).filter { $0.skipped == 0 && !$0.pending }.map { ($0.id, $0.size) },
            uniquingKeysWith: max)
    }
    func changes(in report: DiskReport) -> [(DiskItem, Int64)] {
        report.items.compactMap { item -> (DiskItem, Int64)? in
            guard let prior = sizes[item.id], !item.pending, item.skipped == 0, item.size > prior else {
                return nil
            }
            return (item, item.size - prior)
        }.sorted { $0.1 > $1.1 }
    }
    func growthByOwner(in report: DiskReport, homeFolder: URL = home) -> [(
        path: String, label: String, growth: Int64
    )] {
        (report.attribution ?? [:]).compactMap { path, size in
            guard let previous = attribution?[path], size > previous,
                let label = DiskAttribution.label(path, homeFolder: homeFolder)
            else {
                return nil
            }
            return (path, label, size - previous)
        }.sorted { $0.growth > $1.growth }
    }
}

extension AnalysisCache {
    private func historyURL(_ root: URL) -> URL {
        file(root).deletingPathExtension().appendingPathExtension("history")
    }
    func history(_ root: URL, volumeID: String, at now: Date) -> [DiskBaseline] {
        guard !volumeID.isEmpty, let data = try? Data(contentsOf: historyURL(root)),
            let rows = try? JSONDecoder().decode([DiskBaseline].self, from: data)
        else { return [] }
        return rows.filter {
            $0.measurementVersion == DiskReport.currentMeasurementVersion && $0.volumeID == volumeID
                && (0...30 * 86400).contains(now.timeIntervalSince($0.date))
        }
    }
    func record(_ report: DiskReport, used: Int64, volumeID: String) {
        guard directory.resolvingSymlinksInPath().path == directory.standardizedFileURL.path, used > 0,
            !volumeID.isEmpty, report.remaining == 0, report.items.count < 20000
        else { return }
        let past = history(report.root, volumeID: volumeID, at: report.updated)
        let today = past.last.map { Calendar.current.isDate($0.date, inSameDayAs: report.updated) } ?? false
        if today && (past.last?.attribution != nil || report.attribution == nil) { return }
        let baseline = DiskBaseline(report, used: used, volumeID: volumeID)
        let previous = today ? Array(past.dropLast()) : past
        try? JSONEncoder().encode(previous + [baseline]).write(to: historyURL(report.root), options: .atomic)
    }
}
