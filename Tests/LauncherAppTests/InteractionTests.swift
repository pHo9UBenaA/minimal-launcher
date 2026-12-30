import AppKit
import CryptoKit
import LauncherCore
import SwiftUI
import os
import Testing
@testable import LauncherApp

@MainActor private final class Interaction {
    let suite = UUID().uuidString
    let defaults: UserDefaults
    let board = NSPasteboard.withUniqueName()
    let store: HistoryStore
    let keyLocked = OSAllocatedUnfairLock(initialState: false)
    let controller: LauncherController
    var model: LauncherModel { controller.model }

    let notifications = NotificationCenter()
    let windows = WindowLog()
    @MainActor final class WindowLog { var titles: [String] = [] }

    init(installed: @escaping (String) -> Bool = { _ in true }) throws {
        _ = NSApplication.shared
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "apps")
        defaults.set(false, forKey: "directories")
        defaults.set(true, forKey: "clipboard")
        let key = SymmetricKey(size: .bits256)
        let locked = self.keyLocked
        store = HistoryStore(file: .temporaryDirectory.appending(path: suite)) {
            guard !locked.withLock({ $0 }) else { throw HistoryError.keyUnavailable }
            return key
        }
        let history = ClipboardHistory(defaults: defaults, store: store, board: board)
        let index = LocalIndex(defaults: defaults, locations: AppLocations(watched: []))
        let log = RequestLog()
        let browser = Browser(id: "com.google.Chrome", label: "Test browser", regular: { _ in log.modes.append("regular") },
                              incognito: { _ in log.modes.append("private") })
        let model = LauncherModel(index: index, history: history, defaults: defaults, availableBrowsers: [browser],
                                  installed: installed)
        controller = LauncherController(model: model, workspaceEvents: notifications, lockEvents: notifications,
                                        registerShortcut: { $0 != .option },
                                        present: { [windows] window in windows.titles.append(window.title) })
        self.log = log
        controller.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        controller.toggle()
    }

    @MainActor final class RequestLog { var modes: [String] = [] }
    let log: RequestLog

    func finish() {
        controller.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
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

@MainActor @Test func missingTargetsRemainConfiguredButUnavailableUntilRefreshed() async throws {
    var installed = Set(["com.apple.finder"])
    let session = try Interaction(installed: { installed.contains($0) })
    defer { session.finish() }
    let model = session.model
    model.opener = "zed"
    model.query = "external only"
    try await session.wait { !model.searching }
    #expect(model.results.isEmpty)
    #expect(!model.canSearchWeb(privateMode: false))
    #expect(model.missingOpeners == ["zed"])
    #expect(model.opener == "zed")
    installed.formUnion(["com.google.Chrome", "dev.zed.Zed"])
    model.refreshTargets()
    try await session.wait { !model.searching }
    #expect(model.results.map(\.action) == [.web(privateMode: false)])
    #expect(model.missingOpeners.isEmpty)
    #expect(model.opener == "zed")
}

@MainActor @Test func staleApplicationAndUnregisteredOpenerReportNonmodalFailures() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    model.index.applicationsEnabled = true
    try await session.wait { !model.index.indexingApps && !model.searching }
    let stale = Candidate("Removed", action: .application(.temporaryDirectory.appending(path: "Removed.app")))
    model.applyResults([stale], preserving: nil)
    model.perform()
    try await session.wait { session.windows.titles.count == 2 }
    #expect(model.appHistory.lastLaunch.isEmpty)
    model.index.directoriesEnabled = true
    model.opener = "missing"
    try await session.wait { !model.index.indexingFolders }
    session.controller.preparePanel()
    try await session.wait { !model.searching }
    model.applyResults([Candidate("Unregistered", action: .directory(.temporaryDirectory))], preserving: nil)
    model.performMenu(.primary)
    try await session.wait { session.windows.titles.count == 3 }
    #expect(session.log.modes.isEmpty)
}

@MainActor @Test func sessionPausesOverlapAndFailedShortcutKeepsTheWorkingBinding() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    model.changeShortcut(.controlOption)
    model.changeShortcut(.option)
    #expect(model.shortcutConflict == .option)
    #expect(model.shortcut == .controlOption)
    #expect(session.defaults.string(forKey: "shortcut") == Shortcut.controlOption.rawValue)
    session.notifications.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    session.notifications.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    try await session.wait { model.history.policy == "Paused while inactive" }
    session.notifications.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    await Task.yield()
    #expect(model.history.policy == "Paused while inactive")
    session.notifications.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
    try await session.wait { model.history.policy != "Paused while inactive" }
    session.notifications.post(name: NSWorkspace.didWakeNotification, object: nil)
    model.history.recordSkippedCopy(.itemTooLarge)
    #expect(session.windows.titles.count == 2)
    model.showSettings()
    #expect(session.windows.titles.last == "Minimal Launcher Settings")
    #expect(model.results.isEmpty)
}

