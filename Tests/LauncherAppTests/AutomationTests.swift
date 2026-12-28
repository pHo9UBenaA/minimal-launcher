import AppKit
import LauncherCore
import Testing
@testable import LauncherApp

@MainActor @Test func privateAdapterPassesURLAsDataAndSurfacesScriptErrors() throws {
    let script = try #require(NSAppleScript(source: "on navigate(targetURL)\nreturn targetURL\nend navigate"))
    let url = try #require(googleSearchURL(for: "\"& + 日本語"))
    let reply = try navigate(url, using: script)
    #expect(reply.stringValue == url.absoluteString)
    let failing = try #require(NSAppleScript(source: "on navigate(targetURL)\nerror \"Unavailable\"\nend navigate"))
    #expect(throws: DispatchFailure.self) { try navigate(url, using: failing) }
}

@MainActor @Test func unavailableBundleCannotOpenAnUnrelatedTarget() async {
    await #expect(throws: DispatchFailure.self) {
        try await open(URL.temporaryDirectory, with: "invalid.launcher.test.\(UUID().uuidString)")
    }
}
