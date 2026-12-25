import SQLite3
import XCTest

@testable import DiskMonster

final class DiskMonsterTests: XCTestCase {
    let fm = FileManager.default
    var folder: URL!
    override func setUpWithError() throws {
        folder = home.appendingPathComponent("Library/Caches/local.diskmonster.tests-\(UUID())")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
    }
    func testDiskAndSymlinks() throws {
        let sub = folder.appendingPathComponent("sub")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let file = sub.appendingPathComponent("data")
        try Data(repeating: 127, count: 8192).write(to: file)
        try fm.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: sub)
        try fm.createSymbolicLink(at: sub.appendingPathComponent("cycle"), withDestinationURL: folder)
        let (entries, error) = ScanKind.disk(folder).run(ScanToken()) { _ in }
        XCTAssertNil(error)
        XCTAssertEqual(entries.map(\.name), ["sub"])
        XCTAssertGreaterThan(entries[0].size, 0)
        XCTAssertTrue(Safety.valid(entries[0], protected: []))
        XCTAssertFalse(Safety.valid(entries[0], protected: [file.path]))
        XCTAssertFalse(Safety.valid(entries[0], protected: [folder.path]))
    }
    func testIdentityBeforeTrash() throws {
        let a = folder.appendingPathComponent("a")
        try Data([1]).write(to: a)
        let entry = try XCTUnwrap(ScanToken().item(a))
        try fm.moveItem(at: a, to: folder.appendingPathComponent("b"))
        try Data([2]).write(to: a)
        XCTAssertFalse(Safety.valid(entry, protected: []))
    }
    func testReadOnlyAndCancellation() throws {
        let token = ScanToken()
        let item = try XCTUnwrap(token.item(folder, "工作树（仅查看）"))
        XCTAssertFalse(Safety.canTrash(item, protected: []))
        token.cancel()
        XCTAssertNil(token.item(folder))
    }
    func testSystemAndHomeProtection() throws {
        let id = try XCTUnwrap(Identity(folder))
        for url in [
            home, home.appendingPathComponent("Documents"), home.appendingPathComponent(".ssh/key"),
            URL(fileURLWithPath: "/System/Applications/Mail.app"),
        ] {
            let item = Entry(url: url, identity: id, size: 0, group: "", hint: "", skipped: 0)
            XCTAssertFalse(Safety.canTrash(item, protected: []))
        }
    }
    func testAreaAndCoverage() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 520)
        let weights: [Double] = [55, 20, 13, 10, 2]
        let result = TreeLayout.rectangles(weights, in: frame)
        XCTAssertEqual(result.count, weights.count)
        for (i, rect) in result.enumerated() {
            XCTAssertEqual(rect.width * rect.height, frame.width * frame.height * weights[i] / 100, accuracy: 0.001)
            for prior in result.prefix(i) {
                let overlap = rect.intersection(prior)
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.001)
            }
        }
    }
    func testTrashAndRestoreOwnFixture() throws {
        let file = folder.appendingPathComponent(UUID().uuidString + ".txt")
        let payload = Data("disk monster test".utf8)
        try payload.write(to: file)
        let entry = try XCTUnwrap(ScanToken().item(file))
        XCTAssertThrowsError(try Safety.moveToTrash(entry, protected: [folder.path]))
        XCTAssertTrue(fm.fileExists(atPath: file.path))
        let inTrash = try XCTUnwrap(Safety.moveToTrash(entry, protected: []))
        XCTAssertFalse(fm.fileExists(atPath: file.path))
        try fm.moveItem(at: inTrash, to: file)
        XCTAssertEqual(try Data(contentsOf: file), payload)
    }
    func fixture(_ path: String) throws -> URL {
        let url = folder.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x61, count: 8192).write(to: url)
        return url
    }
    func testCleanupClassification() throws {
        _ = try fixture("Library/Caches/com.apple.demo/test")
        _ = try fixture("Library/Caches/local.app/test")
        _ = try fixture("Downloads/installer.dmg")
        _ = try fixture("Downloads/important.pdf")
        _ = try fixture("Library/Logs/sample.log")
        let result = ScanKind.clean.run(ScanToken(), base: folder) { _ in }
        XCTAssertNil(result.1)
        XCTAssertEqual(Set(result.0.map(\.group)), ["系统缓存", "应用缓存", "下载的安装包", "日志与诊断"])
        XCTAssertFalse(result.0.contains(where: { $0.name == "important.pdf" }))
    }
    func testSessionAgeAndReadOnlyTotals() throws {
        let old = try fixture(".codex/sessions/old.jsonl")
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-100 * 86400)], ofItemAtPath: old.path)
        _ = try fixture(".codex/sessions/recent.jsonl")
        _ = try fixture(".claude/projects/test/now.jsonl")
        _ = try fixture(".codex/worktrees/newProject/changed.swift")
        let first = ScanKind.ai(90).run(ScanToken(), base: folder) { _ in }.0
        XCTAssertEqual(first.filter { $0.group.contains("旧会话") }.map(\.name), ["old.jsonl"])
        XCTAssertTrue(first.contains(where: { $0.name == "newProject" && $0.group.contains("仅查看") }))
        let second = ScanKind.ai(180).run(ScanToken(), base: folder) { _ in }.0
        XCTAssertFalse(second.contains(where: { $0.group.contains("旧会话") }))
    }
    func testHardware() {
        let data = dm_sample()
        XCTAssertGreaterThan(data.total, 0)
        XCTAssertGreaterThan(data.used, 0)
        XCTAssertGreaterThan(dm_task(getpid()).threads, 0)
    }
}

