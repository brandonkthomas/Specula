//
//  HistoryStore.swift
//  SpeculaCore
//
//  The last hour in a small SQLite file, so that graphs don't start out empty after a relaunch.
//  Samples are summed up per minute in memory and written once a minute.
//
//  Tables:
//    system_minute  one row per minute and figure of the whole Mac
//    app_minute     one row per minute and app that did anything to speak of
//  Both hold sums (a figure times the seconds it held for) and those seconds, as in RecentHistory.
//

import Foundation
import SQLite3

/// Thread-safe: all database work and the minute in progress live on one serial queue.
public final class HistoryStore: @unchecked Sendable {
    /// ~/Library/Application Support/Specula/history.sqlite
    public static var defaultURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("Specula", isDirectory: true)
            .appendingPathComponent("history.sqlite")
    }

    private struct Minute {
        /// Seconds since 1970, a multiple of 60.
        var ts: Int64
        var figures = FigureSums()
        var apps = AppSums()
    }

    private static let schemaVersion: Int64 = 2
    /// The row of `system_minute` that says how long apps were measured.
    private static let appsFigure = "apps"

    public let url: URL
    private let queue = DispatchQueue(label: "Specula.HistoryStore", qos: .utility)

    // Everything below is only touched on `queue`.
    private var db: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private var minute: Minute?
    private var lastSampleTime: TimeInterval?
    /// Newest minute already in the database. Minutes are written once.
    private var lastWrittenMinute: Int64 = .min
    /// Held for the life of the store; a second running copy of the app records nothing.
    private var lockDescriptor: Int32 = -1

    public init(url: URL) {
        self.url = url
        queue.sync { open() }
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        if let db { sqlite3_close_v2(db) }
        if lockDescriptor >= 0 { close(lockDescriptor) }
    }

    // MARK: - Recording

    public func record(_ snapshot: SystemSnapshot) {
        queue.async { self.accumulate(snapshot) }
    }

    /// Writes the minute in progress. Call when the app terminates.
    public func flush() {
        queue.sync {
            if let minute { write(minute) }
            minute = nil
        }
    }

    private func accumulate(_ snapshot: SystemSnapshot) {
        // No database (another copy holds the lock, or it couldn't be opened): nothing to record into.
        guard db != nil else { return }
        let time = snapshot.date.timeIntervalSince1970
        let duration = RecentHistory.duration(until: time, since: lastSampleTime)
        guard duration > 0 else { return }
        lastSampleTime = time

        let ts = Int64((time / 60).rounded(.down)) * 60
        // The clock was set back after running ahead: drop the rows from the "future" so recording
        // resumes now instead of after that date. (`lastWrittenMinute` is Int64.min when nothing was written.)
        if ts + 300 < lastWrittenMinute { discardFutureRows(now: time) }
        if minute?.ts != ts {
            if let minute { write(minute) }
            minute = Minute(ts: ts)
        }
        minute!.figures.add(FigureSums(snapshot, lasting: duration))
        if snapshot.status(of: .processes) == .working { minute!.apps.add(AppSums(snapshot, lasting: duration)) }
    }

    private func write(_ minute: Minute) {
        guard db != nil, minute.ts > lastWrittenMinute, exec("BEGIN IMMEDIATE") else { return }
        let insertFigure = "INSERT INTO system_minute (ts, figure, total, seconds) VALUES (?1, ?2, ?3, ?4)"
        var ok = true
        for figure in RecentFigure.allCases where ok && minute.figures.seconds[figure.index] > 0 {
            ok = run(insertFigure, [.int(minute.ts), .text(figure.rawValue),
                                    .double(minute.figures.totals[figure.index]), .double(minute.figures.seconds[figure.index])])
        }
        if ok, minute.apps.seconds > 0 {
            ok = run(insertFigure, [.int(minute.ts), .text(Self.appsFigure), .double(0), .double(minute.apps.seconds)])
        }
        for total in minute.apps.totals.values where ok {
            let usage = total.usage
            ok = run("""
                INSERT INTO app_minute (ts, app_id, name, bundle_path, is_system, seconds, cpu, memory,
                    disk_read, disk_write, net_in, net_out, gpu, energy)
                VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, ?14)
                """, [.int(minute.ts), .text(usage.id), .text(usage.name), .text(usage.bundlePath), .int(usage.isSystem ? 1 : 0),
                      .double(total.seconds), .double(usage.cpuPercent), .double(usage.memory),
                      .double(usage.diskReadRate), .double(usage.diskWriteRate), .double(usage.netInRate), .double(usage.netOutRate),
                      .double(usage.gpuPercent), .double(usage.power)])
        }
        let oldest = minute.ts - Int64(Timeline<FigureSums>.retention)
        ok = ok && run("DELETE FROM system_minute WHERE ts < ?1", [.int(oldest)])
            && run("DELETE FROM app_minute WHERE ts < ?1", [.int(oldest)])
        if ok && exec("COMMIT") {
            lastWrittenMinute = minute.ts
        } else {
            exec("ROLLBACK")
        }
    }

    // MARK: - Reading

    /// The last hour, as far as it was recorded.
    public func load(now: Date = Date()) -> RecentHistory {
        queue.sync {
            let oldest = Int64(now.timeIntervalSince1970 - Timeline<FigureSums>.retention)
            var minutes: [Int64: Minute] = [:]
            query("SELECT ts, figure, total, seconds FROM system_minute WHERE ts >= ?1", [.int(oldest)]) { row in
                let ts = sqlite3_column_int64(row, 0), name = Self.text(row, 1) ?? "", seconds = sqlite3_column_double(row, 3)
                if name == Self.appsFigure {
                    minutes[ts, default: Minute(ts: ts)].apps.seconds = seconds
                } else if let figure = RecentFigure(rawValue: name) {
                    minutes[ts, default: Minute(ts: ts)].figures.totals[figure.index] = sqlite3_column_double(row, 2)
                    minutes[ts, default: Minute(ts: ts)].figures.seconds[figure.index] = seconds
                }
            }
            query("""
                SELECT ts, app_id, name, bundle_path, is_system, seconds, cpu, memory, disk_read, disk_write, net_in, net_out, gpu, energy
                FROM app_minute WHERE ts >= ?1
                """, [.int(oldest)]) { row in
                func double(_ column: Int32) -> Double { sqlite3_column_double(row, column) }
                guard let id = Self.text(row, 1) else { return }
                let usage = AppUsage(id: id, name: Self.text(row, 2) ?? "", bundlePath: Self.text(row, 3), isSystem: sqlite3_column_int64(row, 4) != 0,
                                     cpuPercent: double(6), memory: double(7), diskReadRate: double(8), diskWriteRate: double(9),
                                     netInRate: double(10), netOutRate: double(11), gpuPercent: double(12), power: double(13))
                minutes[sqlite3_column_int64(row, 0)]?.apps.totals[id] = AppSums.Total(usage: usage, seconds: double(5))
            }
            var history = RecentHistory()
            let end = now.timeIntervalSinceReferenceDate
            for minute in minutes.values.sorted(by: { $0.ts < $1.ts }) {
                let start = Date(timeIntervalSince1970: TimeInterval(minute.ts)).timeIntervalSinceReferenceDate
                history.append(minute.figures, minute.apps, from: start, to: min(start + 60, end))
            }
            return history
        }
    }

    // MARK: - Opening

    private static let schema = """
        DROP TABLE IF EXISTS app_hour;
        DROP TABLE IF EXISTS app_minute;
        DROP TABLE IF EXISTS system_minute;
        DROP TABLE IF EXISTS apps;
        CREATE TABLE system_minute (
            ts INTEGER NOT NULL, figure TEXT NOT NULL, total REAL NOT NULL, seconds REAL NOT NULL,
            PRIMARY KEY (ts, figure)) WITHOUT ROWID;
        CREATE TABLE app_minute (
            ts INTEGER NOT NULL, app_id TEXT NOT NULL, name TEXT NOT NULL, bundle_path TEXT, is_system INTEGER NOT NULL,
            seconds REAL NOT NULL, cpu REAL NOT NULL, memory REAL NOT NULL,
            disk_read REAL NOT NULL, disk_write REAL NOT NULL, net_in REAL NOT NULL, net_out REAL NOT NULL,
            gpu REAL NOT NULL, energy REAL NOT NULL,
            PRIMARY KEY (ts, app_id)) WITHOUT ROWID;
        PRAGMA user_version = \(schemaVersion);
        """

    private func open() {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            NSLog("HistoryStore: cannot create %@: %@", url.deletingLastPathComponent().path, error.localizedDescription)
        }
        lockDescriptor = Darwin.open(url.path + ".lock", O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard lockDescriptor >= 0, flock(lockDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            NSLog("HistoryStore: another copy of Specula is recording history; this one will not")
            return
        }
        switch openDatabase() {
        case .opened:
            return
        case .unavailable:
            // Locked, unreadable, or written by a newer version: leave the file alone and run without history.
            NSLog("HistoryStore: history disabled for this session, %@ left untouched", url.path)
        case .corrupt:
            NSLog("HistoryStore: %@ is damaged, recreating it", url.path)
            for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) }
            if openDatabase() != .opened { NSLog("HistoryStore: history disabled") }
        }
    }

    private enum OpenResult { case opened, corrupt, unavailable }

    private func openDatabase() -> OpenResult {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            let code = handle.map { sqlite3_errcode($0) & 0xff } ?? SQLITE_CANTOPEN
            if let handle { sqlite3_close_v2(handle) }
            return code == SQLITE_CORRUPT || code == SQLITE_NOTADB ? .corrupt : .unavailable
        }
        db = handle
        // Before anything else, so a writer elsewhere makes us wait instead of fail.
        sqlite3_busy_timeout(handle, 2_000)

        var version: Int64 = -1
        guard query("PRAGMA user_version", [], row: { version = sqlite3_column_int64($0, 0) }) else { return failOpen() }
        guard version <= Self.schemaVersion else {
            closeDatabase()
            return .unavailable
        }
        guard exec("PRAGMA journal_mode = WAL"), exec("PRAGMA synchronous = NORMAL") else { return failOpen() }
        if version < Self.schemaVersion {
            // Version 1 kept other figures, for a month. Nothing in it is worth converting.
            guard exec("BEGIN IMMEDIATE; \(Self.schema) COMMIT;"), exec("VACUUM") else { return failOpen() }
        }
        var integrity = ""
        guard query("PRAGMA quick_check(1)", [], row: { integrity = Self.text($0, 0) ?? "" }) else { return failOpen() }
        guard integrity == "ok" else {
            closeDatabase()
            return .corrupt
        }
        discardFutureRows(now: Date().timeIntervalSince1970)
        return .opened
    }

    /// Removes rows stamped after `now` (left by a clock that ran ahead) and finds the newest minute.
    private func discardFutureRows(now: TimeInterval) {
        let limit = Int64(now) + 60
        if let pending = minute, pending.ts > limit { minute = nil }
        _ = run("DELETE FROM system_minute WHERE ts > ?1", [.int(limit)]) && run("DELETE FROM app_minute WHERE ts > ?1", [.int(limit)])
        lastWrittenMinute = .min
        query("SELECT MAX(ts) FROM system_minute", []) { row in
            if sqlite3_column_type(row, 0) != SQLITE_NULL { self.lastWrittenMinute = sqlite3_column_int64(row, 0) }
        }
    }

    /// Closes after a failed open step, telling a damaged file apart from a busy or unreadable one.
    private func failOpen() -> OpenResult {
        let code = db.map { sqlite3_errcode($0) & 0xff } ?? SQLITE_ERROR
        closeDatabase()
        return code == SQLITE_CORRUPT || code == SQLITE_NOTADB ? .corrupt : .unavailable
    }

    private func closeDatabase() {
        for statement in statements.values { sqlite3_finalize(statement) }
        statements = [:]
        if let db { sqlite3_close_v2(db) }
        db = nil
    }

    // MARK: - SQLite

    private enum Binding {
        case int(Int64)
        case double(Double)
        case text(String?)
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let db else { return false }
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(db, sql, nil, nil, &message) == SQLITE_OK else {
            NSLog("HistoryStore: %@ (%@)", message.map { String(cString: $0) } ?? "error", sql)
            sqlite3_free(message)
            return false
        }
        return true
    }

    /// Cached prepared statement for the SQL text.
    private func statement(_ sql: String) -> OpaquePointer? {
        if let cached = statements[sql] { return cached }
        guard let db else { return nil }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v3(db, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil) == SQLITE_OK, let statement else {
            NSLog("HistoryStore: prepare failed: %@ (%@)", String(cString: sqlite3_errmsg(db)), sql)
            return nil
        }
        statements[sql] = statement
        return statement
    }

    /// Runs the statement, calling `row` for every result row. Returns false on error.
    @discardableResult
    private func query(_ sql: String, _ bindings: [Binding], row: (OpaquePointer) -> Void) -> Bool {
        guard let statement = statement(sql) else { return false }
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (offset, binding) in bindings.enumerated() {
            let index = Int32(offset + 1)
            let rc: Int32
            switch binding {
            case .int(let value): rc = sqlite3_bind_int64(statement, index, value)
            case .double(let value): rc = sqlite3_bind_double(statement, index, value.isFinite ? value : 0)
            case .text(let value?): rc = sqlite3_bind_text(statement, index, value, -1, Self.transient)
            case .text(nil): rc = sqlite3_bind_null(statement, index)
            }
            guard rc == SQLITE_OK else {
                NSLog("HistoryStore: bind failed: %@", String(cString: sqlite3_errmsg(db)))
                return false
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return true
            default:
                NSLog("HistoryStore: %@ (%@)", String(cString: sqlite3_errmsg(db)), sql)
                return false
            }
        }
    }

    private func run(_ sql: String, _ bindings: [Binding]) -> Bool {
        query(sql, bindings) { _ in }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        sqlite3_column_text(row, column).map { String(cString: $0) }
    }
}
