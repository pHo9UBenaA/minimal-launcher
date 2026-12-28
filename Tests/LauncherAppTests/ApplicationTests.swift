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

@MainActor @Test func clearingOrDisablingRankingNeverPreventsLaunchingOrRepopulatesHistory() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = AppLaunchHistory(defaults: defaults)
    await history.launch("one") {}
    await history.launch("two") { history.clear() }
    history.enabled = false
    var opened = false
    await history.launch("three") { opened = true }
    let restored = AppLaunchHistory(defaults: defaults)
    #expect(opened)
    #expect(!restored.enabled)
    #expect(restored.lastLaunch.isEmpty)
}

@Test func onlyVisibleAppDirectoriesEnterTheIndex() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let app = root.appending(path: "Tools/Editor.app")
    try files.createDirectory(at: app, withIntermediateDirectories: true)
    try files.createDirectory(at: root.appending(path: ".Hidden.app"), withIntermediateDirectories: false)
    try files.createSymbolicLink(at: root.appending(path: "Link.app"), withDestinationURL: app)
    try Data().write(to: root.appending(path: "File.app"))
    #expect(LocalScanner.scan(root, applications: true).map(\.title) == ["Editor"])
}

@Test func systemApplicationsAreSearchable() {
    let apps = LocalScanner.applications(in: AppLocations(watched: [], includeSystem: true))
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
