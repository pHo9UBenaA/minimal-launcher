import CryptoKit
import Foundation
import LauncherCore
import SQLite3

struct HistoryItem: Identifiable, Sendable {
    let id: Int64
    let text: String
    let copiedAt: Date
}

struct HistoryLimits: Sendable {
    var itemBytes = 1_048_576
    var entries = 10_000
    var totalBytes = 100 * 1_048_576
}

struct HistorySnapshot: Sendable {
    var items: [HistoryItem] = []
    var unreadable = false
    var hasMore = false
}

actor HistoryStore {
    private let file: URL
    private let key: @Sendable (Bool) throws -> SymmetricKey

    init(file: URL = URL.applicationSupportDirectory.appending(path: "History.sqlite"),
         key: (@Sendable () throws -> SymmetricKey)? = nil) {
        self.file = file
        self.key = { create in
            if let key { return try key() }
            return try historyKey(allowCreation: create)
        }
    }

    func save(_ text: String, at date: Date, limits: HistoryLimits = .init()) throws {
        let size = text.utf8.count
        guard size <= min(limits.itemBytes, limits.totalBytes) else { throw HistoryError.itemTooLarge }
        let db = try Database(file)
        try db.execute("BEGIN IMMEDIATE")
        var usage = try db.usage()
        // A lower setting or an upgrade must not silently prune an existing archive.
        guard usage.count <= limits.entries, usage.bytes <= limits.totalBytes else { throw HistoryError.overBudget }
        let secret = try key(usage.count == 0)
        if usage.count > 0 { try db.verifyKey(secret) }
        guard let payload = try AES.GCM.seal(Data(text.utf8), using: secret).combined else {
            throw HistoryError.invalidPayload
        }
        while usage.count >= limits.entries || usage.bytes + size > limits.totalBytes {
            try Task.checkCancellation()
            try db.execute("DELETE FROM history WHERE id = (SELECT id FROM history ORDER BY copied, id LIMIT 1)")
            let next = try db.usage()
            guard next.count < usage.count else { throw HistoryError.storage }
            usage = next
        }
        try db.statement("INSERT INTO history (copied, payload) VALUES (?, ?)") { statement in
            try payload.withUnsafeBytes { bytes in
                guard sqlite3_bind_double(statement, 1, date.timeIntervalSince1970) == SQLITE_OK,
                      sqlite3_bind_blob64(statement, 2, bytes.baseAddress, UInt64(bytes.count), sqliteTransient) == SQLITE_OK,
                      sqlite3_step(statement) == SQLITE_DONE else { throw HistoryError.storage }
            }
        }
        try Task.checkCancellation()
        try db.execute("COMMIT")
    }

    func read(retention: ClipboardRetention, now: Date) throws -> [HistoryItem] {
        try snapshot(retention: retention, now: now).items
    }

    func snapshot(retention: ClipboardRetention, now: Date, reusing existing: [Int64: HistoryItem] = [:],
                  limit: Int = .max) throws -> HistorySnapshot {
        var snapshot = HistorySnapshot()
        guard FileManager.default.fileExists(atPath: file.path) else { return snapshot }
        let db = try Database(file)
        guard try db.usage().count > 0 else { return snapshot }
        let secret = try key(false)
        try db.statement("SELECT id, copied, payload FROM history ORDER BY copied DESC, id DESC") { statement in
            while try db.hasRow(statement) {
                try Task.checkCancellation()
                let date = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
                guard !retention.isExpired(copiedAt: date, now: now) else { continue }
                if snapshot.items.count >= limit { snapshot.hasMore = true; break }
                let id = sqlite3_column_int64(statement, 0)
                if let item = existing[id], item.copiedAt == date {
                    snapshot.items.append(item)
                } else if let text = try? db.decrypt(statement, column: 2, using: secret) {
                    snapshot.items.append(HistoryItem(id: id, text: text, copiedAt: date))
                } else {
                    snapshot.unreadable = true
                }
            }
        }
        return snapshot
    }

    @discardableResult
    func purge(retention: ClipboardRetention, now: Date) throws -> Date? {
        guard retention != .unlimited, FileManager.default.fileExists(atPath: file.path) else { return nil }
        let db = try Database(file)
        var expired: [Int64] = []
        var next: Date?
        try db.statement("SELECT id, copied FROM history ORDER BY copied") { statement in
            while try db.hasRow(statement) {
                try Task.checkCancellation()
                let copy = Date(timeIntervalSince1970: sqlite3_column_double(statement, 1))
                if retention.isExpired(copiedAt: copy, now: now) {
                    expired.append(sqlite3_column_int64(statement, 0))
                } else if let deadline = retention.deadline(for: copy) {
                    next = min(next ?? deadline, deadline)
                    // Calendar month clamping can reorder deadlines; a fixed 24 hours cannot.
                    if retention == .day { break }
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
        try execute("""
            CREATE TABLE IF NOT EXISTS history (id INTEGER PRIMARY KEY AUTOINCREMENT, copied REAL NOT NULL, payload BLOB NOT NULL);
            CREATE INDEX IF NOT EXISTS history_dates ON history(copied, id);
            CREATE TABLE IF NOT EXISTS history_usage (singleton INTEGER PRIMARY KEY CHECK(singleton=1), entries INTEGER, bytes INTEGER);
            CREATE TRIGGER IF NOT EXISTS history_added AFTER INSERT ON history BEGIN
                UPDATE history_usage SET entries=entries+1, bytes=bytes+length(NEW.payload)-28;
            END;
            CREATE TRIGGER IF NOT EXISTS history_removed AFTER DELETE ON history BEGIN
                UPDATE history_usage SET entries=entries-1, bytes=bytes-length(OLD.payload)+28;
            END;
            """)
        // Combined AES-GCM adds a 12-byte nonce and a 16-byte tag per entry.
        try statement("SELECT 1 FROM history_usage") { row in
            if try !hasRow(row) {
                try execute("INSERT OR IGNORE INTO history_usage SELECT 1,count(*),coalesce(sum(length(payload)-28),0) FROM history")
            }
        }
    }

    func usage() throws -> (count: Int, bytes: Int) {
        var result = (0, 0)
        try statement("SELECT entries, bytes FROM history_usage") { row in
            guard try hasRow(row) else { throw HistoryError.storage }
            result = (Int(sqlite3_column_int64(row, 0)), Int(sqlite3_column_int64(row, 1)))
        }
        return result
    }

    func verifyKey(_ secret: SymmetricKey) throws {
        try statement("SELECT payload FROM history ORDER BY copied DESC, id DESC LIMIT 3") { row in
            while try hasRow(row) {
                if (try? decrypt(row, column: 0, using: secret)) != nil { return }
            }
            throw HistoryError.keyUnavailable
        }
    }

    func decrypt(_ row: OpaquePointer, column: Int32, using secret: SymmetricKey) throws -> String {
        guard let bytes = sqlite3_column_blob(row, column) else { throw HistoryError.invalidPayload }
        let payload = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, column)))
        let plaintext = try AES.GCM.open(AES.GCM.SealedBox(combined: payload), using: secret)
        return String(decoding: plaintext, as: UTF8.self)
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