@MainActor @Test func settingsAndActionPanelsRenderWithRecoveryWarningsAndPrivateBrowser() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    model.shortcutConflict = .option
    model.privateEnabled = true
    model.opener = "zed"
    model.history.notifySkippedCopy = { _ in }
    model.history.recordSkippedCopy(.overBudget)
    model.history.pause(minutes: 15)
    model.index.warning = "Reconnect the folder"
    session.defaults.set([Data("unavailable".utf8)], forKey: "roots")
    model.index.directoriesEnabled = true
    try await session.wait { !model.index.indexingFolders }
    #expect(!model.index.unavailable.isEmpty)
    let preferences = NSHostingView(rootView: PreferencesView(model: model))
    preferences.layoutSubtreeIfNeeded()
    #expect(preferences.fittingSize.width == 540)
    #expect(session.defaults.string(forKey: "opener") == "zed")
    model.history.pause(minutes: nil)
    preferences.layoutSubtreeIfNeeded()
    #expect(model.history.pausedUntil == nil)
    let calculator = URL(filePath: "/System/Applications/Calculator.app")
    try await validateApplication(calculator, expectedID: "com.apple.calculator")
    await #expect(throws: DispatchFailure.self) { try await validateApplication(calculator, expectedID: "org.example.changed") }
    model.applyResults([Candidate("Calculator", action: .application(calculator)),
                        Candidate("Folder", action: .directory(.temporaryDirectory))], preserving: nil)
    model.actionsVisible = true
    session.controller.panel.contentView?.layoutSubtreeIfNeeded()
    #expect(model.current?.title == "Calculator")
    model.back()
    #expect(!model.actionsVisible)
}

@Test func wrappedApplicationChecksCurrentBundleIdentifierBeforeLaunch() async throws {
    let files = FileManager.default
    let app = URL.temporaryDirectory.appending(path: "\(UUID()).app")
    let inner = app.appending(path: "Wrapper/Example.app")
    try files.createDirectory(at: inner, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: app) }
    try files.createSymbolicLink(atPath: app.appending(path: "WrappedBundle").path,
                                 withDestinationPath: "Wrapper/Example.app")
    let plist = inner.appending(path: "Info.plist")
    func setIdentifier(_ id: String) throws {
        let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL"]
        try PropertyListEncoder().encode(info).write(to: plist)
    }

    try setIdentifier("org.example.original")
    let indexedID = try #require(Bundle(url: app)?.bundleIdentifier)
    try await validateApplication(app, expectedID: indexedID)
    try setIdentifier("org.example.replacement")
    await #expect(throws: DispatchFailure.self) { try await validateApplication(app, expectedID: indexedID) }
}

@MainActor @Test func lateClickCannotSubmitAnotherQueryAtTheSameWebRow() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    model.query = "unmatched first"
    try await session.wait { !model.searching }
    let rendered = model.revision
    model.query = "unmatched second"
    try await session.wait { !model.searching }
    model.activateRow(0, revision: rendered)
    #expect(model.query == "unmatched second")
    #expect(session.log.modes.isEmpty)
    model.activateRow(0, revision: model.revision)
    try await session.wait { session.log.modes == ["regular"] }
}

@MainActor @Test func compositionKeepsReturnAndNavigationInTheEditor() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let panel = session.controller.panel
    let field = panel.searchField
    let delegate = try #require(field.delegate)
    let editor = NSTextView()
    editor.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(editor.hasMarkedText())
    let enter = #selector(NSResponder.insertNewline(_:))
    #expect(delegate.control?(field, textView: editor, doCommandBy: enter) == false)
    field.stringValue = "日本"
    delegate.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
    #expect(session.model.query == "日本")
    editor.unmarkText()
    #expect(delegate.control?(field, textView: editor, doCommandBy: enter) == true)
    try await session.wait { !session.model.searching }
    #expect(session.log.modes.isEmpty)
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
    #expect(try !session.consumed(36, modifiers: [.command, .shift]))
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
    #expect(try !session.consumed(36, modifiers: .command))
    model.searchWeb(privateMode: false)
    try await session.wait { !model.searching }
    #expect(session.log.modes.count == 3)
}