extension DiskMonsterTests {
    private func related(_ bundleID: String) -> [Entry] {
        AppRule.leftovers(bundleID: bundleID, appPath: "/Applications/Test.app", base: folder)
    }
    private func cleanup() -> [Entry] {
        ScanKind.clean.run(ScanToken(), base: folder) { _ in }.0
    }
    func testAppRuleCatalogIntegrityAndLocalization() throws {
        XCTAssertEqual(AppRule.catalog.count, 22)
        let ruleIDs = AppRule.catalog.map(\.id)
        XCTAssertEqual(Set(ruleIDs).count, ruleIDs.count)
        let bundleIDs = AppRule.catalog.flatMap(\.ids)
        XCTAssertEqual(Set(bundleIDs).count, bundleIDs.count)
        for rule in AppRule.catalog {
            XCTAssertFalse(rule.name.isEmpty)
            XCTAssertFalse(rule.englishName.isEmpty)
            XCTAssertFalse(rule.advice.isEmpty)
            XCTAssertFalse(rule.englishAdvice.isEmpty)
            XCTAssertEqual(AppRule.match(rule.ids[0])?.id, rule.id)
        }
        XCTAssertNil(AppRule.match("org.example.unknown"))
        XCTAssertFalse(L10n.tr("app.name").isEmpty)
        XCTAssertFalse(L10n.tr("nav.clean").isEmpty)
    }

    func testChromeProfilesAndSharedRoot() throws {
        let prefix = "Library/Application Support/Google/Chrome/"
        for path in [
            "Default/Cache/test", "Profile 14/Code Cache/test", "Profile 14/Bookmarks",
            "Profile shared/Cache/test", "Profile 14/Local Storage/file", "Default/Login Data",
        ] {
            _ = try fixture(prefix + path)
        }
        _ = try fixture("Library/Caches/Google/Chrome/test")
        _ = try fixture("Library/Caches/Google/DriveFS/test")
        _ = try fixture("Library/Caches/com.google.Chrome/test")
        _ = try fixture("Library/Application Support/Google/GoogleSoftwareUpdate/test")
        let entries = cleanup()
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(Set(entries.map(\.name)), ["Chrome", "com.google.Chrome", "Cache", "Code Cache"])
        XCTAssertEqual(Set(related("com.google.Chrome").map(\.id)), Set(entries.map(\.id)))
        XCTAssertTrue(entries.allSatisfy { $0.policy?.inUse(["com.google.Chrome"]) == true })
    }

    func testWeChatAttachmentAndDatabaseExcluded() throws {
        let root = "Library/Containers/com.tencent.xinWeChat/Data/Documents/xwechat_files/"
        for path in [
            "first/db_storage/message", "first/msg/attach/photo", "first/msg/file/document",
            "first/msg/video/movie", "first/cache/avatar", "second/temp/head_image/test", "all_users/cache/system",
        ] {
            _ = try fixture(root + path)
        }
        let entries = cleanup()
        XCTAssertEqual(Set(entries.map(\.name)), ["cache", "head_image"])
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(Set(related("com.tencent.xinWeChat").map(\.id)), Set(entries.map(\.id)))
        XCTAssertTrue(AppRule.allowedWeChatCache(root + "first/cache"))
        XCTAssertFalse(AppRule.allowedWeChatCache(root + "first/msg/cache"))
        XCTAssertFalse(AppRule.allowedWeChatCache(root + "first/db_storage"))
        XCTAssertFalse(AppRule.allowedWeChatCache(root + "first/temp"))
    }

    func testMixedEditorFolderIsNeverSelectedWhole() throws {
        for path in [
            "Library/Application Support/Code/User/settings.json", "Library/Application Support/Code/Cache/foo",
            "Library/Application Support/Code/CachedData/bar", ".vscode/extensions/extension",
            "Work/project/.vscode/settings.json", "Library/Application Support/Code/Backups/Draft",
        ] {
            _ = try fixture(path)
        }
        let entries = related("com.microsoft.VSCode")
        XCTAssertEqual(entries.count, 4)
        XCTAssertEqual(
            Set(entries.filter { Safety.canTrash($0, protected: []) }.map(\.name)), ["Cache", "CachedData"])
        XCTAssertEqual(Set(cleanup().map(\.name)), ["Cache", "CachedData"])
        XCTAssertTrue(related("com.microsoft.VSCode../../").isEmpty)
    }

    func testChatGPTLegacyIDAndCodexIsolation() throws {
        _ = try fixture("Library/Application Support/com.openai.chat/store")
        _ = try fixture("Library/Caches/ChatGPTHelper/test")
        _ = try fixture("Library/Caches/com.openai.chat/test")
        _ = try fixture(".codex/sessions/old.jsonl")
        let items = related("com.openai.codex")
        XCTAssertEqual(items.count, 3)
        XCTAssertTrue(items.allSatisfy { $0.policy?.inUse(["com.openai.chat"]) == true })
        XCTAssertEqual(items.filter { $0.policy?.locked == true }.map(\.name), ["com.openai.chat"])
        XCTAssertFalse(items.contains { $0.id.contains("/.codex/") })
    }

    func testVendorAndModelSafety() throws {
        for id in ["com.docker.docker", "us.zoom.xos"] {
            let rule = try XCTUnwrap(AppRule.match(id))
            XCTAssertTrue(rule.vendor)
            _ = try fixture("Library/Preferences/" + id + ".plist")
            XCTAssertTrue(related(id).isEmpty)
            let policy = FilePolicy(kind: .vendor, bundleIDs: rule.ids, applicationPath: nil)
            let entry = try XCTUnwrap(ScanToken().item(folder, "App", policy: policy))
            XCTAssertFalse(Safety.canTrash(entry, protected: []))
        }
        _ = try fixture(".lmstudio/models/model")
        let model = try XCTUnwrap(related("ai.elementlabs.lmstudio").first)
        XCTAssertFalse(Safety.canTrash(model, protected: []))
        XCTAssertTrue(cleanup().isEmpty)
    }

