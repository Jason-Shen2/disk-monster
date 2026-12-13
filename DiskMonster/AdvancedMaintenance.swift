import Foundation
import SQLite3

struct TimeMachineSnapshot: Identifiable, Hashable {
    static let volume = "/System/Volumes/Data"
    let id: UUID
    let date: String

    static func list(_ data: Data) throws -> [Self] {
        let value = try PropertyListSerialization.propertyList(from: data, format: nil)
        let rows = (value as? [String: Any])?["Snapshots"] as? [[String: Any]] ?? []
        let pattern = #/com\.apple\.TimeMachine\.([0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6})\.local/#
        return Set(
            rows.compactMap { row -> Self? in
                guard let name = row["SnapshotName"] as? String,
                    let match = name.wholeMatch(of: pattern),
                    let uuid = (row["SnapshotUUID"] as? String).flatMap(UUID.init(uuidString:)),
                    row["RootTo"] as? Bool != true, row["RevertTo"] as? Bool != true
                else { return nil }
                return Self(id: uuid, date: String(match.1))
            }
        ).sorted { $0.date > $1.date }
    }

    static func current() async -> (snapshots: [Self], error: String?) {
        let result = await execute("/usr/sbin/diskutil", ["apfs", "listSnapshots", volume, "-plist"])
        guard result.code == 0 else { return ([], result.output) }
        do { return (try list(Data(result.output.utf8)), nil) } catch { return ([], error.localizedDescription) }
    }
}

enum AdminMaintenance {
    /// Inputs to the elevated shell consist only of constants and typed APFS snapshot UUIDs.
    static func run(reindex: Bool, snapshots: Set<TimeMachineSnapshot>) async -> CommandResult {
        var commands = [String]()
        if reindex {
            commands.append(
                "if /usr/bin/mdutil -E /; then echo 'Spotlight: 已请求重建索引'; else status=1; echo 'Spotlight: 重建请求失败'; fi"
            )
        }
        for snapshot in snapshots.sorted(by: { $0.date < $1.date }) {
            guard snapshot.date.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}/#) != nil else { continue }
            let name = snapshot.date
            let uuid = snapshot.id.uuidString
            commands.append(
                "if /usr/sbin/diskutil apfs deleteSnapshot /System/Volumes/Data -uuid '\(uuid)'; then echo '\(name): 已移除'; else status=1; echo '\(name): 移除失败'; fi"
            )
        }
        guard !commands.isEmpty else { return CommandResult(code: 1, output: "没有仍可执行的任务") }
        let script = """
            on run argv
                with timeout of 600 seconds
                    do shell script (item 1 of argv) with administrator privileges
                end timeout
            end run
            """
        // Return command output even if some actions failed so each selected task is accounted for.
        let payload = (["status=0"] + commands + ["echo DM_STATUS=$status"]).joined(separator: "\n")
        let result = await execute("/usr/bin/osascript", ["-e", script, payload], timeout: 610)
        guard result.code == 0, let marker = result.output.range(of: "DM_STATUS=", options: .backwards) else {
            return result
        }
        let code = Int32(result.output[marker.upperBound...]) ?? 1
        return CommandResult(
            code: code, output: result.output[..<marker.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum DatabaseMaintenance {
    struct Summary {
        let reclaimable: Int64
        let logicalSize: Int64
    }

    enum Failure: LocalizedError {
        case unsafe
        case sqlite(String)

        var errorDescription: String? {
            switch self {
            case .unsafe: return "数据库已变化、正在写入或剩余空间不足"
            case .sqlite(let reason): return reason
            }
        }
    }

    static func inspect(_ url: URL) throws -> Summary {
        try open(url, writable: false) { db in try summary(db) }
    }

    static func compact(_ url: URL, identity: Identity, backupRoot: URL) throws -> URL {
        guard Identity(url) == identity, !identity.link, !identity.directory,
            url.resolvingSymlinksInPath().path == url.standardizedFileURL.path,
            backupRoot.resolvingSymlinksInPath().path == backupRoot.standardizedFileURL.path,
            !["-wal", "-shm", "-journal"].contains(where: { Identity(URL(fileURLWithPath: url.path + $0)) != nil })
        else { throw Failure.unsafe }

        let details = try inspect(url)
        let free = try url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
        let backupFree =
            try backupRoot.deletingLastPathComponent()
            .resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? free
        guard details.reclaimable > 0, free / 3 > details.logicalSize, backupFree > details.logicalSize
        else { throw Failure.unsafe }

        let folder = backupRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let backup = folder.appendingPathComponent(url.lastPathComponent + ".sqlite")
        try Data("原文件路径\n\(url.path)\n".utf8).write(
            to: folder.appendingPathComponent("Source.txt"), options: .atomic)

        // The backup API copies a consistent snapshot. SQLite handles rollback if VACUUM fails.
        try open(url, writable: true) { db in
            guard Identity(url) == identity else { throw Failure.unsafe }
            try open(backup, writable: true, create: true) { destination in
                guard let copy = sqlite3_backup_init(destination, "main", db, "main") else {
                    throw error(destination)
                }
                let step = sqlite3_backup_step(copy, -1)
                let finish = sqlite3_backup_finish(copy)
                guard step == SQLITE_DONE, finish == SQLITE_OK else { throw error(destination) }
                guard try scalar(destination, "PRAGMA quick_check(1)") == "ok" else {
                    throw Failure.sqlite("备份未通过 SQLite 完整性检查")
                }
            }
            try run(db, "VACUUM")
        }
        return backup
    }

    private static func open<T>(
        _ url: URL, writable: Bool, create: Bool = false, _ operation: (OpaquePointer) throws -> T
    ) throws -> T {
        guard let identity = Identity(url), !identity.directory, !identity.link else {
            if !create || Identity(url) != nil { throw Failure.unsafe }
            return try connect(url, flags: SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, operation)
        }
        return try connect(url, flags: writable ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY, operation)
    }

    private static func connect<T>(_ url: URL, flags: Int32, _ operation: (OpaquePointer) throws -> T) throws -> T {
        var db: OpaquePointer?
        let status = sqlite3_open_v2(url.path, &db, flags | SQLITE_OPEN_NOFOLLOW, nil)
        defer { sqlite3_close(db) }
        guard status == SQLITE_OK, let db else { throw error(db) }
        sqlite3_busy_timeout(db, 1200)
        try run(db, "PRAGMA trusted_schema=OFF")
        return try operation(db)
    }

    private static func summary(_ db: OpaquePointer) throws -> Summary {
        let page = Int64(try scalar(db, "PRAGMA page_size")) ?? 0
        let free = Int64(try scalar(db, "PRAGMA freelist_count")) ?? 0
        let count = Int64(try scalar(db, "PRAGMA page_count")) ?? 0
        guard (512...65536).contains(page), count > 0, count <= Int64(UInt32.max), (0...count).contains(free) else {
            throw Failure.sqlite("无法读取 SQLite 页面统计")
        }
        return Summary(reclaimable: page * free, logicalSize: page * count)
    }

    private static func run(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw error(db) }
    }

    private static func scalar(_ db: OpaquePointer, _ sql: String) throws -> String {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
            sqlite3_step(statement) == SQLITE_ROW, let value = sqlite3_column_text(statement, 0)
        else { throw error(db) }
        return String(cString: value)
    }

    private static func error(_ db: OpaquePointer?) -> Failure {
        .sqlite(db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开 SQLite 数据库")
    }
}
