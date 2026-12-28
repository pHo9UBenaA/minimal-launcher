import AppKit
import Observation
import LauncherCore

struct AppLocations: Sendable {
    let watched: [URL]
    var includeSystem = false

    static let standard = AppLocations(
        watched: [URL(filePath: "/Applications")] + FileManager.default.urls(for: .applicationDirectory, in: .userDomainMask),
        includeSystem: true
    )
}

enum LocalScanner {
    static func applications(in locations: AppLocations) -> [Candidate] {
        let system = [URL(filePath: "/System/Applications"), URL(filePath: "/System/Library/CoreServices/Applications")]
        let roots = locations.includeSystem ? system + locations.watched : locations.watched
        var apps = roots.flatMap { scan($0, applications: true) }
        if locations.includeSystem {
            // Scanning all of CoreServices would expose internal agents alongside Finder.
            let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
            apps.append(application(finder, displayName: displayName(finder)))
        }
        return apps.sorted(by: alphabetical)
    }

    static func updating(_ previous: [Candidate], with changes: AppChanges, in locations: AppLocations) -> [Candidate] {
        guard case .paths(let paths) = changes else { return applications(in: locations) }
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

    struct FolderScan: Sendable {
        var items: [Candidate] = []
        var partial = false
    }

    static func directories(_ roots: [URL]) -> FolderScan {
        var scanResult = FolderScan()
        var seen = Set<String>()
        for root in roots.sorted(by: { $0.pathComponents.count < $1.pathComponents.count }) {
            if Task.isCancelled { return FolderScan() }
            if seen.contains(root.path) { continue }
            guard root.startAccessingSecurityScopedResource() else { scanResult.partial = true; continue }
            defer { root.stopAccessingSecurityScopedResource() }
            let children = scan(root, applications: false) { scanResult.partial = true }
            scanResult.items.append(Candidate(root.lastPathComponent, action: .directory(root)))
            seen.insert(root.path)
            for child in children {
                if case .directory(let url) = child.action, seen.insert(url.path).inserted { scanResult.items.append(child) }
            }
        }
        if !Task.isCancelled { scanResult.items.sort(by: alphabetical) }
        return scanResult
    }

    private static func alphabetical(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    static func scan(_ root: URL, applications: Bool, incomplete: @escaping () -> Void = {}) -> [Candidate] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in incomplete(); return true }) else { incomplete(); return [] }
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
    private let defaults: UserDefaults
    private let locations: AppLocations

    init(defaults: UserDefaults = .standard, locations: AppLocations = .standard) {
        self.defaults = defaults
        self.locations = locations
        applicationsEnabled = defaults.object(forKey: "apps") as? Bool ?? true
        directoriesEnabled = defaults.object(forKey: "directories") as? Bool ?? true
    }

    var applicationsEnabled: Bool {
        didSet { defaults.set(applicationsEnabled, forKey: "apps"); reloadApps() }
    }
    var directoriesEnabled: Bool {
        didSet { defaults.set(directoriesEnabled, forKey: "directories"); reloadFolders() }
    }
    private(set) var applications: [Candidate] = []
    private(set) var folders: [Candidate] = []
    private(set) var roots: [URL] = []
    var warning: String?
    var changed: () -> Void = {}
    var isMonitoringApps: Bool { monitor != nil }
    @ObservationIgnored private var monitor: ApplicationMonitor?
    @ObservationIgnored private var appTask: Task<[Candidate], Never>?
    @ObservationIgnored private var refreshAfterScan = false
    private(set) var indexingFolders = false
    private(set) var indexingApps = false
    private(set) var unavailable: [Data] = []
    private(set) var folderMonitor: ApplicationMonitor?
    @ObservationIgnored private var folderTask: Task<Void, Never>?
    @ObservationIgnored private var scanAgain = false
    private var bookmarks: [Data] = []

    private struct Restored: Sendable {
        var roots: [URL] = []
        var bookmarks: [Data] = []
        var unavailable: [Data] = []
    }