    func testSymlinkInRuleAndSharedCacheExclusions() throws {
        _ = try fixture("Library/Application Support/Elsewhere/Cache/test")
        let support = folder.appendingPathComponent("Library/Application Support")
        try fm.createSymbolicLink(
            at: support.appendingPathComponent("Code"),
            withDestinationURL: support.appendingPathComponent("Elsewhere"))
        _ = try fixture("Library/Caches/Mozilla/OtherApp/test")
        _ = try fixture("Library/Caches/BraveSoftware/OtherTool/test")
        _ = try fixture("Library/Caches/CloudKit/other/test")
        XCTAssertTrue(cleanup().isEmpty)
        XCTAssertTrue(related("com.microsoft.VSCode").isEmpty)
    }
}

extension DiskMonsterTests {
    func testDiskProgressAndDeepLargest() throws {
        let big = try fixture("a/big movie.mov")
        try Data(repeating: 7, count: 900000).write(to: big)
        _ = try fixture("b/second")
        _ = try fixture("file")
        try fm.createSymbolicLink(at: folder.appendingPathComponent("b/link"), withDestinationURL: folder)
        var partial = [DiskReport]()
        let report = try DiskWalker(root: folder, token: ScanToken()) { partial.append($0) }.run()
        XCTAssertEqual(partial.first?.remaining, 2)
        XCTAssertEqual(report.remaining, 0)
        XCTAssertEqual(report.largest.first?.id, big.path)
        XCTAssertEqual(report.largest.count, 3)
        XCTAssertEqual(report.items.first?.name, "a")
        XCTAssertEqual(
            report.total, ScanKind.disk(folder).run(ScanToken(), base: folder) { _ in }.0.reduce(0) { $0 + $1.size }
        )
        XCTAssertEqual(Tile.make(report.items).reduce(0) { $0 + $1.size }, report.total)
    }
    func testDiskCountsHardLinksOnceAcrossParallelBranches() throws {
        let first = try fixture("a/original.dat")
        let second = try fixture("b/independent.dat")
        let alias = first.deletingLastPathComponent().appendingPathComponent("other-name.dat")
        let outsideBranch = second.deletingLastPathComponent().appendingPathComponent("other-name.dat")
        let topLevel = folder.appendingPathComponent("top-level.dat")
        for path in [alias, outsideBranch, topLevel] {
            try fm.linkItem(at: first, to: path)
        }
        let size = try XCTUnwrap(DiskItem(first)).size
        let independent = try XCTUnwrap(DiskItem(second)).size
        for _ in 0..<3 {
            let report = try DiskWalker(root: folder, token: ScanToken()) { _ in }.run()
            XCTAssertEqual(report.total, size + independent)
            XCTAssertEqual(Set(report.largest.map(\.id)), [first.path, second.path])
            XCTAssertEqual(report.items.first { $0.id == topLevel.path }?.size, 0)
            XCTAssertEqual(report.items.first { $0.id == topLevel.path }?.containsSharedStorage, true)
        }
        let branch = try DiskWalker(root: second.deletingLastPathComponent(), token: ScanToken()) { _ in }.run()
        XCTAssertEqual(branch.total, size + independent)
    }

