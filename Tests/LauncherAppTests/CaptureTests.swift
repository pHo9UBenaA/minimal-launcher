import AppKit
import CryptoKit
import os
import SwiftUI
import LauncherCore
import Testing
@testable import LauncherApp

@MainActor private func waitFor(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(4)
    while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    try #require(ready())
}

@Test @MainActor func isolatedCapturePauseReloadCopyAndDelete() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let board = NSPasteboard.withUniqueName()
    let url = URL.temporaryDirectory.appending(path: suite)
    let key = SymmetricKey(size: .bits256)
    let store = HistoryStore(file: url, key: { key })
    let history = ClipboardHistory(defaults: defaults, store: store, board: board)
    defer {
        history.enabled = false
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: url)
    }
    history.retention = .week
    history.masked = true
    history.itemMiB = 1
    history.totalMiB = 2
    history.maxEntries = 100
    history.excludedApps = "example.ignore"
    history.enabled = true
    history.pause(minutes: 5)
    board.clearContents()
    board.setString("paused", forType: .string)
    history.pause(minutes: nil)
    history.suspend("screen", active: true)
    board.clearContents()
    board.setString("locked", forType: .string)
    history.suspend("screen", active: false)
    history.show()
    try await waitFor { !history.loading }
    #expect(history.candidates.isEmpty)
    for value in ["one", "two"] {
        board.clearContents()
        board.setString(value, forType: .string)
        await history.checkForCopy()
        try await waitFor { !history.loading }
    }
    #expect(history.candidates.map(\.title) == ["two", "one"])
    guard case .copy(let id) = history.candidates.last?.action else { Issue.record("Missing entry"); return }
    #expect(history.copy(id))
    #expect(board.string(forType: .string) == "one")
    await history.checkForCopy()
    history.remove(id)
    try await waitFor { history.candidates.count == 1 }
    #expect(!history.copy(id))
    history.remove()
    #expect(history.removing)
    try await waitFor { history.candidates.isEmpty && !history.loading }
    #expect(history.cleared)
    board.clearContents()
    board.setString("new entry", forType: .string)
    await history.checkForCopy()
    #expect(!history.cleared)
    history.close()
    #expect(!history.visible)
}

@Test @MainActor func captureLimitsSignalEverySkippedCopyEvenWithAnExistingWarning() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let url = URL.temporaryDirectory.appending(path: suite)
    let board = NSPasteboard.withUniqueName()
    let store = HistoryStore(file: url, key: { throw HistoryError.keyUnavailable })
    let history = ClipboardHistory(defaults: defaults, store: store, board: board)
    defer {
        history.enabled = false
        defaults.removePersistentDomain(forName: suite)
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: url)
    }
    history.enabled = true
    var notices: [String] = []
    history.notifySkippedCopy = { notices.append($0) }
    for text in [String(repeating: "x", count: 1_048_577), "synthetic secret"] {
        board.clearContents()
        board.setString(text, forType: .string)
        await history.checkForCopy()
    }
    #expect(notices.count == 2)
    #expect(notices.first?.contains("size limit") == true)
    #expect(notices.last?.contains("Keychain") == true)
    #expect(notices.allSatisfy { !$0.contains("synthetic secret") })
    let entries = try await store.read(retention: .unlimited, now: .now)
    #expect(entries.isEmpty)
}

@Test @MainActor func deniedKeyAccessStopsAutomaticRequestsUntilExplicitResume() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let url = URL.temporaryDirectory.appending(path: suite)
    let board = NSPasteboard.withUniqueName()
    let key = SymmetricKey(size: .bits256)
    let lookups = OSAllocatedUnfairLock(initialState: 0)
    let store = HistoryStore(file: url) {
        let attempt = lookups.withLock { $0 += 1; return $0 }
        if attempt == 1 { throw HistoryError.keyUnavailable }
        return key
    }
    let history = ClipboardHistory(defaults: defaults, store: store, board: board)
    defer {
        history.enabled = false
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: url)
    }
    history.enabled = true
    for value in ["denied", "while paused"] {
        board.clearContents()
        board.setString(value, forType: .string)
        await history.checkForCopy()
        history.configure()
    }
    #expect(lookups.withLock { $0 } == 1)
    #expect(history.policy.contains("Keychain"))
    history.acknowledgeWarning()
    let restarted = ClipboardHistory(defaults: defaults, store: store, board: board)
    #expect(restarted.keyAccessPaused)
    #expect(restarted.problem != nil)
    history.pause(minutes: nil)
    await history.checkForCopy()
    board.clearContents()
    board.setString("after resume", forType: .string)
    await history.checkForCopy()
    let saved = try await store.read(retention: .unlimited, now: .now)
    #expect(saved.map(\.text) == ["after resume"])
}

@Test @MainActor func preferencesLayoutDoesNotRequireLiveHistory() throws {
    _ = NSApplication.shared
    let model = LauncherModel()
    let view = NSHostingView(rootView: PreferencesView(model: model))
    view.layoutSubtreeIfNeeded()
    #expect(view.fittingSize.width > 0)
}

@Test @MainActor func capacityWarningSurvivesRestartUntilAcknowledged() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = ClipboardHistory(defaults: defaults)
    var banners: [String] = []
    history.notifySkippedCopy = { banners.append($0) }
    history.recordSkippedCopy(.overBudget)
    history.recordSkippedCopy(.itemTooLarge)
    #expect(banners.count == 2)
    #expect(banners.last == history.warning)
    let restarted = ClipboardHistory(defaults: defaults)
    #expect(restarted.warning?.contains("not saved") == true)
    restarted.acknowledgeWarning()
    #expect(ClipboardHistory(defaults: defaults).warning == nil)
}

@Test @MainActor func captureSkipsSensitiveAndNonTextFormats() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("sample", forType: .string)
    #expect(captureText(from: board) == "sample")
    board.setString("example.private", forType: .init("org.nspasteboard.source"))
    #expect(captureText(from: board, excluding: ["example.private"]) == nil)
    #expect(captureText(from: board, excluding: ["example.other"]) == "sample")
    let excluded: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff,
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")]
    for type in excluded {
        board.clearContents()
        board.setString("sample", forType: .string)
        board.setData(Data(), forType: type)
        #expect(captureText(from: board) == nil)
    }
}