    @concurrent private static func restoreFolders(_ saved: [Data]) async -> Restored {
        var restored = Restored()
        for data in saved {
            if Task.isCancelled { break }
            do {
                var stale = false
                let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                  bookmarkDataIsStale: &stale)
                guard url.startAccessingSecurityScopedResource() else { throw DispatchFailure.unavailable }
                defer { url.stopAccessingSecurityScopedResource() }
                let renewed = stale ? try bookmark(url) : data
                if !restored.roots.contains(url) {
                    restored.bookmarks.append(renewed)
                    restored.roots.append(url)
                }
            } catch { restored.unavailable.append(data) }
        }
        return restored
    }

    func forgetUnavailableFolders() {
        guard !indexingFolders else { return }
        defaults.set(bookmarks, forKey: "roots")
        reloadFolders()
    }

    func addFolder() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        defer { url.stopAccessingSecurityScopedResource() }
        guard !indexingFolders, !roots.contains(url) else { return }
        do {
            let data = try Self.bookmark(url)
            defaults.set(bookmarks + unavailable + [data], forKey: "roots")
            warning = nil
            reloadFolders()
        } catch { warning = "Cannot save access to this folder." }
    }

    func remove(_ root: URL) {
        guard !indexingFolders, let index = roots.firstIndex(of: root) else { return }
        roots.remove(at: index)
        bookmarks.remove(at: index)
        defaults.set(bookmarks + unavailable, forKey: "roots")
        folders = []
        changed()
        reloadFolders()
    }

    nonisolated private static func bookmark(_ url: URL) throws -> Data {
        try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess])
    }

    func reloadApps() {
        guard applicationsEnabled else {
            monitor?.stop()
            monitor = nil
            appTask?.cancel()
            appTask = nil
            refreshAfterScan = false
            indexingApps = false
            applications = []
            changed()
            return
        }
        if !isMonitoringApps {
            monitor = ApplicationMonitor(roots: locations.watched) { [weak self] changes in
                self?.scanApps(changes)
            }
        }
        // An automatic update may supersede an explicit reload before it finishes.
        refreshAfterScan = true
        scanApps(.full)
    }

    private func scanApps(_ changes: AppChanges) {
        indexingApps = true
        // A superseded task may contain changes not yet present in the snapshot.
        let update = appTask == nil ? changes : .full
        appTask?.cancel()
        let task = Task.detached(priority: .utility) { [applications, locations] in
            LocalScanner.updating(applications, with: update, in: locations)
        }
        appTask = task
        Task {
            let items = await task.value
            guard appTask == task, applicationsEnabled else { return }
            appTask = nil
            indexingApps = false
            applications = items
            // A background update must not move the selection under a pending Return.
            if refreshAfterScan {
                refreshAfterScan = false
                changed()
            }
        }
    }

    func reloadFolders() {
        folderTask?.cancel()
        folderMonitor?.stop()
        folderMonitor = nil
        scanAgain = false
        indexingFolders = directoriesEnabled
        guard directoriesEnabled else {
            folders = []
            changed()
            return
        }
        let saved = defaults.array(forKey: "roots") as? [Data] ?? []
        folderTask = Task { [self] in
            let restored = await Self.restoreFolders(saved)
            guard !Task.isCancelled else { return }
            roots = restored.roots
            bookmarks = restored.bookmarks
            unavailable = restored.unavailable
            defaults.set(bookmarks + unavailable, forKey: "roots")
            if !roots.isEmpty {
                folderMonitor = ApplicationMonitor(roots: roots, scoped: true) { [weak self] _ in
                    self?.foldersChanged()
                }
            }
            await scanFolders()
        }
    }

    private func foldersChanged() {
        guard directoriesEnabled else { return }
        if indexingFolders { scanAgain = true; return }
        indexingFolders = true
        folderTask = Task { await scanFolders() }
    }

    private func scanFolders() async {
        repeat {
            scanAgain = false
            let scan = Task.detached(priority: .utility) { [roots] in LocalScanner.directories(roots) }
            let result = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
            guard !Task.isCancelled else { return }
            folders = result.items
            if !unavailable.isEmpty { warning = "Some folders are unavailable. Reconnect them and refresh the index." }
            else if result.partial { warning = "Some folders could not be read." }
            else if !roots.isEmpty && folderMonitor == nil { warning = "Folder monitoring unavailable. Refresh manually." }
            else { warning = nil }
            changed()
        } while scanAgain
        indexingFolders = false
        folderTask = nil
    }
}