    func testDiskCountsFullySharedAPFSDataOnce() throws {
        let original = try fixture("a/original.dat")
        try Data(repeating: 0x61, count: 1024 * 1024).write(to: original)
        let subfolder = folder.appendingPathComponent("b")
        try fm.createDirectory(at: subfolder, withIntermediateDirectories: true)
        let copy = subfolder.appendingPathComponent("clone.dat")
        let alias = folder.appendingPathComponent("original-alias.dat")
        try fm.linkItem(at: original, to: alias)
        if clonefile(original.path, copy.path, 0) != 0 {
            let code = errno
            if code == ENOTSUP || code == EXDEV { throw XCTSkip("当前测试宗卷不支持 APFS 文件克隆") }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        let originalSize = try XCTUnwrap(DiskItem(original)).size
        let copySize = try XCTUnwrap(DiskItem(copy)).size
        XCTAssertEqual(originalSize, copySize)
        let shared = try DiskWalker(root: folder, token: ScanToken()) { _ in }.run()
        XCTAssertEqual(shared.total, originalSize)
        XCTAssertEqual(shared.largest.map(\.id), [original.path])
        XCTAssertEqual(shared.items.first { $0.id == subfolder.path }?.size, 0)
        XCTAssertEqual(shared.items.first { $0.id == subfolder.path }?.containsSharedStorage, true)
        let subreport = try DiskWalker(root: subfolder, token: ScanToken()) { _ in }.run()
        XCTAssertEqual(subreport.total, copySize)

        let handle = try FileHandle(forWritingTo: copy)
        try handle.write(contentsOf: Data(repeating: 0x7f, count: 4096))
        try handle.synchronize()
        try handle.close()
        let changed = try DiskWalker(root: folder, token: ScanToken()) { _ in }.run()
        XCTAssertEqual(changed.total, originalSize + (try XCTUnwrap(DiskItem(copy)).size))
        XCTAssertEqual(Set(changed.largest.map(\.id)), [original.path, copy.path])
    }

    func testDiskRejectsLegacyAllocationCacheAndHistory() throws {
        let file = try fixture("scanned/test.dat")
        let root = file.deletingLastPathComponent()
        let cache = AnalysisCache(directory: folder.appendingPathComponent("Cache"))
        var oldReport = try DiskWalker(root: root, token: ScanToken()) { _ in }.run()
        oldReport.measurementVersion = nil
        cache.write(oldReport)
        cache.record(oldReport, used: 1, volumeID: "disk")
        XCTAssertNil(cache.read(root))
        XCTAssertTrue(cache.history(root, volumeID: "disk", at: oldReport.updated).isEmpty)
        let current = try DiskWalker(root: root, token: ScanToken()) { _ in }.run()
        cache.write(current)
        cache.record(current, used: 1, volumeID: "disk")
        XCTAssertEqual(cache.read(root)?.total, current.total)
        XCTAssertEqual(cache.history(root, volumeID: "disk", at: current.updated).count, 1)
    }

    func testDiskLimitGroupingAndCancellation() throws {
        for i in 0..<110 { _ = try fixture("test-\(i).pdf") }
        let report = try DiskWalker(root: folder, token: ScanToken()) { _ in }.run()
        XCTAssertEqual(report.largest.count, 100)
        XCTAssertEqual(report.items.count, 110)
        XCTAssertTrue(report.mostlyFiles)
        XCTAssertEqual(FileGrouping.type.section(report.items[0]), "PDF")
        let token = ScanToken()
        token.cancel()
        XCTAssertThrowsError(try DiskWalker(root: folder, token: token) { _ in }.run())
    }
    func testDiskCache() throws {
        _ = try fixture("test/example")
        let cache = AnalysisCache(directory: folder.appendingPathComponent("Cache"))
        let report = try DiskWalker(root: folder, token: ScanToken()) { _ in }.run()
        cache.write(report)
        let restored = try XCTUnwrap(cache.read(folder))
        XCTAssertEqual(restored.total, report.total)
        XCTAssertEqual(restored.largest.first?.identity, report.largest.first?.identity)
        XCTAssertNil(cache.read(folder.appendingPathComponent("test")))
        try Data("not json".utf8).write(to: cache.file(folder))
        XCTAssertNil(cache.read(folder))
    }
    @MainActor func testCrossDirectorySelection() throws {
        let a = try XCTUnwrap(DiskItem(fixture("parent/a")))
        let b = try XCTUnwrap(DiskItem(fixture("other/b")))
        let parent = try XCTUnwrap(DiskItem(a.url.deletingLastPathComponent()))
        let analyzer = Analyzer()
        analyzer.toggle(a, protected: [])
        analyzer.toggle(b, protected: [])
        analyzer.toggle(parent, protected: [])
        analyzer.toggle(a, protected: [])
        XCTAssertEqual(Set(analyzer.selection.keys), [parent.id, b.id])
        analyzer.toggle(parent, protected: [])
        analyzer.toggle(a, protected: [parent.id])
        XCTAssertEqual(Set(analyzer.selection.keys), [b.id])
    }
    func testAnalysisTracksNamedGrowthInTheSameWalk() throws {
        let state = try fixture("Library/Developer/Index.db")
        _ = try fixture("Applications/Example.app/Contents/MacOS/Example")
        _ = try fixture("Downloads/Developer/unrelated.txt")
        let first = try DiskWalker(root: folder, token: ScanToken(), homeFolder: folder) { _ in }.run()
        let owners = try XCTUnwrap(first.attribution)
        XCTAssertEqual(
            Set(owners.keys), [folder.path + "/Library/Developer", folder.path + "/Applications/Example.app"])
        try Data(repeating: 73, count: 250_000).write(to: state)
        let second = try DiskWalker(root: folder, token: ScanToken(), homeFolder: folder) { _ in }.run()
        let baseline = DiskBaseline(first, used: 1_000_000, volumeID: "test")
        let growth = baseline.growthByOwner(in: second, homeFolder: folder)
        XCTAssertEqual(growth.map(\.label), ["Xcode"])
        XCTAssertGreaterThan(growth.first?.growth ?? 0, 200_000)
    }
    func testAuditNeverModifiesSuspectFiles() throws {
        let malformed = try fixture("Library/Preferences/bad.plist")
        let agent = try fixture("Library/LaunchAgents/gone.plist")
        let data = try PropertyListSerialization.data(
            fromPropertyList: [
                "ProgramArguments": ["/Applications/Deleted-DiskMonster-Test.app/Contents/MacOS/test"]
            ], format: .binary, options: 0)
        try data.write(to: agent)
        _ = try fixture(".local/bin/keep")
        let broken = folder.appendingPathComponent(".local/bin/missing")
        try fm.createSymbolicLink(
            atPath: broken.path,
            withDestinationPath: "/Applications/Deleted-DiskMonster-Test.app/Contents/MacOS/missing")
        let audit = MaintenanceAudit(base: folder, active: [])
        XCTAssertEqual(audit.check(.preferences).paths.map(\.path), [malformed.path])
        XCTAssertEqual(audit.check(.agents).paths.map(\.path), [agent.path])
        XCTAssertEqual(audit.check(.commands).paths.map(\.path), [broken.path])
        XCTAssertEqual(try Data(contentsOf: agent), data)
        XCTAssertTrue(Identity(broken)?.link == true)
    }
    func testWindowAgeAndActiveExclusion() throws {
        let root = folder.appendingPathComponent("Library/Saved Application State")
        for name in ["old", "active", "recent"] {
            let dir = root.appendingPathComponent(name + ".savedState")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if name != "recent" {
                try fm.setAttributes(
                    [.modificationDate: Date().addingTimeInterval(-31 * 86400)], ofItemAtPath: dir.path)
            }
        }
        let audit = MaintenanceAudit(base: folder, active: ["active"])
        XCTAssertEqual(audit.check(.windows).paths.map(\.lastPathComponent), ["old.savedState"])
    }
    @MainActor func testMaintenanceSchedulingAndReadOnlyRun() async throws {
        let domain = "dm.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = Maintenance(store: defaults)
        XCTAssertTrue(model.selection.isDisjoint(with: [.clipboard, .notifications, .input, .finder, .dns]))
        let now = Date()
        defaults.set(now, forKey: "maintenance." + MaintenanceJob.preview.id)
        XCTAssertFalse(model.due(.preview, now: now))
        XCTAssertTrue(model.due(.preview, now: now.addingTimeInterval(86401)))
        model.selection = [.memory, .permissions]
        model.start(manual: true)
        for _ in 0..<200 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(model.results.count, 2)
        XCTAssertEqual(model.done, 0)
        let restored = Maintenance(store: defaults)
        XCTAssertEqual(restored.results.map(\.job), model.results.map(\.job))
        XCTAssertNotNil(restored.lastRun)
    }
    @MainActor func testMaintenanceCheckOnlyKeepsExplicitSkipReasons() async throws {
        let domain = "dm.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = Maintenance(store: defaults)
        for job in model.diagnostics where job != .memory { model.toggleExcluded(job) }
        model.start(inspect: true)
        for _ in 0..<200 where model.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(model.inspectOnly)
        XCTAssertEqual(model.done, 0)
        XCTAssertFalse(model.results.contains { $0.job.routine || $0.job.optional })
        XCTAssertEqual(model.results.first { $0.job == .spotlight }?.reason, "已在维护计划中设为跳过")
        let restored = Maintenance(store: defaults)
        XCTAssertEqual(restored.diagnostics, [.memory])
        XCTAssertTrue(restored.inspectOnly)
    }
}

extension DiskMonsterTests {
    func testVolumeHistoryIsBoundedAndSeparatesVolumes() throws {
        let sample = try fixture("folder/item")
        let first = try XCTUnwrap(DiskItem(sample, size: 100))
        var report = DiskReport(root: folder, items: [first])
        let cache = AnalysisCache(directory: folder.appendingPathComponent("History"))
        cache.write(report)
        cache.record(report, used: 5000, volumeID: "A")
        cache.record(report, used: 6000, volumeID: "A")
        let start = report.updated
        report.updated = start.addingTimeInterval(86401)
        report.items[0].size = 300
        let past = cache.history(folder, volumeID: "A", at: report.updated)
        XCTAssertEqual(past.count, 1)
        XCTAssertEqual(past.first?.used, 5000)
        XCTAssertEqual(past.first?.changes(in: report).first?.1, 200)
        report.items[0].skipped = 1
        XCTAssertTrue(past[0].changes(in: report).isEmpty)
        XCTAssertTrue(cache.history(folder, volumeID: "B", at: report.updated).isEmpty)
        XCTAssertTrue(cache.history(folder, volumeID: "A", at: start.addingTimeInterval(31 * 86400)).isEmpty)
    }

