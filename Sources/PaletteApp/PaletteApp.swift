import SwiftUI

@main
struct PaletteApp: App {
    var body: some Scene {
        MenuBarExtra("Command Palette", systemImage: "command") {
            Button("Quit Command Palette") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}
