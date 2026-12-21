import Foundation
import SQLite3

public enum SQLiteReaderError: Error, LocalizedError {
    case fileNotFound(String)
    case openFailed(String)
    case queryFailed(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let p): return "未找到数据库文件：\(p)"
        case .openFailed(let msg): return "无法打开数据库：\(msg)"
        case .queryFailed(let msg): return "数据库查询失败：\(msg)"
        }
    }
}

/// 轻量只读 SQLite3 读取器：自动将 .sqlite / -wal / -shm 三件套复制到临时目录后再只读打开，绝不干扰或锁定原应用数据库
public final class SQLiteReader {
    private var db: OpaquePointer?
    private let tempDir: URL

    public init(copyingDatabaseAt sourceURL: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw SQLiteReaderError.fileNotFound(sourceURL.path)
        }

        let dir = fm.temporaryDirectory.appendingPathComponent("LaunchNovaSQLite-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        self.tempDir = dir

        let copiedDB = dir.appendingPathComponent(sourceURL.lastPathComponent)
        try fm.copyItem(at: sourceURL, to: copiedDB)

        // 同步复制 WAL / SHM（若存在）以读取最新提交数据
        for suffix in ["-wal", "-shm"] {
            let sidecarSrc = URL(fileURLWithPath: sourceURL.path + suffix)
            if fm.fileExists(atPath: sidecarSrc.path) {
                let sidecarDst = URL(fileURLWithPath: copiedDB.path + suffix)
                try? fm.copyItem(at: sidecarSrc, to: sidecarDst)
            }
        }

        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(copiedDB.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let msg = handle.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "code \(rc)"
            if let h = handle { sqlite3_close(h) }
            try? fm.removeItem(at: dir)
            throw SQLiteReaderError.openFailed(msg)
        }
        self.db = opened
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
        try? FileManager.default.removeItem(at: tempDir)
    }

    /// 执行只读 SQL 查询，通过闭包逐行读取列值
    public func query(_ sql: String, rowHandler: (OpaquePointer) -> Void) throws {
        guard let db else { throw SQLiteReaderError.openFailed("数据库已关闭") }
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let statement = stmt else {
            let msg = String(cString: sqlite3_errmsg(db))
            throw SQLiteReaderError.queryFailed(msg)
        }
        defer { sqlite3_finalize(statement) }

        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                rowHandler(statement)
            } else if step == SQLITE_DONE {
                break
            } else {
                let msg = String(cString: sqlite3_errmsg(db))
                throw SQLiteReaderError.queryFailed(msg)
            }
        }
    }

    public static func intColumn(_ stmt: OpaquePointer, index: Int32) -> Int {
        Int(sqlite3_column_int64(stmt, index))
    }

    public static func stringColumn(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard let cStr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: cStr)
    }
}
