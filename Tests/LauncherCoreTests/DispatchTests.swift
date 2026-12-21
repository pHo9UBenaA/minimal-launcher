import Foundation
import Testing
import LauncherCore

@Test @MainActor func privateSearchNeverFallsBackToRegularSearch() async {
    let browser = Browser(id: "test", label: "Test", regular: { _ in Issue.record("Leaked private query") })
    await #expect(throws: DispatchFailure.unavailable) {
        try await browser.search("hello", privateMode: true)
    }
}

@Test @MainActor func dispatchUsesSelectedOpenerOnly() async throws {
    let url = URL(filePath: "/tmp/space & 日本語")
    var received: URL?
    let openers = [
        DirectoryOpener(id: "a", label: "A") { _ in Issue.record("Wrong target") },
        DirectoryOpener(id: "b", label: "B") { received = $0 },
    ]
    try await openDirectory(url, using: "b", in: openers)
    #expect(received == url)
    await #expect(throws: DispatchFailure.unavailable) {
        try await openDirectory(url, using: "missing", in: openers)
    }
}
