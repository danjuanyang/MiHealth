import Foundation
import SQLite3

public enum SQLiteError: Error, CustomStringConvertible {
    case open(String)
    case exec(sql: String, message: String)
    case bind(String)
    case step(String)

    public var description: String {
        switch self {
        case .open(let msg): return "SQLite open failed: \(msg)"
        case .exec(let sql, let msg): return "SQLite exec failed: \(msg) | SQL: \(sql)"
        case .bind(let msg): return "SQLite bind failed: \(msg)"
        case .step(let msg): return "SQLite step failed: \(msg)"
        }
    }
}

public enum SQLiteValue: Equatable, Sendable {
    case int(Int)
    case double(Double)
    case text(String)
    case null
}

/// SQLite3 C API 的轻量同步封装；无外部 SPM 依赖，适配 CI 离线构建。
/// 所有操作由内部锁串行化，可在 `HealthStore` 中安全共享。
public final class SQLiteDatabase: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()

    public init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &handle, flags, nil)
        guard rc == SQLITE_OK, let handle else {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(rc)"
            if let handle { sqlite3_close(handle) }
            throw SQLiteError.open(msg)
        }
        try exec("PRAGMA busy_timeout = 5000;")
        if path != ":memory:" {
            try? exec("PRAGMA journal_mode = WAL;")
        }
        try exec("PRAGMA synchronous = NORMAL;")
    }

    deinit {
        sqlite3_close(handle)
    }

    public func exec(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var err: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &err)
        if rc != SQLITE_OK {
            let msg = err.map { String(cString: $0) } ?? "rc=\(rc)"
            if let err { sqlite3_free(err) }
            throw SQLiteError.exec(sql: sql, message: msg)
        }
    }

    public func execBatch(_ statements: [String]) throws {
        for stmt in statements {
            try exec(stmt)
        }
    }

    @discardableResult
    public func run(_ sql: String, bindings: [SQLiteValue] = []) throws -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let stmt else {
            throw SQLiteError.exec(sql: sql, message: lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        try bind(stmt, values: bindings, sql: sql)
        let stepRc = sqlite3_step(stmt)
        guard stepRc == SQLITE_DONE || stepRc == SQLITE_ROW else {
            throw SQLiteError.step(message: "\(lastErrorMessage()) (rc=\(stepRc))")
        }
        return Int(sqlite3_changes(handle))
    }

    public func query(
        _ sql: String,
        bindings: [SQLiteValue] = [],
        _ consume: (Row) throws -> Void
    ) throws {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        let prepareRc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        guard prepareRc == SQLITE_OK, let stmt else {
            throw SQLiteError.exec(sql: sql, message: lastErrorMessage())
        }
        defer { sqlite3_finalize(stmt) }
        try bind(stmt, values: bindings, sql: sql)
        let row = Row(stmt: stmt)
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else {
                throw SQLiteError.step(message: "\(lastErrorMessage()) (rc=\(rc))")
            }
            try consume(row)
        }
    }

    public func transaction(_ body: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE;")
        do {
            try body()
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    private func bind(_ stmt: OpaquePointer, values: [SQLiteValue], sql: String) throws {
        for (idx, value) in values.enumerated() {
            let pos = Int32(idx + 1)
            let rc: Int32
            switch value {
            case .int(let v): rc = sqlite3_bind_int64(stmt, pos, Int64(v))
            case .double(let v): rc = sqlite3_bind_double(stmt, pos, v)
            case .text(let v): rc = sqlite3_bind_text(stmt, pos, v, -1, SQLITE_TRANSIENT)
            case .null: rc = sqlite3_bind_null(stmt, pos)
            }
            guard rc == SQLITE_OK else {
                throw SQLiteError.bind(message: "\(lastErrorMessage()) (rc=\(rc)) at param \(pos)")
            }
        }
    }

    private func lastErrorMessage() -> String {
        handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
    }

    public struct Row {
        private let stmt: OpaquePointer

        fileprivate init(stmt: OpaquePointer) {
            self.stmt = stmt
        }

        public var columnCount: Int { Int(sqlite3_column_count(stmt)) }

        public func columnName(_ index: Int) -> String {
            String(cString: sqlite3_column_name(stmt, Int32(index)))
        }

        public func isNull(_ index: Int) -> Bool {
            sqlite3_column_type(stmt, Int32(index)) == SQLITE_NULL
        }

        public func int(_ index: Int) -> Int? {
            guard !isNull(index) else { return nil }
            return Int(sqlite3_column_int64(stmt, Int32(index)))
        }

        public func double(_ index: Int) -> Double? {
            guard !isNull(index) else { return nil }
            return sqlite3_column_double(stmt, Int32(index))
        }

        public func text(_ index: Int) -> String? {
            guard !isNull(index) else { return nil }
            return String(cString: sqlite3_column_text(stmt, Int32(index)))
        }

        public func int(_ name: String) -> Int? {
            guard let idx = index(for: name) else { return nil }
            return int(idx)
        }

        public func double(_ name: String) -> Double? {
            guard let idx = index(for: name) else { return nil }
            return double(idx)
        }

        public func text(_ name: String) -> String? {
            guard let idx = index(for: name) else { return nil }
            return text(idx)
        }

        private func index(for name: String) -> Int? {
            for i in 0..<columnCount where columnName(i) == name {
                return i
            }
            return nil
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
