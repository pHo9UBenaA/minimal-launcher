import CryptoKit
import Foundation
import LauncherCore
import Testing
@testable import LauncherApp

@Test func historySurvivesRestartWithoutPlaintextAndExpiresAtDeadline() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let key = SymmetricKey(size: .bits256)
    let copy = Date(timeIntervalSince1970: 1_700_000_000)
    let text = "Private clipboard test 🔐"
    let store = HistoryStore(file: url, key: { key })
    try await store.save(text, at: copy)
    let bytes = try Data(contentsOf: url)
    #expect(bytes.range(of: Data(text.utf8)) == nil)
    let reopened = HistoryStore(file: url, key: { key })
    let entries = try await reopened.read(retention: .day, now: copy)
    #expect(entries.map(\.text) == [text])
    try await reopened.purge(retention: .day, now: copy.addingTimeInterval(86_400))
    let remaining = try await reopened.read(retention: .unlimited, now: copy)
    #expect(remaining.isEmpty)
}

@Test func individualAndBulkDeletion() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let key = SymmetricKey(size: .bits256)
    let store = HistoryStore(file: url, key: { key })
    try await store.save("A", at: .now)
    try await store.save("B", at: .now)
    let items = try await store.read(retention: .day, now: .now)
    let first = try #require(items.first)
    try await store.delete(id: first.id)
    let remaining = try await store.read(retention: .day, now: .now)
    #expect(remaining.map(\.text) == ["A"])
    try await store.clear()
    let empty = try await store.read(retention: .day, now: .now)
    #expect(empty.isEmpty)
}