    @MainActor func testNavigationDoesNotPublishOldFolderOverNewSelection() async throws {
        let folderA = try fixture("first/sample.txt").deletingLastPathComponent()
        let folderB = try fixture("second/document.txt").deletingLastPathComponent()
        let analyzer = Analyzer(cache: AnalysisCache(directory: folder.appendingPathComponent("Cache")))
        analyzer.go(folderA)
        analyzer.go(folderB)
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(analyzer.report?.root.path, folderB.path)
        XCTAssertEqual(analyzer.report?.items.first?.name, "document.txt")
        analyzer.go(folderB)
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(analyzer.cached)
        analyzer.go(folderB, force: true)
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(analyzer.cached)
    }
}

extension DiskMonsterTests {
    func testCompactionKeepsBackupAndPreservesRecords() throws {
        let url = folder.appendingPathComponent("messages.sqlite")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let result = sqlite3_exec(
            db,
            """
            CREATE TABLE notes (id INTEGER PRIMARY KEY, payload BLOB);
            INSERT INTO notes VALUES (1, 'keep me');
            INSERT INTO notes VALUES (2, zeroblob(200000));
            DELETE FROM notes WHERE id=2;
            """, nil, nil, nil)
        sqlite3_close(db)
        XCTAssertEqual(result, SQLITE_OK)
        let before = try DatabaseMaintenance.inspect(url)
        let identity = try XCTUnwrap(Identity(url))
        XCTAssertGreaterThan(before.reclaimable, 0)
        let wal = URL(fileURLWithPath: url.path + "-wal")
        try Data().write(to: wal)
        let folder = folder.appendingPathComponent("Backups")
        XCTAssertThrowsError(try DatabaseMaintenance.compact(url, identity: identity, backupRoot: folder))
        try fm.removeItem(at: wal)
        let backup = try DatabaseMaintenance.compact(url, identity: identity, backupRoot: folder)
        XCTAssertEqual(try DatabaseMaintenance.inspect(backup).reclaimable, before.reclaimable)
        XCTAssertEqual(try DatabaseMaintenance.inspect(url).reclaimable, 0)
        for copy in [backup, url] {
            db = nil
            XCTAssertEqual(sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
            var statement: OpaquePointer?
            XCTAssertEqual(
                sqlite3_prepare_v2(db, "SELECT CAST(payload AS TEXT) FROM notes WHERE id=1", -1, &statement, nil),
                SQLITE_OK)
            XCTAssertEqual(sqlite3_step(statement), SQLITE_ROW)
            XCTAssertEqual(sqlite3_column_text(statement, 0).map { String(cString: $0) }, "keep me")
            sqlite3_finalize(statement)
            sqlite3_close(db)
        }
    }

    func testTimeMachineInventoryExcludesOtherSnapshots() throws {
        let id = UUID()
        let items: [[String: Any]] = [
            ["SnapshotName": "com.apple.TimeMachine.2026-12-12-215654.local", "SnapshotUUID": id.uuidString],
            ["SnapshotName": "com.apple.os.update-ABCD", "SnapshotUUID": UUID().uuidString],
            [
                "SnapshotName": "com.apple.TimeMachine.2026-12-12-225617.local", "SnapshotUUID": UUID().uuidString,
                "RootTo": true,
            ],
            ["SnapshotName": "com.apple.TimeMachine.2026-12-12-225617.local", "SnapshotUUID": "bad uuid"],
        ]
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["Snapshots": items], format: .xml, options: 0)
        let snapshots = try TimeMachineSnapshot.list(data)
        XCTAssertEqual(snapshots.map(\.id), [id])
        XCTAssertEqual(snapshots.map(\.date), ["2026-12-12-215654"])
    }

    func testProcessNetworkRatesIgnoreResetCountersAndReusedPIDs() {
        let older = ProcessTraffic.parse(
            ",bytes_in,bytes_out,\nA,B.123,100,200,\ndifferent.55,100,100,\nreset.10,200,100,")
        let newer = ProcessTraffic.parse(
            ",bytes_in,bytes_out,\nA,B.123,300,240,\nlauncher.55,300,300,\nreset.10,0,100,")
        let rates = ProcessTraffic.rates(from: older, to: newer, elapsed: 2)
        XCTAssertEqual(rates.count, 1)
        XCTAssertEqual(rates.first?.name, "A,B")
        XCTAssertEqual(rates.first?.received, 100)
        XCTAssertEqual(rates.first?.sent, 20)
    }

