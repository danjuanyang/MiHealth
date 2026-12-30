import Foundation
import GRDB

/// GRDB 数据库封装：负责打开/创建 SQLite 文件（或内存库）、启用 WAL 与执行 Schema 迁移。
///
/// - `path == nil`：默认存 Application Support `MiHealth/mihealth.sqlite`；
/// - `path == ":memory:"` 或空串：使用内存库（`try DatabaseQueue()`）；
/// - 其它路径：按文件打开（自动创建父目录）。
final class HealthDatabase {
    let dbQueue: DatabaseQueue

    /// 默认数据库文件路径：`Application Support/MiHealth/mihealth.sqlite`。
    static func defaultPath() -> String {
        let fm = FileManager.default
        if let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            return base
                .appendingPathComponent("MiHealth", isDirectory: true)
                .appendingPathComponent("mihealth.sqlite")
                .path
        }
        // 极端情况下 Application Support 不可用：退回内存库，避免启动崩溃。
        return ":memory:"
    }

    init(path: String? = nil) throws {
        let resolved: String = path ?? HealthDatabase.defaultPath()
        if !resolved.isEmpty, resolved != ":memory:" {
            let url = URL(fileURLWithPath: resolved)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            var config = Configuration()
            config.journalMode = .wal
            config.busyMode = .timeout(5)
            self.dbQueue = try DatabaseQueue(path: resolved, configuration: config)
        } else {
            // GRDB 无 path 的 `DatabaseQueue()` 为内存库。
            self.dbQueue = try DatabaseQueue()
        }
        try configure()
    }

    // MARK: - 配置与迁移

    private func configure() throws {
        try dbQueue.inDatabase { db in
            // 文件库已通过 Configuration.journalMode = .wal 开启 WAL；内存库返回 memory，无副作用。
            // 这些 PRAGMA 会返回一行结果，`db.execute` 会步进到 DONE。
            try db.execute(sql: "PRAGMA journal_mode = WAL")
            try db.execute(sql: "PRAGMA busy_timeout = 5000")
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }

        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            for statement in Schema.statements {
                try db.execute(sql: statement)
            }
            let args: [DatabaseValueConvertible?] = [
                String(Schema.SCHEMA_VERSION),
                Int(Date().timeIntervalSince1970),
            ]
            try db.execute(
                sql: """
                INSERT INTO kv_store (key, value, updated_at) VALUES ('schema_version', ?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
                """,
                arguments: StatementArguments(args)
            )
        }
        try migrator.migrate(dbQueue)
    }

    // MARK: - 读写 helper

    func read<T>(_ block: (Database) throws -> T) throws -> T {
        try dbQueue.read { db in try block(db) }
    }

    func write<T>(_ block: (Database) throws -> T) throws -> T {
        try dbQueue.write { db in try block(db) }
    }

    /// 列出 `sqlite_master` 中指定类型（`"table"` / `"index"`）的对象名，供诊断与测试使用。
    func sqliteMasterNames(type: String) throws -> [String] {
        try read { db -> [String] in
            let args: [DatabaseValueConvertible?] = [type]
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = ?",
                arguments: StatementArguments(args)
            )
            return rows.compactMap { $0["name"] as String? }
        }
    }

    /// 统计表行数（仅接受内部固定的表名，避免拼接外部输入）。
    func rowCount(of table: String) throws -> Int {
        guard Schema.tableNames.contains(table) else { return 0 }
        return try read { db -> Int in
            guard let row = try Row.fetchOne(db, sql: "SELECT COUNT(*) AS c FROM \(table)") else {
                return 0
            }
            return row["c"] as Int
        }
    }

    /// 读取 `kv_store` 中指定键的原始字符串值（供测试/诊断使用）。
    func kvString(_ key: String) throws -> String? {
        let args: [DatabaseValueConvertible?] = [key]
        return try read { db -> String? in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT value FROM kv_store WHERE key = ?",
                arguments: StatementArguments(args)
            ) else { return nil }
            return row["value"] as String?
        }
    }
}
