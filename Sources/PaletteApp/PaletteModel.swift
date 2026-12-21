import AppKit
import Observation
import PaletteCore

@MainActor @Observable
final class PaletteModel {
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
        let items = [Candidate("Settings", action: .settings)]
        let input = query
        let task = Task.detached(priority: .userInitiated) { search(items, query: input) }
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
        default: break
        }
    }
}
