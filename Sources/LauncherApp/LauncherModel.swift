import AppKit
import Observation
import LauncherCore

@MainActor @Observable
final class LauncherModel {
    let index: LocalIndex
    let history = ClipboardHistory()
    private let appHistory = AppLaunchHistory()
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

    init(index: LocalIndex = LocalIndex()) {
        self.index = index
        index.changed = { [weak self] in self?.refresh() }
    }

    func start() {
        history.changed = { [weak self] in self?.refresh() }
        history.configure()
        index.reloadApps()
        index.reloadFolders()
    }

    var query = "" { didSet { refresh(debounce: !query.isEmpty) } }
    private static let searchDelay: Duration = .milliseconds(100)
    var results: [Candidate] = []
    var selection = 0
    var actionsVisible = false
    private var revision = 0
    private var submitWhenReady = false
    var searching = false
    var message: String?
    var shortcut = Shortcut(savedValue: UserDefaults.standard.string(forKey: "shortcut"))
    var shortcutActive = false
    var showSettings: () -> Void = {}
    var dismiss: () -> Void = {}
    var showLaunchError: () -> Void = {}
    var changeShortcut: (Shortcut) -> Void = { _ in }
    @ObservationIgnored private var searchTask: Task<[Candidate], Never>?

    var current: Candidate? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    func move(_ step: Int) {
        guard !searching, !results.isEmpty else { return }
        selection = (selection + step + results.count) % results.count
    }

    private var scope: SearchScope {
        if history.visible { return .history(history.candidates) }
        let settings = Candidate("Settings", action: .settings)
        let commands = history.enabled ? [Candidate("Clipboard History", action: .clipboard), settings] : [settings]
        var web = WebMode.off
        if webEnabled, let browser {
            web = privateEnabled && browser.supportsPrivateSearch ? .privateAvailable : .regular
        }
        return .launcher(commands: commands, applications: index.applications, folders: index.folders, web: web)
    }

    func refresh(debounce: Bool = false) {
        searchTask?.cancel()
        revision += 1
        let request = revision
        submitWhenReady = false
        actionsVisible = false
        message = history.visible ? history.problem : nil
        if !debounce {
            selection = 0
            results = []
        }
        searching = true
        let lastLaunch = appHistory.lastLaunch
        let task = Task.detached(priority: .userInitiated) { [scope, query, delay = Self.searchDelay] in
            if debounce { try? await Task.sleep(for: delay) }
            return Task.isCancelled ? [] : scope.matches(query, lastLaunch: lastLaunch)
        }
        searchTask = task
        Task {
            let matches = await task.value
            guard request == revision else { return }
            selection = 0
            results = matches
            searching = false
            searchTask = nil
            if submitWhenReady { perform() }
        }
    }

    func perform() {
        actionsVisible = false
        if searching { submitWhenReady = true; return }
        guard let current else { return }
        switch current.action {
        case .settings: showSettings()
        case .clipboard:
            history.show()
            query = ""
        case .copy(let id):
            if history.copy(id) { dismiss() } else { message = "Could not copy this entry." }
        case .application(let url) where index.applicationsEnabled:
            guard let id = current.appID else { return }
            launch { [appHistory] in
                try await appHistory.launch(id) {
                    try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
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
        if actionsVisible { actionsVisible = false; return }
        if history.visible {
            history.close()
            query = ""
        } else { dismiss() }
    }

    func deleteSelection() {
        guard !searching, case .copy(let id) = current?.action else { return }
        history.remove(id)
    }

    @discardableResult
    func launch(_ operation: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        dismiss()
        return Task {
            do {
                try await operation()
            } catch {
                showLaunchError()
            }
        }
    }
}
