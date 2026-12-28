import Foundation
import Testing
@testable import LauncherApp

@Test func refreshedFolderValidationRejectsReplacedDirectories() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
    let child = root.appending(path: "folder")
    try manager.createDirectory(at: child, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root) }
    #expect(try validatedDirectory(child, in: root).path == child.path)
    try manager.removeItem(at: child)
    try manager.createSymbolicLink(at: child, withDestinationURL: root.deletingLastPathComponent())
    #expect(throws: (any Error).self) { try validatedDirectory(child, in: root) }
}

@Test func directoryScanSkipsHiddenItemsPackagesFilesAndSymlinks() throws {
    let manager = FileManager.default
    let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? manager.removeItem(at: root) }
    for path in ["Projects/開発", ".hidden/ignore", "Tool.app/Contents"] {
        try manager.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
    }
    try Data().write(to: root.appending(path: "note.txt"))
    try manager.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: root.appending(path: "Projects"))
    let folders = LocalScanner.scan(root, applications: false)
    #expect(folders.map(\.title).sorted() == ["Projects", "開発"])
    let apps = LocalScanner.scan(root, applications: true)
    #expect(apps.map(\.title) == ["Tool"])
}
