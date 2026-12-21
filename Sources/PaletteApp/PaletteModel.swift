import AppKit
import Observation
import PaletteCore

@MainActor @Observable
final class PaletteModel {
    let index = LocalIndex()
    let history = ClipboardHistory()
    var browserID = UserDefaults.standard.string(forKey: "browser") ?? "com.google.Chrome" {
        didSet { UserDefaults.standard.set(browserID, forKey: "browser"); refresh() }
    }
    var browser: Browser? { browsers.first { $0.id == browserID } }
    var webEnabled = UserDefaults.standard.object(forKey: "web") as? Bool ?? true {
        didSet { UserDefaults.standard.set(webEnabled, forKey: "web"); refresh() }
    }
    var privateEnabled = UserDefaults.standard.bool(forKey: "privateSearch") {
        didSet { UserDefaults.standard.set(privateEnabled, forKey: "privateSearch"); refresh() }
    }
    var opener = UserDefaults.standard.string(forKey: "opener") ?? "finder" {
        didSet { UserDefaults.standard.set(opener, forKey: "opener") }
    }

    init() {
        history.changed = { [weak self] in self?.refresh() }
        history.configure()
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
        let input = query
        if history.visible {
            message = history.problem
            let entries = history.entries
            let task = Task.detached(priority: .userInitiated) {
                let clips = entries.map { Candidate($0.text, action: .copy($0.id)) }
                return search(clips, query: input, limit: clips.count)
            }
            searchTask = task
            Task {
                let matches = await task.value
                if !task.isCancelled { results = matches }
            }
            return
        }
        let settings = Candidate("Settings", action: .settings)
        let commands = history.enabled ? [Candidate("Clipboard History", action: .clipboard), settings] : [settings]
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
            if webEnabled, let browser, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                results.append(Candidate("Search Google for “\(input)”", action: .web(privateMode: false)))
                if privateEnabled && browser.supportsPrivateSearch {
                    results.append(Candidate("Search in Private Window", action: .web(privateMode: true)))
                }
            }
        }
    }

    func perform() {
        guard let current else { return }
        switch current.action {
        case .settings: showSettings()
        case .clipboard:
            history.show()
            query = ""
        case .copy(let id):
            if history.copy(id) { dismiss() } else { message = "Could not copy this entry." }
        case .application(let url) where index.applicationsEnabled:
            launch { try await NSWorkspace.shared.openApplication(at: url, configuration: .init()) }
        case .directory(let url) where index.directoriesEnabled:
            launch { try await self.index.openFolder(url, using: self.opener) }
        case .web(let isPrivate) where webEnabled:
            guard let browser, !isPrivate || privateEnabled else { return }
            let input = query
            launch { try await browser.search(input, privateMode: isPrivate) }
        default: break
        }
    }

    func back() {
        if history.visible {
            history.close()
            query = ""
        } else { dismiss() }
    }

    func deleteSelection() {
        if case .copy(let id) = current?.action { history.remove(id) }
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
