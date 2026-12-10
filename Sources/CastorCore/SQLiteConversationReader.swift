import Foundation
import SQLite3

public enum SQLiteReaderError: Error, LocalizedError, Equatable, Sendable {
    case openFailed(code: Int32, message: String)
    case prepareFailed(code: Int32, message: String)
    case stepFailed(code: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case let .openFailed(code, message):
            return "无法打开数据库 (code \(code)): \(message)"
        case let .prepareFailed(code, message):
            return "无法准备查询 (code \(code)): \(message)"
        case let .stepFailed(code, message):
            return "查询执行失败 (code \(code)): \(message)"
        }
    }
}

public protocol ConversationDatabaseReading: Sendable {
    func discoverDatabaseURL(customPath: String?) -> URL?
    func fetchConversationIDs(at databaseURL: URL) throws -> Set<String>
}

public struct SQLiteConversationReader: ConversationDatabaseReading, Sendable {
    public init() {}

    public func discoverDatabaseURL(customPath: String?) -> URL? {
        let fileManager = FileManager.default
        if let customPath {
            let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                let expanded = NSString(string: trimmed).expandingTildeInPath
                let customURL = URL(fileURLWithPath: expanded)
                if fileManager.fileExists(atPath: customURL.path) {
                    return customURL
                }
            }
        }

        let cachesURL = fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/com.google.GeminiMacOS/Gemini", isDirectory: true)

        guard let accountDirs = try? fileManager.contentsOfDirectory(
            at: cachesURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var candidates: [(url: URL, modifiedAt: Date)] = []
        for dir in accountDirs {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }

            let storeURL = dir.appendingPathComponent("ChatInfo2.store", isDirectory: false)
            guard fileManager.fileExists(atPath: storeURL.path) else { continue }

            let walURL = dir.appendingPathComponent("ChatInfo2.store-wal", isDirectory: false)
            let storeDate = modificationDate(of: storeURL) ?? .distantPast
            let walDate = modificationDate(of: walURL) ?? .distantPast
            candidates.append((storeURL, max(storeDate, walDate)))
        }

        return candidates.max(by: { $0.modifiedAt < $1.modifiedAt })?.url
    }

    public func fetchConversationIDs(at databaseURL: URL) throws -> Set<String> {
        let maxAttempts = 3
        for attempt in 1...maxAttempts {
            do {
                return try readOnce(at: databaseURL)
            } catch let error as SQLiteReaderError {
                switch error {
                case let .openFailed(code, _), let .prepareFailed(code, _), let .stepFailed(code, _):
                    if (code == SQLITE_BUSY || code == SQLITE_LOCKED) && attempt < maxAttempts {
                        Thread.sleep(forTimeInterval: 0.05)
                        continue
                    }
                    throw error
                }
            }
        }
        return []
    }

    private func readOnce(at databaseURL: URL) throws -> Set<String> {
        var db: OpaquePointer?
        // IMPORTANT: Do NOT pass immutable=1; uncheckpointed WAL rows must remain visible.
        let openResult = sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY, nil)
        guard openResult == SQLITE_OK, let db else {
            let message = db.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown"
            if let db { sqlite3_close(db) }
            throw SQLiteReaderError.openFailed(code: openResult, message: message)
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 500)

        let sql = """
        SELECT DISTINCT ZROBINCONVERSATIONID
        FROM ZCHATINFOSTOREDMODEL
        WHERE ZROBINCONVERSATIONID IS NOT NULL AND ZROBINCONVERSATIONID != ''
        """

        var stmt: OpaquePointer?
        let prepareResult = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        guard prepareResult == SQLITE_OK, let stmt else {
            let message = String(cString: sqlite3_errmsg(db))
            throw SQLiteReaderError.prepareFailed(code: prepareResult, message: message)
        }
        defer { sqlite3_finalize(stmt) }

        var ids = Set<String>()
        while true {
            let stepResult = sqlite3_step(stmt)
            if stepResult == SQLITE_ROW {
                if let cString = sqlite3_column_text(stmt, 0) {
                    let raw = String(cString: cString)
                    let normalized = URLParser.normalize(raw)
                    if !normalized.isEmpty {
                        ids.insert(normalized)
                    }
                }
            } else if stepResult == SQLITE_DONE {
                break
            } else {
                let message = String(cString: sqlite3_errmsg(db))
                throw SQLiteReaderError.stepFailed(code: stepResult, message: message)
            }
        }

        return ids
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private var fileManager: FileManager { .default }
}
