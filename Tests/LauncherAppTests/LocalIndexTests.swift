import Foundation
import LauncherCore
import Testing
@testable import LauncherApp

@MainActor
private func withIndex(_ run: @MainActor (LocalIndex, URL, UserDefaults) async throws -> Void) async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let root = FileManager.default.temporaryDirectory.appending(path: suite)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let index = LocalIndex(defaults: defaults, locations: AppLocations(watched: [root]))
    defer { index.applicationsEnabled = false }
    try await run(index, root, defaults)
}

@MainActor
private func waitUntil(_ description: String, _ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(8)
    while !ready() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(25))
    }
    try #require(ready(), "Timed out waiting for \(description)")
}

@MainActor @Test(arguments: ["", "Utilities"])
func filesystemChangesReachTheNextSearchWithoutMovingSelection(subfolder: String) async throws {
    try await withIndex { index, root, _ in
        let files = FileManager.default
        let folder = root.appending(path: subfolder)
        let original = folder.appending(path: "SampleTwo.app")
        let installed = folder.appending(path: "SampleOne.app")
        try files.createDirectory(at: original, withIntermediateDirectories: true)
        let model = LauncherModel(index: index)
        index.reloadApps()
        try await waitUntil("initial results") { !model.searching && model.results.contains { $0.title == "SampleTwo" } }
        #expect(index.applications.count == 1)
        model.query = "Sample"
        try await waitUntil("original selection") { !model.searching && model.current?.title == "SampleTwo" }

        try files.createDirectory(at: installed, withIntermediateDirectories: false)
        try await waitUntil("installation") { index.applications.count == 2 }
        #expect(!model.searching)
        #expect(model.current?.title == "SampleTwo")
        model.query = "SampleOne"
        try await waitUntil("new search") { !model.searching }
        guard case .application(let url) = model.current?.action else {
            Issue.record("The newly installed app was not selected")
            return
        }
        #expect(url.lastPathComponent == installed.lastPathComponent)

        try files.removeItem(at: installed)
        try await waitUntil("removal") { index.applications.count == 1 }
        model.query = "SampleOne"
        try await waitUntil("search after removal") { !model.searching }
        #expect(!model.results.contains { $0.title == "SampleOne" })
        #expect(index.applications.first?.title == "SampleTwo")
    }
}

@MainActor @Test func automaticUpdateOfAnEmptyIndexWaitsForTheNextQueryButManualRefreshDoesNot() async throws {
    try await withIndex { index, root, _ in
        let model = LauncherModel(index: index)
        index.reloadApps()
        try await waitUntil("initial empty index") { !model.searching && !model.results.isEmpty }
        model.query = "Sample"
        try await waitUntil("search before install") { !model.searching }
        try FileManager.default.createDirectory(at: root.appending(path: "Sample.app"), withIntermediateDirectories: false)
        try await waitUntil("first app") { index.applications.count == 1 }
        #expect(!model.searching)
        #expect(!model.results.contains { $0.title == "Sample" })
        index.reloadApps()
        try await waitUntil("manual refresh") { !model.searching && model.current?.title == "Sample" }
    }
}

@MainActor @Test func disablingAppsClearsResultsAndReenablingScansChangesMadeWhileOff() async throws {
    try await withIndex { index, root, defaults in
        let files = FileManager.default
        let app = root.appending(path: "Before.app")
        try files.createDirectory(at: app, withIntermediateDirectories: false)
        let model = LauncherModel(index: index)
        index.reloadApps()
        try await waitUntil("initial search") { model.results.contains { $0.title == "Before" } }
        index.reloadApps()
        index.applicationsEnabled = false
        try await waitUntil("disabled search") { !model.searching }
        #expect(index.applications.isEmpty)
        #expect(!model.results.contains { $0.title == "Before" })
        #expect(!index.isMonitoringApps)
        let restarted = LocalIndex(defaults: defaults, locations: AppLocations(watched: [root]))
        restarted.reloadApps()
        #expect(!restarted.applicationsEnabled)
        #expect(!restarted.isMonitoringApps)
        try files.moveItem(at: app, to: root.appending(path: "After.app"))
        index.applicationsEnabled = true
        try await waitUntil("re-enabled search") { model.results.contains { $0.title == "After" } }
        #expect(index.isMonitoringApps)
        #expect(defaults.bool(forKey: "apps"))
        #expect(index.applications.map(\.title) == ["After"])
    }
}

@MainActor @Test func scopedFolderChangesRemainSearchableAcrossRefreshAndRemoval() async throws {
    try await withIndex { index, root, defaults in
        let child = root.appending(path: "Child", directoryHint: .isDirectory)
        let nested = child.appending(path: "Added", directoryHint: .isDirectory)
        let files = FileManager.default
        try files.createDirectory(at: child, withIntermediateDirectories: true)
        let bookmarks = try [root, child].map {
            try $0.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
        }
        defaults.set(bookmarks, forKey: "roots")
        index.reloadFolders()
        defer { index.directoriesEnabled = false }
        try await waitUntil("folder restore") { !index.indexingFolders }
        #expect(index.warning == nil)
        #expect(index.roots.count == 2)
        #expect(index.folders.filter { $0.title == "Child" }.count == 1)
        try files.createDirectory(at: nested, withIntermediateDirectories: false)
        try await waitUntil("new folder") { !index.indexingFolders && index.folders.contains { $0.title == "Added" } }
        await #expect(throws: DispatchFailure.self) { try await index.openFolder(nested, using: "unregistered") }
        let parent = try #require(index.roots.first)
        index.remove(parent)
        try await waitUntil("parent removal") { !index.indexingFolders }
        #expect(index.folders.map(\.title) == ["Added", "Child"])
        #expect(index.roots.count == 1)
        try files.removeItem(at: nested)
        try await waitUntil("nested removal") { !index.folders.contains { $0.title == "Added" } }
    }
}

@MainActor @Test func disabledFolderSearchDefersBookmarkRecoveryUntilEnabled() async throws {
    try await withIndex { index, _, defaults in
        let invalid = [Data("not a bookmark".utf8)]
        defaults.set(invalid, forKey: "roots")
        index.directoriesEnabled = false
        index.reloadFolders()
        #expect(index.warning == nil)
        #expect(defaults.array(forKey: "roots") as? [Data] == invalid)
        index.directoriesEnabled = true
        try await waitUntil("unavailable bookmark") { index.warning != nil }
        #expect(index.roots.isEmpty)
        #expect(defaults.array(forKey: "roots") as? [Data] == invalid)
        index.reloadFolders()
        try await waitUntil("retry finished") { !index.indexingFolders }
        #expect(defaults.array(forKey: "roots") as? [Data] == invalid)
        index.forgetUnavailableFolders()
        #expect(defaults.array(forKey: "roots") as? [Data] == [])
    }
}
