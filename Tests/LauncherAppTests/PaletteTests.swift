import AppKit
import Testing
@testable import LauncherApp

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
