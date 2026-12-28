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

func validatedDirectory(_ candidate: URL, in root: URL) throws -> URL {
    var url = candidate
    url.removeAllCachedResourceValues()
    let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink == false,
          url.resolvingSymlinksInPath().pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents) else {
        throw DispatchFailure.unavailable
    }
    return url
}

extension LocalIndex {
    func openFolder(_ url: URL, using id: String) async throws {
        guard directoriesEnabled, let root = roots.first(where: {
            url.pathComponents.starts(with: $0.pathComponents)
        }), root.startAccessingSecurityScopedResource() else { throw DispatchFailure.unavailable }
        defer { root.stopAccessingSecurityScopedResource() }
        let folder = try validatedDirectory(url, in: root)
        try await openDirectory(folder, using: id, in: directoryOpeners)
    }
}
