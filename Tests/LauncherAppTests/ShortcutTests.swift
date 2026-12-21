import Carbon.HIToolbox
import Testing
@testable import LauncherApp

@Test func missingOrUnknownShortcutUsesCommandSpace() {
    #expect(Shortcut(savedValue: nil) == .command)
    #expect(Shortcut.command.modifiers == UInt32(cmdKey))
    #expect(Shortcut(savedValue: "") == .command)
    for shortcut in Shortcut.allCases {
        for byte in UInt8.min...UInt8.max {
            let corrupted = shortcut.rawValue + String(UnicodeScalar(byte))
            #expect(Shortcut(savedValue: corrupted) == .command)
        }
    }
}

@Test(arguments: Shortcut.allCases)
func savedShortcutTakesPrecedence(_ shortcut: Shortcut) {
    #expect(Shortcut(savedValue: shortcut.rawValue) == shortcut)
}
