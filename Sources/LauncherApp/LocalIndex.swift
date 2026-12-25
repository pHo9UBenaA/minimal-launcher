import AppKit
import Observation
import LauncherCore

enum LocalScanner {
    static let writableAppRoots = [URL(filePath: "/Applications")] +
        FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask)

    static func applications() -> [Candidate] {
        let roots = [URL(filePath: "/System/Applications"),
                     URL(filePath: "/System/Library/CoreServices/Applications")] + writableAppRoots
        var apps = roots.flatMap { scan($0, applications: true) }
        // Scanning all of CoreServices would expose internal agents alongside Finder.
        let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
        apps.append(application(finder, displayName: displayName(finder)))
        return apps.sorted(by: alphabetical)
    }

    static func updating(_ previous: [Candidate], with changes: AppChanges) -> [Candidate] {
        guard case .paths(let paths) = changes else { return applications() }
        let changedPaths = Set(paths.map(\.path))
        var apps = previous.filter { item in
            guard case .application(let url) = item.action else { return true }
            return !changedPaths.contains(url.path)
        }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isHiddenKey]
        for var url in paths {
            url.removeAllCachedResourceValues()
            guard let values = try? url.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink == false, values.isHidden == false else { continue }
            apps.append(application(url, displayName: displayName(url)))
        }
        return apps.sorted(by: alphabetical)
    }

    private static func displayName(_ url: URL) -> String {
        // FileManager can return the English filename even when Spotlight shows a localized name.
        if let item = MDItemCreateWithURL(nil, url as CFURL),
           let name = MDItemCopyAttribute(item, kMDItemDisplayName) as? String {
            return name
        }
        return FileManager.default.displayName(atPath: url.path)
    }

    static func application(_ url: URL, displayName: String) -> Candidate {
        let title = url.deletingPathExtension().lastPathComponent
        let info = Bundle(url: url)?.infoDictionary
        let names = [displayName.hasSuffix(".app") ? String(displayName.dropLast(4)) : displayName,
                     info?["CFBundleName"] as? String, info?["CFBundleDisplayName"] as? String]
        return Candidate(title, action: .application(url), aliases: names.compactMap { $0 },
                         appID: info?["CFBundleIdentifier"] as? String)
    }

    static func directories(_ roots: [URL]) -> [Candidate] {
        var seen = Set<Action>()
        return roots.flatMap { root -> [Candidate] in
            guard !Task.isCancelled, root.startAccessingSecurityScopedResource() else { return [] }
            defer { root.stopAccessingSecurityScopedResource() }
            return [Candidate(root.lastPathComponent, action: .directory(root))] + scan(root, applications: false)
        }.filter { seen.insert($0.action).inserted }.sorted(by: alphabetical)
    }

    private static func alphabetical(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    static func scan(_ root: URL, applications: Bool) -> [Candidate] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var items: [Candidate] = []
        for case let url as URL in files {
            if Task.isCancelled { return [] }
            guard let values = try? url.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink == false else { continue }
            if applications {
                if url.pathExtension == "app" {
                    items.append(application(url, displayName: displayName(url)))
                }
            } else if values.isPackage != true {
                items.append(Candidate(url.lastPathComponent, action: .directory(url)))
            }
        }
        return items
    }
}

@MainActor @Observable
final class LocalIndex {
    private let defaults = UserDefaults.standard
    var applicationsEnabled = UserDefaults.standard.object(forKey: "apps") as? Bool ?? true {
        didSet { defaults.set(applicationsEnabled, forKey: "apps"); reloadApps() }
    }
    var directoriesEnabled = UserDefaults.standard.object(forKey: "directories") as? Bool ?? true {
        didSet { defaults.set(directoriesEnabled, forKey: "directories"); reloadFolders() }
    }
    private(set) var applications: [Candidate] = []
    private(set) var folders: [Candidate] = []
    private(set) var roots: [URL] = []
    var warning: String?
    var changed: () -> Void = {}
    @ObservationIgnored private var monitor: ApplicationMonitor?
    @ObservationIgnored private var appTask: Task<[Candidate], Never>?
    @ObservationIgnored private var folderTask: Task<[Candidate], Never>?
    private var bookmarks: [Data] = []

    private var restored = false

    private func restoreFolders() {
        restored = true
        for data in defaults.array(forKey: "roots") as? [Data] ?? [] {
            do {
                var stale = false
                let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  bookmarkDataIsStale: &stale)
                guard url.startAccessingSecurityScopedResource() else { throw DispatchFailure.unavailable }
                defer { url.stopAccessingSecurityScopedResource() }
                bookmarks.append(stale ? try bookmark(url) : data)
                roots.append(url)
            } catch { warning = "Folder access expired. Select the missing folder again." }
        }
        defaults.set(bookmarks, forKey: "roots")
    }

    func addFolder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard !roots.contains(url) else { return }
        do {
            let data = try bookmark(url)
            var stale = false
            let scoped = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                 bookmarkDataIsStale: &stale)
            bookmarks.append(data)
            roots.append(scoped)
            defaults.set(bookmarks, forKey: "roots")
            warning = nil
            reloadFolders()
        } catch { warning = "Cannot save access to this folder." }
    }

    func remove(_ root: URL) {
        guard let index = roots.firstIndex(of: root) else { return }
        roots.remove(at: index)
        bookmarks.remove(at: index)
        defaults.set(bookmarks, forKey: "roots")
        reloadFolders()
    }

    private func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    func reloadApps() {
        guard applicationsEnabled else {
            monitor?.stop()
            monitor = nil
            appTask?.cancel()
            appTask = nil
            applications = []
            changed()
            return
        }
        if monitor == nil {
            monitor = ApplicationMonitor(roots: LocalScanner.writableAppRoots) { [weak self] changes in
                self?.scanApps(changes)
            }
        }
        scanApps()
    }

    private func scanApps(_ changes: AppChanges? = nil) {
        // A superseded task may contain changes not yet present in the snapshot.
        let update = appTask == nil ? changes ?? .full : .full
        appTask?.cancel()
        let task = Task.detached(priority: .utility) { [applications] in
            LocalScanner.updating(applications, with: update)
        }
        appTask = task
        Task {
            let items = await task.value
            guard appTask == task, applicationsEnabled else { return }
            appTask = nil
            let firstScan = applications.isEmpty
            applications = items
            // A background update must not move the selection under a pending Return.
            // Opening the palette or typing the next query reads the new snapshot.
            if changes == nil || firstScan { changed() }
        }
    }

    func reloadFolders() {
        folderTask?.cancel()
        folderTask = nil
        folders = []
        changed()
        guard directoriesEnabled else { return }
        if !restored { restoreFolders() }
        let task = Task.detached(priority: .utility) { [roots] in LocalScanner.directories(roots) }
        folderTask = task
        Task {
            let items = await task.value
            guard folderTask == task, directoriesEnabled else { return }
            folderTask = nil
            folders = items
            changed()
        }
    }
}
