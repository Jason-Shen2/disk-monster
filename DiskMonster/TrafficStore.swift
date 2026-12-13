import Foundation
import SQLite3

struct TrafficTotal: Identifiable, Equatable {
    let name: String
    let received: Int64
    let sent: Int64
    var id: String { name }

    static func grouped(_ rows: [ProcessTraffic]) -> [Self] {
        Dictionary(grouping: rows, by: \.name).map { name, group in
            Self(name: name, received: group.reduce(0) { $0 + $1.received }, sent: group.reduce(0) { $0 + $1.sent })
        }.sorted { UInt64($0.received) + UInt64($0.sent) > UInt64($1.received) + UInt64($1.sent) }
    }
}

actor TrafficStore {
    private let file: URL
    private(set) var failure: String?
    init(
        file: URL = home.appendingPathComponent("Library/Application Support/local.diskmonster.app/Traffic.sqlite")
    ) {
        self.file = file
    }

    static func sample() async throws -> [ProcessTraffic] {
        let result = await execute(
            "/usr/bin/nettop", ["-n", "-P", "-L", "1", "-J", "bytes_in,bytes_out", "-x"], timeout: 8)
        let values = ProcessTraffic.parse(result.output)
        guard result.code == 0, !values.isEmpty else { throw Failure.sampling }
        return values
    }

    func record() async {
        var previous: [ProcessTraffic] = []
        var last = Date.distantPast
        while !Task.isCancelled {
            do {
                let rows = try await Self.sample()
                guard !Task.isCancelled else { return }
                let now = Date()
                let gap = now.timeIntervalSince(last)
                // An interval of one returns byte deltas, not the average rate over the minute.
                let delta = gap > 0 && gap < 100 ? ProcessTraffic.rates(from: previous, to: rows, elapsed: 1) : []
                try append(TrafficTotal.grouped(delta), at: now)
                previous = rows
                last = now
                failure = nil
            } catch {
                failure = error.localizedDescription
                previous = []
            }
            do { try await Task.sleep(for: .seconds(60)) } catch { return }
        }
    }

    private enum Failure: LocalizedError {
        case sampling, database
        var errorDescription: String? {
            self == .sampling ? "未能读取进程流量" : "无法读写本机流量记录"
        }
    }

    private func database<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard
            sqlite3_open_v2(
                file.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOFOLLOW, nil)
                == SQLITE_OK,
            let db = handle,
            sqlite3_exec(
                db,
                "CREATE TABLE IF NOT EXISTS traffic (time INTEGER, name TEXT, rx INTEGER, tx INTEGER, PRIMARY KEY(time,name)) WITHOUT ROWID",
                nil, nil, nil) == SQLITE_OK
        else { throw Failure.database }
        return try body(db)
    }

    func append(_ rows: [TrafficTotal], at time: Date) throws {
        let stamp = Int64(time.timeIntervalSince1970)
        try database { db in
            guard
                sqlite3_exec(db, "BEGIN; DELETE FROM traffic WHERE time <= \(stamp-30*86400)", nil, nil, nil)
                    == SQLITE_OK
            else { throw Failure.database }
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard
                sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO traffic VALUES(?,?,?,?)", -1, &statement, nil)
                    == SQLITE_OK
            else { throw Failure.database }
            for row in rows {
                sqlite3_reset(statement)
                sqlite3_bind_int64(statement, 1, stamp)
                sqlite3_bind_text(statement, 2, row.name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                sqlite3_bind_int64(statement, 3, row.received)
                sqlite3_bind_int64(statement, 4, row.sent)
                guard sqlite3_step(statement) == SQLITE_DONE else { throw Failure.database }
            }
            guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw Failure.database }
        }
    }

    func totals(hours: Int, now: Date = Date()) throws -> [TrafficTotal] {
        try database { db in
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            let sql =
                "SELECT name,SUM(rx),SUM(tx) FROM traffic WHERE time > ? AND time <= ? GROUP BY name ORDER BY SUM(rx)+SUM(tx) DESC"
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw Failure.database }
            let stamp = Int64(now.timeIntervalSince1970)
            sqlite3_bind_int64(statement, 1, stamp - Int64(min(720, max(1, hours)) * 3600))
            sqlite3_bind_int64(statement, 2, stamp)
            var rows = [TrafficTotal]()
            while true {
                let step = sqlite3_step(statement)
                if step == SQLITE_DONE { return rows }
                guard step == SQLITE_ROW, let name = sqlite3_column_text(statement, 0) else {
                    throw Failure.database
                }
                rows.append(
                    TrafficTotal(
                        name: String(cString: name), received: sqlite3_column_int64(statement, 1),
                        sent: sqlite3_column_int64(statement, 2)))
            }
        }
    }

    func clear() throws {
        try database { db in
            guard sqlite3_exec(db, "PRAGMA secure_delete=ON; DELETE FROM traffic", nil, nil, nil) == SQLITE_OK
            else { throw Failure.database }
        }
    }
}
