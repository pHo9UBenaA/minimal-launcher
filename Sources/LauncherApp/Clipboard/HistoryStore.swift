import CryptoKit
import Foundation
import LauncherCore
import SQLite3

struct HistoryItem: Identifiable, Sendable {
    let id: Int64
    let text: String
    let copiedAt: Date
}

actor HistoryStore {
    private let file: URL
    private let key: @Sendable () throws -> SymmetricKey

    init(file: URL = URL.applicationSupportDirectory.appending(path: "History.sqlite"),
         key: @escaping @Sendable () throws -> SymmetricKey = historyKey) {
        self.file = file
        self.key = key
    }

    func save(_ text: String, at date: Date) throws {
        guard let payload = try AES.GCM.seal(Data(text.utf8), using: key()).combined else {
            throw HistoryError.invalidPayload
        }
        let db = try Database(file)
        try db.statement("INSERT INTO history (copied, payload) VALUES (?, ?)") { statement in
            try payload.withUnsafeBytes { bytes in
                guard sqlite3_bind_double(statement, 1, date.timeIntervalSince1970) == SQLITE_OK,
                      sqlite3_bind_blob64(statement, 2, bytes.baseAddress, UInt64(bytes.count), sqliteTransient) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_DONE else { throw HistoryError.storage }
            }
        }
    }

    func read(retention: ClipboardRetention, now: Date) throws -> [HistoryItem] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let db = try Database(file)
        let secret = try key()
        var entries: [HistoryItem] = []
        try db.statement("SELECT id, copied, payload FROM history ORDER BY copied DESC, id DESC") { statement in
            while try db.hasRow(statement) {
                try Task.checkCancellation()
                let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
                guard !retention.isExpired(copiedAt: date, now: now) else { continue }
                guard let bytes = sqlite3_column_blob(statement, 2) else { throw HistoryError.invalidPayload }
                let payload = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 2)))
                let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: payload), using: secret)
                entries.append(HistoryItem(id: sqlite3_column_int64(statement, 0),
                                           text: String(decoding: plaintext, as: UTF8.self), copiedAt: date))
            }
        }
        return entries
    }

    @discardableResult
    func purge(retention: ClipboardRetention, now: Date) throws -> Date? {
        guard retention != .unlimited, FileManager.default.fileExists(atPath: file.path) else { return nil }
        let db = try Database(file)
        var expired: [Int64] = []
        var next: Date?
        try db.statement("SELECT id, copied FROM history ORDER BY copied") { statement in
            while try db.hasRow(statement) {
                let copy = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
                if retention.isExpired(copiedAt: copy, now: now) {
                    expired.append(sqlite3_column_int64(statement, 0))
                } else if let deadline = retention.deadline(for: copy) {
                    next = min(next ?? deadline, deadline)
                }
            }
        }
        if !expired.isEmpty {
            try db.execute("BEGIN")
            for id in expired { try db.delete(id) }
            try db.execute("COMMIT")
        }
        return next
    }

    func delete(id: Int64) throws { try Database(file).delete(id) }
    func clear() throws { try Database(file).execute("DELETE FROM history") }
}

// SQLite finalizes the statement after the Swift buffer's lifetime ends.
private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class Database {
    private let connection: OpaquePointer

    init(_ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(file.path, &handle) == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            throw HistoryError.storage
        }
        connection = handle
        try execute("CREATE TABLE IF NOT EXISTS history (id INTEGER PRIMARY KEY AUTOINCREMENT, copied REAL NOT NULL, payload BLOB NOT NULL)")
    }

    deinit { sqlite3_close(connection) }

    func statement(_ sql: String, run: (OpaquePointer) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw HistoryError.storage
        }
        defer { sqlite3_finalize(statement) }
        try run(statement)
    }

    func hasRow(_ statement: OpaquePointer) throws -> Bool {
        switch sqlite3_step(statement) {
        case SQLITE_ROW: true
        case SQLITE_DONE: false
        default: throw HistoryError.storage
        }
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK else { throw HistoryError.storage }
    }

    func delete(_ id: Int64) throws {
        try statement("DELETE FROM history WHERE id = ?") { statement in
            guard sqlite3_bind_int64(statement, 1, id) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_DONE else { throw HistoryError.storage }
        }
    }
}
