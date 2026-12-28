import AppKit
import CryptoKit
import LauncherCore
import SwiftUI
import Testing
@testable import LauncherApp

@MainActor private final class Interaction {
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let board = NSPasteboard.withUniqueName()
    let store: HistoryStore
    let controller: LauncherController
    var model: LauncherModel { controller.model }

    init() throws {
        _ = NSApplication.shared
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "apps")
        defaults.set(false, forKey: "directories")
        defaults.set(true, forKey: "clipboard")
        let key = SymmetricKey(size: .bits256)
        store = HistoryStore(file: .temporaryDirectory.appending(path: suite), key: { key })
        let history = ClipboardHistory(defaults: defaults, store: store, board: board)
        let index = LocalIndex(defaults: defaults, locations: AppLocations(watched: []))
        let log = RequestLog()
        let browser = Browser(id: "com.google.Chrome", label: "Test browser", regular: { _ in log.modes.append("regular") },
                              incognito: { _ in log.modes.append("private") })
        controller = LauncherController(model: LauncherModel(index: index, history: history, defaults: defaults, availableBrowsers: [browser]))
        self.log = log
        controller.configurePanel()
        model.start()
        controller.preparePanel()
    }

    @MainActor final class RequestLog { var modes: [String] = [] }
    let log: RequestLog

    func finish() {
        model.dismiss()
        model.history.enabled = false
        defaults.removePersistentDomain(forName: suite)
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: URL.temporaryDirectory.appending(path: suite))
    }

    func consumed(_ code: UInt16, modifiers: NSEvent.ModifierFlags = [], repeating: Bool = false) throws -> Bool {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 0, windowNumber: controller.panel.windowNumber, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: repeating, keyCode: code))
        return controller.handleKey(event) == nil
    }

    func wait(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        try #require(ready())
        controller.panel.contentView?.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func explicitWebDispatchNeverDowngradesOrSendsOnImplicitReturn() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    model.privateEnabled = false
    model.query = "not-a-local-match"
    model.perform()
    try await session.wait { !model.searching }
    #expect(model.current == nil)
    #expect(session.log.modes.isEmpty)
    #expect(try session.consumed(36, modifiers: [.command, .shift]))
    #expect(session.log.modes.isEmpty)
    model.privateEnabled = true
    #expect(try session.consumed(36, modifiers: [.command, .shift]))
    try await session.wait { session.log.modes == ["private"] }
    session.controller.preparePanel()
    model.query = "regular"
    #expect(try session.consumed(36, modifiers: .command))
    try await session.wait { session.log.modes == ["private", "regular"] }
    session.controller.preparePanel()
    model.query = "explicit"
    #expect(try session.consumed(125))
    model.perform()
    try await session.wait { session.log.modes.count == 3 }
    #expect(session.log.modes.last == "regular")
    model.webEnabled = false
    session.controller.preparePanel()
    model.query = "disabled"
    model.searchWeb(privateMode: false)
    try await session.wait { !model.searching }
    #expect(session.log.modes.count == 3)
}

@MainActor @Test func historyEditingKeysAndScopeTransitionsAreIndependent() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    try await session.store.save("one", at: .now)
    try await session.store.save("two", at: .now)
    model.query = "clipboard"
    model.perform()
    try await session.wait { model.history.visible && !model.searching }
    #expect(model.current?.title == "two")
    model.actionsVisible = true
    session.controller.panel.contentView?.layoutSubtreeIfNeeded()
    #expect(try session.consumed(53))
    #expect(!model.actionsVisible)
    #expect(try !session.consumed(51, modifiers: .command))
    #expect(try !session.consumed(51, modifiers: .option))
    #expect(try !session.consumed(36, modifiers: .command))
    #expect(try session.consumed(51, modifiers: [.command, .shift], repeating: true))
    #expect(model.results.count == 2)
    #expect(try session.consumed(51, modifiers: [.command, .shift]))
    try await session.wait { !model.searching && model.results.count == 1 }
    #expect(model.current == nil)
    #expect(try session.consumed(125))
    model.perform()
    #expect(session.board.string(forType: .string) == "one")
    #expect(!model.history.visible)
    #expect(model.results.isEmpty)
    session.controller.preparePanel()
    model.query = "clipboard"
    model.perform()
    try await session.wait { model.history.visible && !model.searching }
    #expect(try session.consumed(53))
    #expect(!model.history.visible)
    #expect(try session.consumed(53))
    #expect(!model.searching)
}

@MainActor @Test func closingAnActiveSearchDiscardsQueuedSubmission() async throws {
    let session = try Interaction()
    defer { session.finish() }
    var opened = false
    session.model.showSettings = { opened = true }
    session.model.query = "settings"
    session.model.perform()
    #expect(try session.consumed(53))
    session.controller.preparePanel()
    try await session.wait { !session.model.searching }
    #expect(!opened)
    #expect(try session.consumed(43, modifiers: .command))
    #expect(opened)
}
