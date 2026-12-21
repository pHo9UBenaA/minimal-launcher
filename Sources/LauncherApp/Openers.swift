import AppKit
import LauncherCore

let directoryOpeners = [
    DirectoryOpener(id: "finder", label: "Finder") { url in
        try await open(url, with: "com.apple.finder")
    },
    DirectoryOpener(id: "zed", label: "Zed") { url in
        try await open(url, with: "dev.zed.Zed")
    },
]

@MainActor
func open(_ url: URL, with bundleID: String) async throws {
    let workspace = NSWorkspace.shared
    guard let app = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
        throw DispatchFailure.unavailable
    }
    try await workspace.open([url], withApplicationAt: app, configuration: .init())
}

extension LocalIndex {
    func openFolder(_ url: URL, using id: String) async throws {
        guard directoriesEnabled, let root = roots.first(where: {
            url.pathComponents.starts(with: $0.pathComponents)
        }), root.startAccessingSecurityScopedResource() else { throw DispatchFailure.unavailable }
        defer { root.stopAccessingSecurityScopedResource() }
        guard url.resolvingSymlinksInPath().pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents),
              try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw DispatchFailure.unavailable
        }
        try await openDirectory(url, using: id, in: directoryOpeners)
    }
}
