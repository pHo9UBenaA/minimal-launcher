import AppKit
import Observation
import PaletteCore

@MainActor @Observable
final class PaletteModel {
    let index = LocalIndex()
    var opener = UserDefaults.standard.string(forKey: "opener") ?? "finder" {
        didSet { UserDefaults.standard.set(opener, forKey: "opener") }
    }

    init() {
        index.changed = { [weak self] in self?.refresh() }
        index.reloadApps()
        index.reloadFolders()
    }

    var query = "" { didSet { refresh() } }
    var results: [Candidate] = []
    var selection = 0
    var message: String?
    var shortcut = Shortcut(rawValue: UserDefaults.standard.string(forKey: "shortcut") ?? "") ?? .option
    var shortcutActive = false
    var showSettings: () -> Void = {}
    var dismiss: () -> Void = {}
    var changeShortcut: (Shortcut) -> Void = { _ in }
    @ObservationIgnored private var searchTask: Task<[Candidate], Never>?

    var current: Candidate? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    func move(_ step: Int) {
        guard !results.isEmpty else { return }
        selection = (selection + step + results.count) % results.count
    }

    func refresh() {
        searchTask?.cancel()
        message = nil
        selection = 0
        results = []
        let commands = [Candidate("Settings", action: .settings)]
        let input = query
        let apps = index.applications
        let folders = index.folders
        let task = Task.detached(priority: .userInitiated) {
            let local = search(apps, query: input) + search(folders, query: input)
            return search(commands + local, query: input)
        }
        searchTask = task
        Task {
            let matches = await task.value
            guard !task.isCancelled else { return }
            results = matches
        }
    }

    func perform() {
        guard let current else { return }
        switch current.action {
        case .settings: showSettings()
        case .application(let url) where index.applicationsEnabled:
            launch { try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
        case .directory(let url) where index.directoriesEnabled:
            launch { try await self.index.openFolder(url, using: self.opener) }
        default: break
        }
    }

    func launch(_ operation: @escaping @MainActor () async throws -> Void) {
        Task {
            do {
                try await operation()
                dismiss()
            } catch {
                message = "Could not open. Check the app and permissions in Settings."
            }
        }
    }
}
