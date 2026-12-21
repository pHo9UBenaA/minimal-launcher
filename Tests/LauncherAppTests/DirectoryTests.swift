import Foundation
import Testing
@testable import LauncherApp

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