    func testSessionRetentionCanHideOneToolIndependently() throws {
        let codex = try fixture(".codex/sessions/old.jsonl")
        let claude = try fixture(".claude/projects/old.jsonl")
        for url in [codex, claude] {
            try fm.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-120 * 86400)], ofItemAtPath: url.path)
        }
        let reports = ScanKind.ai(0, claude: 90).run(ScanToken(), base: folder) { _ in }.0
        XCTAssertFalse(reports.contains { $0.url == codex })
        XCTAssertTrue(reports.contains { $0.url == claude })
    }
}

extension DiskMonsterTests {
    func testUpstreamCacheExceptionsAndAgedDownloads() throws {
        _ = try fixture("Library/Caches/com.spotify.client/Offline/track")
        _ = try fixture("Library/Caches/deno/origin/state")
        _ = try fixture("Library/Caches/mbx/cargo/tool")
        _ = try fixture("Library/Caches/Homebrew/api/index.json")
        let old = try fixture("Library/Caches/Homebrew/downloads/old.tar.gz")
        let partial = try fixture("Library/Caches/Homebrew/downloads/old.tar.gz.incomplete")
        _ = try fixture("Library/Caches/Homebrew/downloads/fresh.tar.gz")
        for url in [old, partial] {
            try fm.setAttributes(
                [.modificationDate: Date().addingTimeInterval(-32 * 86400)], ofItemAtPath: url.path)
        }
        let scan = ScanKind.clean.run(ScanToken(), base: folder) { _ in }.0
        XCTAssertEqual(scan.map(\.id), [old.path])
        let spotify = AppRule.leftovers(
            bundleID: "com.spotify.client", appPath: "/Applications/Spotify.app", base: folder)
        XCTAssertEqual(spotify.first?.policy?.kind, .keep)
    }
}

extension DiskMonsterTests {
    func testStorageRatesIgnoreNewAndResetDevices() throws {
        let before: [UInt64: StorageIO] = [
            1: StorageIO(read: 10, written: 20),
            2: StorageIO(read: 700, written: 50),
        ]
        let after: [UInt64: StorageIO] = [
            1: StorageIO(read: 240, written: 90),
            2: StorageIO(read: 6, written: 7),
            3: StorageIO(read: 9_000, written: 12_000),
        ]
        let rates = try XCTUnwrap(StorageIO.rate(old: before, new: after, seconds: 2))
        XCTAssertEqual(rates.0, 115)
        XCTAssertEqual(rates.1, 35)
        XCTAssertNil(StorageIO.rate(old: before, new: after, seconds: 0))
    }
}

extension DiskMonsterTests {
    private final class FanFixture: FanHardware {
        var modes = [0.0, 0.0]
        var targets = [1800.0, 2000.0]
        var writes: [String] = []
        var rejectSecondTarget = false
        var temperature: Double? = 70
        let fans = (0..<2).map { index in
            FanRegisters(
                mode: .init(name: "F\(index)Md", type: "ui8 ", length: 1),
                target: .init(name: "F\(index)Tg", type: "flt ", length: 4),
                maximum: 6000)
        }

        func read(_ key: SMCConnection.Key) -> Double? {
            let index = key.name.hasPrefix("F0") ? 0 : 1
            return key.name.hasSuffix("Md") ? modes[index] : targets[index]
        }

        func setMode(_ manual: Bool, fan: FanRegisters) {
            let index = fan.mode.name.hasPrefix("F0") ? 0 : 1
            modes[index] = manual ? 1 : 0
            writes.append(fan.mode.name)
        }

        func setMaximum(_ fan: FanRegisters) {
            let index = fan.target.name.hasPrefix("F0") ? 0 : 1
            if index == 1 && rejectSecondTarget { return }
            targets[index] = fan.maximum
            writes.append(fan.target.name)
        }

        func cpuTemperature() -> Double? { temperature }
        func gpuTemperature() -> Double? { nil }
    }

    func testFanWorkerReleasesBothFansOnLeaseEndAndPartialFailure() {
        let smc = FanFixture()
        var alive = true
        XCTAssertEqual(
            FanWorker.manage(.maximum, smc: smc, fans: smc.fans, alive: { alive }) { interval in
                guard interval == 0.5 else { return }
                XCTAssertEqual(smc.targets, [6000, 6000])
                alive = false
            }, .finished)
        XCTAssertEqual(smc.modes, [0, 0])

        smc.rejectSecondTarget = true
        smc.targets = [1800, 2000]
        var completedCycle = false
        XCTAssertEqual(
            FanWorker.manage(.maximum, smc: smc, fans: smc.fans, alive: { !completedCycle }) { interval in
                completedCycle = interval == 0.5
            }, .denied)
        XCTAssertEqual(smc.modes, [0, 0])
    }

    func testFanWorkerYieldsToOtherControllersAndCoolsWithHysteresis() {
        let smc = FanFixture()
        smc.modes = [1, 0]
        XCTAssertEqual(
            FanWorker.manage(.cooling, smc: smc, fans: smc.fans, alive: { true }, wait: { _ in }), .occupied)
        XCTAssertTrue(smc.writes.isEmpty)

        smc.modes = [0, 0]
        let temperatures: [Double?] = [64, 66, 64, nil, 70, 57]
        let expectedModes: [Double] = [0, 1, 1, 0, 1, 0]
        var sample = 0
        smc.temperature = temperatures[sample]
        XCTAssertEqual(
            FanWorker.manage(.cooling, smc: smc, fans: smc.fans, alive: { sample < temperatures.count }) {
                interval in
                guard interval == 0.5 else { return }
                XCTAssertEqual(smc.modes, [expectedModes[sample], expectedModes[sample]])
                sample += 1
                if sample < temperatures.count { smc.temperature = temperatures[sample] }
            }, .finished)
    }

