import AppKit
import Observation
import OSLog
import LauncherCore

// Points of Interest intentionally carry no user input, result names or paths.
let interactions = OSSignposter(subsystem: "io.github.pho9ubenaa.minimal-launcher", category: .pointsOfInterest)

@MainActor @Observable
final class LauncherModel {
    let index: LocalIndex
    let history: ClipboardHistory
    let appHistory: AppLaunchHistory
    private let defaults: UserDefaults
    let availableBrowsers: [Browser]
    private let installed: (String) -> Bool
    private(set) var missingBrowsers = Set<String>()
    private(set) var missingOpeners = Set<String>()
    var browserID: String {
        didSet { defaults.set(browserID, forKey: "browser"); refresh() }
    }
    var browser: Browser? {
        guard !missingBrowsers.contains(browserID) else { return nil }
        return availableBrowsers.first { $0.id == browserID }
    }
    var webEnabled: Bool {
        didSet { defaults.set(webEnabled, forKey: "web"); refresh() }
    }
    var privateEnabled: Bool {
        didSet { defaults.set(privateEnabled, forKey: "privateSearch"); refresh() }
    }
    var opener: String {
        didSet { defaults.set(opener, forKey: "opener") }
    }

    init(index: LocalIndex = LocalIndex(), history: ClipboardHistory = ClipboardHistory(),
         defaults: UserDefaults = .standard, availableBrowsers: [Browser] = browsers,
         installed: @escaping (String) -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }) {
        self.index = index
        self.history = history
        self.defaults = defaults
        self.availableBrowsers = availableBrowsers
        self.installed = installed
        appHistory = AppLaunchHistory(defaults: defaults)
        browserID = defaults.string(forKey: "browser") ?? "com.google.Chrome"
        webEnabled = defaults.object(forKey: "web") as? Bool ?? true
        privateEnabled = defaults.bool(forKey: "privateSearch")
        opener = defaults.string(forKey: "opener") ?? "finder"
        shortcut = Shortcut(savedValue: defaults.string(forKey: "shortcut"))
        history.changed = { [weak self] change in
            guard let self else { return }
            switch change {
            case .scopeClosed: self.query = ""
            case .readFailed:
                self.results = []
                self.refresh(newInput: true)
            case .contents: self.refresh()
            }
        }
        index.changed = { [weak self] in
            guard let self, !self.history.visible else { return }
            self.refresh()
        }
    }

    func refreshTargets() {
        missingOpeners = Set(directoryApplications.filter { !installed($0.bundleID) }.map(\.id))
        let missing = Set(availableBrowsers.filter { !installed($0.id) }.map(\.id))
        guard missing != missingBrowsers else { return }
        missingBrowsers = missing
        if !history.visible { refresh() }
    }

    func start() {
        refreshTargets()
        history.configure()
        index.reloadApps()
        index.reloadFolders()
    }

    var query = "" {
        didSet {
            if !hidden { interactions.emitEvent("Query changed") }
            if !query.isEmpty { history.requestAll() }
            refresh(newInput: true)
        }
    }
    private var hidden = false
    private var pendingMoves: [Int] = []
    private var pendingTarget: Action?

    func resetPanel(hidden: Bool) {
        self.hidden = hidden
        history.close()
        query = ""
    }
    var results: [Candidate] = []
    var selection = 0
    enum MenuAction { case primary, delete, settings }
    var menuActions: [MenuAction] {
        guard !searching, let current else { return [.settings] }
        if case .copy = current.action { return [.primary, .delete, .settings] }
        return [.primary, .settings]
    }
    private(set) var menuSelection = MenuAction.primary
    var actionsVisible = false {
        didSet { menuSelection = menuActions.first ?? .settings }
    }
    private(set) var revision = 0
    private var submitWhenReady = false
    var searching = false
    var message: String?
    var shortcut: Shortcut {
        didSet { defaults.set(shortcut.rawValue, forKey: "shortcut") }
    }
    var shortcutActive = false
    var shortcutConflict: Shortcut?
    var showSettings: () -> Void = {}
    var dismiss: () -> Void = {}
    var showLaunchError: (String) -> Void = { _ in }
    var changeShortcut: (Shortcut) -> Void = { _ in }
    @ObservationIgnored private var searchTask: Task<[Candidate], Never>?

    var current: Candidate? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    func move(_ step: Int) {
        interactions.emitEvent("Navigation")
        if actionsVisible {
            let actions = menuActions
            let start = actions.firstIndex(of: menuSelection) ?? 0
            menuSelection = actions[(start + step + actions.count) % actions.count]
            return
        }
        if searching {
            if !submitWhenReady { pendingMoves.append(step) }
            return
        }
        guard !results.isEmpty else { return }
        if history.visible && !results.indices.contains(selection + step) {
            history.requestAll()
            if history.waitingForRows {
                refresh()
                pendingMoves.append(step)
                return
            }
        }
        if selection < 0 { selection = step > 0 ? 0 : results.count - 1 }
        else { selection = (selection + step + results.count) % results.count }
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

    func refresh(newInput: Bool = false) {
        searchTask?.cancel()
        revision += 1
        let request = revision
        if newInput {
            pendingMoves = []
            pendingTarget = nil
            submitWhenReady = false
            actionsVisible = false
        } else if !searching {
            pendingTarget = current?.action
        }
        message = history.visible ? history.problem : nil
        if hidden || (newInput && query.isEmpty) {
            selection = -1
            results = []
        }
        if hidden {
            searchTask = nil
            searching = false
            return
        }
        searching = true
        if history.visible && history.waitingForRows {
            if history.candidates.isEmpty { results = [] }
            searchTask = nil
            return
        }
        let lastLaunch = appHistory.enabled ? appHistory.lastLaunch : [:]
        let task = Task.detached(priority: .userInitiated) { [scope, query] in
            return Task.isCancelled ? [] : scope.matches(query, lastLaunch: lastLaunch)
        }
        searchTask = task
        Task {
            let matches = await task.value
            guard request == revision else { return }
            applyResults(matches, preserving: pendingTarget)
        }
    }

    func applyResults(_ matches: [Candidate], preserving target: Action?) {
        interactions.emitEvent("Results committed")
        results = matches
        if let target {
            selection = matches.firstIndex { $0.action == target } ?? -1
        } else {
            // Return alone must never send a local query to a browser.
            selection = matches.firstIndex { if case .web = $0.action { false } else { true } } ?? -1
        }
        searching = false
        searchTask = nil
        let submit = submitWhenReady
        submitWhenReady = false
        pendingTarget = nil
        let moves = pendingMoves
        pendingMoves = []
        for step in moves { move(step) }
        if submit { perform() }
    }

    func canSearchWeb(privateMode: Bool) -> Bool {
        guard !history.visible, webEnabled, let browser,
              !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return !privateMode || (privateEnabled && browser.supportsPrivateSearch)
    }

    func searchWeb(privateMode: Bool) {
        guard canSearchWeb(privateMode: privateMode), let browser else { return }
        let input = query
        let message = privateMode ? "Check Chrome, Incognito availability and Automation permission." : "Check that Chrome is installed."
        launch(failure: message) { try await browser.search(input, privateMode: privateMode) }
    }

    func perform() {
        interactions.emitEvent("Submit")
        if actionsVisible { performMenu(menuSelection); return }
        performCurrent()
    }

    func performMenu(_ action: MenuAction) {
        guard menuActions.contains(action) else { actionsVisible = false; return }
        actionsVisible = false
        switch action {
        case .primary: performCurrent()
        case .delete: deleteSelection()
        case .settings: showSettings()
        }
    }

    func activateRow(_ index: Int, revision displayed: Int) {
        guard !searching, displayed == revision, results.indices.contains(index) else { return }
        selection = index
        performCurrent()
    }

    private func performCurrent() {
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
            launch(failure: "Application unavailable or changed. Refresh the index.") { [appHistory, index] in
                guard index.applicationsEnabled, index.applications.contains(where: { $0.action == current.action && $0.appID == id }) else {
                    throw DispatchFailure.unavailable
                }
                try await validateApplication(url, expectedID: id)
                try await appHistory.launch(id) {
                    try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
        case .directory(let url) where index.directoriesEnabled:
            let target = opener
            launch(failure: "Check folder access and the selected opener in Settings.") {
                try await self.index.openFolder(url, using: target)
            }
        case .web(let isPrivate): searchWeb(privateMode: isPrivate)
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
    func launch(failure: String = "Could not open the selected item.", _ operation: @escaping @MainActor () async throws -> Void) -> Task<Void, Never> {
        dismiss()
        return Task {
            do {
                try await operation()
            } catch {
                showLaunchError(failure)
            }
        }
    }
}
