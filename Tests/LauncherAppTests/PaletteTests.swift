import AppKit
import Testing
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