    func testFanWorkerRestoresExistingManualModeAndReleasesWhenTargetIsLost() {
        let smc = FanFixture()
        smc.modes = [1, 0]
        smc.targets = [0, 0]
        XCTAssertTrue(FanWorker.restore(smc: smc, fans: smc.fans, wait: { _ in }))
        XCTAssertEqual(smc.modes, [0, 0])
        XCTAssertEqual(smc.writes, ["F0Md"])

        var ticks = 0
        XCTAssertEqual(
            FanWorker.manage(.maximum, smc: smc, fans: smc.fans, alive: { ticks < 3 }) { interval in
                guard interval == 0.5 else { return }
                ticks += 1
                smc.targets[0] = 0
            }, .interrupted)
        XCTAssertEqual(ticks, 2)
        XCTAssertEqual(smc.modes, [0, 0])
    }
}

extension DiskMonsterTests {
    func testBarPreferencesRejectDuplicatesAndLimitWidth() {
        XCTAssertEqual(BarValue.selection("CPU,CPU,温度,内存,风扇,GPU"), [.cpu, .temperature, .memory, .fans])
        XCTAssertEqual(BarValue.selection("unknown"), [.cpu, .memory])
        XCTAssertEqual(BarValue.selection("风扇"), [.fans])
    }

    func testMenuSortAndPinRespectProcessIdentity() {
        func row(_ pid: Int32, _ start: UInt64) -> AppUsage {
            AppUsage(
                id: pid, start: start, name: "Process", app: nil, cpu: Double(pid),
                memory: 100 - Int64(pid), threads: 1, energyWatts: nil, bytesRead: nil, bytesWritten: nil)
        }
        let a = row(2, 200)
        let b = row(3, 300)
        XCTAssertEqual(ProcessKey.sorted([a, b], pins: [], cpu: true, reverse: false).first?.id, b.id)
        XCTAssertEqual(ProcessKey.sorted([a, b], pins: [], cpu: false, reverse: false).first?.id, a.id)
        let pins: Set<ProcessKey> = [ProcessKey(b)]
        XCTAssertEqual(ProcessKey.sorted([a, b], pins: pins, cpu: false, reverse: false).first?.id, b.id)
        XCTAssertEqual(ProcessKey.sorted([a, row(3, 500)], pins: pins, cpu: false, reverse: false).first?.id, a.id)
    }

    func testTrafficHistoryGroupingWindowsAndRetention() async throws {
        let file = folder.appendingPathComponent("traffic.sqlite")
        let store = TrafficStore(file: file)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let rows = TrafficTotal.grouped(ProcessTraffic.parse("多进程.1,10,20,\n多进程.2,5,1,"))
        XCTAssertEqual(rows, [TrafficTotal(name: "多进程", received: 15, sent: 21)])
        for seconds in [31 * 86400, 3 * 86400, 3601, 20] {
            try await store.append(rows, at: now.addingTimeInterval(-Double(seconds)))
        }
        let restarted = TrafficStore(file: file)
        for (hours, count) in [(1, 1), (24, 2), (168, 3), (720, 3)] {
            let totals = try await restarted.totals(hours: hours, now: now)
            XCTAssertEqual(totals.first?.received, Int64(15 * count))
            XCTAssertEqual(totals.first?.sent, Int64(21 * count))
        }
        let pruned = try await restarted.totals(hours: 720, now: now.addingTimeInterval(-30 * 86400))
        XCTAssertTrue(pruned.isEmpty)
        try await restarted.clear()
        let cleared = try await store.totals(hours: 720, now: now)
        XCTAssertTrue(cleared.isEmpty)
    }
}

extension DiskMonsterTests {
    @MainActor func testAwakeDurationOptions() {
        XCTAssertEqual(
            [15, 30, 60, 120, 240, 480, 720, 0].map { MiniStatus.duration($0) },
            ["15分", "30分", "1h", "2h", "4h", "8h", "12h", "不限"])
    }
}

extension DiskMonsterTests {
    @MainActor func testOptimizeFlowAndSafetyOfInitialPass() throws {
        let domain = "dm.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let model = Maintenance(store: defaults)
        let standard = model.plan(manual: false, inspect: false)
        XCTAssertEqual(Array(standard.prefix(4)), [.input, .spotlight, .notifications, .clipboard])
        XCTAssertFalse(standard.contains(.dns))
        XCTAssertFalse(standard.contains(.finder))
        let service = MaintenanceJob.clipboard
        XCTAssertEqual(service.serviceCheck("42\t0\tcom.apple.pboard").outcome, .checked)
        XCTAssertEqual(service.serviceCheck("-\t1\tcom.apple.pboard").outcome, .review)
        XCTAssertEqual(service.serviceCheck("-\t0\tcom.apple.pboard").outcome, .skipped)
        XCTAssertEqual(service.serviceCheck("").outcome, .skipped)
        model.selection = [.clipboard]
        XCTAssertFalse(model.plan(manual: true, inspect: true).contains(.clipboard))
    }

    @MainActor func testMaintenancePreviewListsOnlyDueActionsAndKeepsPreviousReport() async throws {
        let domain = "dm.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let previous = MaintenanceResult(.preferences, .checked, "之前的报告")
        let data = try JSONEncoder().encode([previous])
        defaults.set(data, forKey: "maintenance.report")
        defaults.set(Date(timeIntervalSince1970: 123), forKey: "maintenance.date")

        let model = Maintenance(store: defaults)
        for job in MaintenanceJob.allCases where !job.routine {
            model.toggleExcluded(job)
        }
        defaults.set(Date(), forKey: "maintenance." + MaintenanceJob.thumbnails.id)
        model.toggleExcluded(.openWith)
        model.preview()
        for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.finished)
        XCTAssertEqual(model.previewActions, [.preview])
        XCTAssertEqual(model.done, 0)
        XCTAssertEqual(defaults.data(forKey: "maintenance.report"), data)
        XCTAssertNil(defaults.object(forKey: "maintenance." + MaintenanceJob.preview.id))

