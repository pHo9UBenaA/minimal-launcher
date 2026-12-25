import Foundation
import LauncherCore
import Testing
@testable import LauncherApp

@MainActor @Test func onlySuccessfulLaunchesReplaceTheStoredTimestamp() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = AppLaunchHistory(defaults: defaults)
    let first = Date(timeIntervalSince1970: 1)
    let next = Date(timeIntervalSince1970: 2)
    await history.launch("editor", at: first) {}
    await #expect(throws: CocoaError.self) {
        try await history.launch("editor", at: next) { throw CocoaError(.fileNoSuchFile) }
    }
    #expect(history.lastLaunch == ["editor": first])
    await history.launch("editor", at: first) {
        await history.launch("editor", at: next) {}
    }
    #expect(AppLaunchHistory(defaults: defaults).lastLaunch == ["editor": next])
}

@Test func systemApplicationsAreSearchable() {
    let apps = LocalScanner.applications()
    for (query, path) in [("finder", "/System/Library/CoreServices/Finder.app"),
                          ("system", "/System/Applications/System Settings.app"),
                          ("keychain", "/System/Library/CoreServices/Applications/Keychain Access.app")] {
        let paths = search(apps, query: query).compactMap { candidate -> String? in
            guard case .application(let url) = candidate.action else { return nil }
            return url.path
        }
        #expect(paths.filter { $0 == path }.count == 1, "Query: \(query), paths: \(paths)")
    }
}

@Test func localizedNameAndBundleFilenameFindTheSameApplication() {
    let url = URL(filePath: "/System/Applications/System Settings.app")
    let item = LocalScanner.application(url, displayName: "システム設定.app")
    #expect(item.appID == Bundle(url: url)?.bundleIdentifier)
    for query in ["system", "システム", "システム設定"] {
        #expect(search([item], query: query).map(\.action) == [.application(url)])
    }
}
