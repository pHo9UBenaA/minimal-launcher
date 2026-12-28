import Carbon.HIToolbox
import Testing
@testable import LauncherApp

@MainActor @Test func replacementReservesBeforeReleasingAndCleansUpOnShutdown() {
    var released: [Shortcut] = []
    var requested: [Shortcut] = []
    var key: HotKey? = HotKey { shortcut in
        requested.append(shortcut)
        if shortcut == .command { return nil }
        return { released.append(shortcut) }
    }
    #expect(key?.register(.option) == true)
    #expect(key?.register(.option) == true)
    #expect(key?.register(.command) == false)
    #expect(released.isEmpty)
    #expect(key?.register(.controlOption) == true)
    #expect(requested == [.option, .command, .controlOption])
    #expect(released == [.option])
    key = nil
    #expect(released == [.option, .controlOption])
}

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
