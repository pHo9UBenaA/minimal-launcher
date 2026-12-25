import CoreServices
import Foundation
import Testing
@testable import LauncherApp

@Test func droppedEventsOverrideThePathFilter() {
    let root = URL(filePath: "/Applications")
    var changes = AppChanges.paths([])
    let path = "/Applications/Example.app/Contents"
    let directory = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)
    changes.record(path, flags: directory, roots: [root])
    #expect(changes == .paths([]))
    changes.record(path, flags: FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs), roots: [root])
    #expect(changes == .full)
}

@Test func duplicateEventsCoalesceAndFolderChangesRequireAFullScan() {
    let root = URL(filePath: "/Applications")
    let app = root.appending(path: "Example.app", directoryHint: .isDirectory)
    let directory = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)
    for count in 1...64 {
        var changes = AppChanges.paths([])
        for _ in 0..<count { changes.record(app.path, flags: directory, roots: [root]) }
        #expect(changes == .paths([app]))
        changes.record("/Applications/Utilities", flags: directory, roots: [root])
        changes.record(app.path, flags: directory, roots: [root])
        #expect(changes == .full)
    }
}

@Test func incrementalUpdatesMatchFullScansAfterInstallsMovesAndRemovals() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    try files.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }
    let apps = ["Editor", "Notes", "試験", ".Hidden", "A B"].map {
        root.appending(path: "\($0).app", directoryHint: .isDirectory)
    }
    var snapshot = LocalScanner.scan(root, applications: true)
    for index in 0..<60 {
        let app = apps.randomElement()!
        let moved = apps.randomElement()!
        var changed: Set<URL> = [app]
        if !files.fileExists(atPath: app.path) {
            try files.createDirectory(at: app, withIntermediateDirectories: false)
        } else if index.isMultiple(of: 2), !files.fileExists(atPath: moved.path) {
            try files.moveItem(at: app, to: moved)
            changed.insert(moved)
        } else {
            try files.removeItem(at: app)
        }
        snapshot = LocalScanner.updating(snapshot, with: .paths(changed), in: AppLocations(watched: [root]))
        let expected = LocalScanner.scan(root, applications: true).map(\.title).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }
        #expect(snapshot.map(\.title) == expected)
    }
}

@MainActor @Test func nestedInstallsAndRemovalsNotifyTheIndex() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    let folder = root.appending(path: "Utilities")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: root) }

    let app = folder.appending(path: "Sample.app")
    var snapshot: [String]?
    let monitor = try #require(ApplicationMonitor(roots: [root]) { changes in
        #expect(changes == .full)
        snapshot = LocalScanner.scan(root, applications: true).map(\.title)
    })
    defer { monitor.stop() }

    for installed in [true, false] {
        snapshot = nil
        if installed {
            try files.createDirectory(at: app, withIntermediateDirectories: false)
        } else {
            try files.removeItem(at: app)
        }
        let expected = installed ? ["Sample"] : []
        let deadline = ContinuousClock.now + .seconds(6)
        while snapshot != expected && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(snapshot == expected)
    }
}
