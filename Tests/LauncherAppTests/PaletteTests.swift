import AppKit
import SwiftUI
import Testing
import LauncherCore
@testable import LauncherApp

@MainActor @Test func focusedSearchNavigatesResultsWithoutTakingOverEditingShortcuts() throws {
    _ = NSApplication.shared
    let panel = LauncherPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
    panel.contentView = panel.searchField
    panel.makeFirstResponder(panel.searchField)

    func step(_ code: UInt16, _ key: String, _ flags: NSEvent.ModifierFlags) throws -> Int? {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: key,
            charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        return panel.selectionStep(for: event)
    }

    #expect(try step(126, "\u{f700}", .function) == -1)
    #expect(try step(125, "\u{f701}", .function) == 1)
    #expect(try step(35, "p", .control) == -1)
    #expect(try step(45, "n", .control) == 1)
    #expect(try step(35, "p", []) == nil)
    #expect(try step(45, "n", [.control, .command]) == nil)
    #expect(try step(0, "a", .control) == nil)
    panel.makeFirstResponder(nil)
    #expect(try step(35, "p", .control) == nil)
}

@MainActor @Test func searchFieldIsCenteredInTheHeader() {
    _ = NSApplication.shared
    let field = NSTextField()
    let view = NSHostingView(rootView: LauncherView(model: LauncherModel(), searchField: field))
    view.frame.size = NSSize(width: 680, height: 448)
    view.layoutSubtreeIfNeeded()
    let frame = field.convert(field.bounds, to: view)
    let centerFromTop = view.isFlipped ? frame.midY : view.bounds.height - frame.midY
    #expect(abs(centerFromTop - 26) <= 1)
    #expect(abs(frame.height - field.intrinsicContentSize.height) <= 1)
}

@MainActor @Test func typingKeepsRowsUntilTheLatestSearchFinishes() async throws {
    let model = LauncherModel()
    model.results = [Candidate("Previous", action: .clipboard)]
    var openedAt: ContinuousClock.Instant?
    model.showSettings = { openedAt = .now }

    for prefix in ["s", "se"] {
        model.query = prefix
        #expect(model.current?.title == "Previous")
        #expect(model.searching)
    }
    let lastInput = ContinuousClock.now
    model.query = "settings"
    #expect(model.searching)
    model.perform()
    #expect(openedAt == nil)

    // The main actor may not resume the test until after the debounce has elapsed.
    let deadline = lastInput + .seconds(5)
    while model.searching && ContinuousClock.now < deadline {
        #expect(model.current?.title == "Previous")
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(!model.searching)
    #expect(model.current?.action == .settings)
    let submitted = try #require(openedAt)
    #expect(submitted - lastInput >= .milliseconds(100))
}

@MainActor @Test(arguments: [false, true])
func launchDismissesOnceBeforeOpeningAndReportsOnlyFailures(fails: Bool) async {
    let model = LauncherModel()
    var events: [String] = []
    model.dismiss = { events.append("dismiss") }
    model.showLaunchError = { events.append("error") }

    let task = model.launch {
        events.append("open")
        if fails { throw CocoaError(.fileNoSuchFile) }
    }
    #expect(events == ["dismiss"])
    await task.value
    #expect(events == (fails ? ["dismiss", "open", "error"] : ["dismiss", "open"]))
}

@MainActor @Test func slashOnlyFocusesAnUnfocusedSearchField() {
    _ = NSApplication.shared
    let panel = LauncherPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
    panel.contentView = panel.searchField
    #expect(!panel.focusSearchIfNeeded("/", modifiers: .command))
    #expect(!panel.focusSearchIfNeeded("?", modifiers: .shift))
    #expect(panel.focusSearchIfNeeded("/", modifiers: []))
    #expect(panel.searchField.currentEditor() != nil)
    #expect(!panel.focusSearchIfNeeded("/", modifiers: []))
}