@MainActor @Test func disablingHistoryCancelsPendingHistoryInputWithoutOfferingItToWebSearch() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    model.query = "clipboard"
    model.perform()
    try await session.wait { model.history.visible && !model.searching }
    var attemptedLaunch = false
    model.dismiss = { attemptedLaunch = true }
    model.query = "private history filter"
    model.move(1)
    model.perform()
    model.history.enabled = false
    try await session.wait { !model.searching }
    #expect(model.query.isEmpty)
    #expect(!attemptedLaunch)
    #expect(session.log.modes.isEmpty)
}

@MainActor @Test func failedHistoryExpansionNeverCopiesCachedTextAfterLosingKeyAccess() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    for _ in 0...50 { try await session.store.save("sample", at: .now) }
    model.query = "clipboard"
    model.perform()
    try await session.wait { model.history.visible && !model.searching }
    session.keyLocked.withLock { $0 = true }
    model.query = "sample"
    model.perform()
    try await session.wait { !model.searching }
    #expect(model.history.visible)
    #expect(model.history.problem != nil)
    #expect(model.results.isEmpty)
    #expect(session.board.string(forType: .string) == nil)
    session.keyLocked.withLock { $0 = false }
    model.history.configure()
    #expect(model.history.keyAccessPaused)
    #expect(!model.history.loading)
    model.history.pause(minutes: nil)
    try await session.wait { !model.searching && !model.results.isEmpty }
    #expect(session.board.string(forType: .string) == nil)
}

@MainActor @Test func historyOpensWithABoundedPageAndSearchesBeyondItBeforeReturn() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    try await session.store.save("oldest match", at: .now)
    for number in 0..<51 { try await session.store.save("item \(number)", at: .now) }
    model.query = "clipboard"
    model.perform()
    try await session.wait { model.history.visible && !model.searching }
    #expect(model.results.count == 50)
    #expect(model.current?.title == "item 50")
    model.query = "oldest"
    model.perform()
    try await session.wait { !model.history.visible }
    #expect(session.board.string(forType: .string) == "oldest match")
    session.controller.preparePanel()
    model.query = "clipboard"
    model.perform()
    try await session.wait { model.history.visible && !model.searching }
    model.move(-1)
    try await session.wait { !model.searching }
    #expect(model.current?.title == "oldest match")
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
    model.perform()
    #expect(session.board.string(forType: .string) == nil)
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

@MainActor @Test func keyboardTransitionMatrixKeepsQueuedAndReadyNavigationEquivalent() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    enum State: CaseIterable { case pending, ready, menu }
    enum Event: CaseIterable { case up, down, escape, edit }
    var covered = 0
    let total = State.allCases.count * Event.allCases.count
    for state in State.allCases {
        for event in Event.allCases {
            model.resetPanel(hidden: false)
            if state == .ready || state == .menu { try await session.wait { !model.searching } }
            model.actionsVisible = state == .menu
            switch event {
            case .up: model.move(-1)
            case .down: model.move(1)
            case .escape: model.back()
            case .edit: model.query = "settings"
            }
            try await session.wait { !model.searching }
            if event == .escape && state != .menu {
                try #require(model.results.isEmpty && !model.actionsVisible)
            } else if event == .edit {
                try #require(model.current?.action == .settings && !model.actionsVisible)
            } else if state == .menu {
                try #require(model.current?.action == .clipboard)
                try #require(model.actionsVisible == (event != .escape))
            } else {
                try #require(model.current?.action == .settings)
            }
            covered += 1
        }
    }
    #expect(covered * 100 >= total * 90)
}

@MainActor @Test func offscreenInputToLayout() async throws {
    let session = try Interaction()
    defer { session.finish() }
    let model = session.model
    let panel = session.controller.panel
    var queries: [Duration] = []
    var navigation: [Duration] = []
    var openings: [Duration] = []
    var dismissals: [Duration] = []
    let clock = ContinuousClock()
    for _ in 0..<20 {
        model.dismiss()
        openings.append(clock.measure { session.controller.toggle() })
        let start = clock.now
        model.query = "set"
        model.query = "settings"
        while model.searching && clock.now - start < .seconds(2) { await Task.yield() }
        panel.contentView?.layoutSubtreeIfNeeded()
        queries.append(clock.now - start)
        try #require(model.current?.action == .settings)
        navigation.append(clock.measure {
            model.move(1)
            panel.contentView?.layoutSubtreeIfNeeded()
        })
        #expect(model.current?.action == .web(privateMode: false))
        model.move(-1)
        model.showSettings = model.dismiss
        dismissals.append(clock.measure { model.perform() })
        try #require(model.results.isEmpty && !model.searching)
    }
    for (name, samples) in [("prepare", openings), ("input-layout", queries), ("move", navigation), ("dismiss", dismissals)] {
        let sorted = samples.sorted()
        print("Offscreen \(name) p50: \(sorted[9]), p95: \(sorted[18])")
    }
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