        // If a user changes the default plan after preview, Continue rechecks it.
        // This also exercises that path without running any maintenance on the test Mac.
        model.toggleExcluded(.preview)
        model.applyPreview()
        for _ in 0..<200 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.results.map(\.job), [.preview])
        XCTAssertEqual(model.results.map(\.outcome), [.skipped])
        XCTAssertFalse(model.isPreview)
    }

    func testParallelDiskRankingAndEstimates() throws {
        for i in 1...120 {
            let url = try fixture("group-\(i % 8)/test-\(i).bin")
            try Data(repeating: 11, count: 4096 * i).write(to: url)
        }
        let report = try DiskWalker(root: folder, token: ScanToken()) { _ in }.run()
        XCTAssertEqual(report.largest.count, 100)
        XCTAssertEqual(report.largest.first?.name, "test-120.bin")
        XCTAssertEqual(report.largest.last?.name, "test-21.bin")
        XCTAssertEqual(report.remaining, 0)
        XCTAssertEqual(report.activePaths, [])
        XCTAssertEqual(report.items.count, 8)
        XCTAssertEqual(report.scannedEntries, 128)
        var partial = report
        partial.items[0].size = 0
        partial.items[0].pending = true
        let seeded = partial.seeded(from: report)
        XCTAssertTrue(seeded.approximate)
        XCTAssertEqual(seeded.items[0].size, report.items[0].size)
        XCTAssertTrue(seeded.items[0].pending)
        XCTAssertFalse(report.approximate)
    }

    @MainActor func testSelectingAcrossFoldersAndReturning() async throws {
        let a = try XCTUnwrap(DiskItem(fixture("parent/first.mov")))
        let b = try XCTUnwrap(DiskItem(fixture("second/second.mov")))
        let analyzer = Analyzer(cache: AnalysisCache(directory: folder.appendingPathComponent("test-cache")))
        analyzer.go(a.url.deletingLastPathComponent())
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(for: .milliseconds(10)) }
        analyzer.beginSelecting()
        analyzer.toggle(a, protected: [])
        analyzer.go(b.url.deletingLastPathComponent())
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(for: .milliseconds(10)) }
        analyzer.toggle(b, protected: [])
        analyzer.reviewing = true
        analyzer.back()
        XCTAssertEqual(analyzer.report?.items.first?.id, a.id)
        XCTAssertFalse(analyzer.reviewing)
        XCTAssertEqual(analyzer.selection.count, 2)
        analyzer.finishSelecting()
        XCTAssertFalse(analyzer.multi)
        XCTAssertTrue(analyzer.selection.isEmpty)
        analyzer.showOverview()
        XCTAssertNil(analyzer.report)
    }

    @MainActor func testRemovingSubtreeClearsDescendantsAndPreservesOtherSelections() async throws {
        let a = try XCTUnwrap(DiskItem(fixture("parent/nested/one.mov")))
        let b = try XCTUnwrap(DiskItem(fixture("second/other.mov")))
        let parent = folder.appendingPathComponent("parent")
        let nested = a.url.deletingLastPathComponent()
        let cache = AnalysisCache(directory: folder.appendingPathComponent("test-cache"))
        let analyzer = Analyzer(cache: cache)
        analyzer.go(nested)
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(cache.read(nested))
        analyzer.toggle(a, protected: [])
        analyzer.toggle(b, protected: [])
        try fm.removeItem(at: parent)
        analyzer.removed([parent.path])
        XCTAssertEqual(analyzer.root.path, folder.path)
        XCTAssertEqual(Set(analyzer.selection.keys), [b.id])
        for _ in 0..<400 where analyzer.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(cache.read(nested))
        XCTAssertTrue(analyzer.trail.isEmpty)
    }

    func testAnalysisTrashUndoRejectsCollisionAndChangedIdentity() throws {
        let file = try fixture("undo/test")
        let entry = try XCTUnwrap(ScanToken().item(file))
        let destination = try XCTUnwrap(Safety.moveToTrash(entry, protected: []))
        let receipt = TrashReceipt(original: file, moved: destination, identity: entry.identity)
        defer { if Identity(destination) == entry.identity { try? fm.removeItem(at: destination) } }
        XCTAssertThrowsError(try receipt.restore(protected: [folder.path]))
        try Data([5]).write(to: file)
        XCTAssertThrowsError(try receipt.restore(protected: []))
        XCTAssertEqual(try Data(contentsOf: file), Data([5]))
        let other = try XCTUnwrap(Identity(file))
        try fm.removeItem(at: file)
        XCTAssertThrowsError(
            try TrashReceipt(original: file, moved: destination, identity: other).restore(protected: []))
        try receipt.restore(protected: [])
        XCTAssertEqual(Identity(file), entry.identity)
    }

    func testAppUpdaterParsesJSONAndSparkleXML() throws {
        let json = Data(#"{"version":"2.3.0","url":"https://example.com/dl/2.3.0"}"#.utf8)
        let parsedJSON = try XCTUnwrap(AppUpdater.parse(data: json))
        XCTAssertEqual(parsedJSON.version, "2.3.0")
        XCTAssertEqual(parsedJSON.downloadURL?.absoluteString, "https://example.com/dl/2.3.0")

        let xml = Data(
            #"<rss><channel><item><enclosure url="https://example.com/dl/2.4.1.dmg" sparkle:shortVersionString="2.4.1"/></item></channel></rss>"#
                .utf8
        )
        let parsedXML = try XCTUnwrap(AppUpdater.parse(data: xml))
        XCTAssertEqual(parsedXML.version, "2.4.1")
        XCTAssertEqual(parsedXML.downloadURL?.absoluteString, "https://example.com/dl/2.4.1.dmg")
    }
}
