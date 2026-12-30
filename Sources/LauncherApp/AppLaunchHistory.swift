import Foundation
import Observation

@MainActor @Observable
final class AppLaunchHistory {
    private let defaults: UserDefaults
    private let key = "lastApplicationLaunch"
    private(set) var lastLaunch: [String: Date]

    var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "recordAppLaunches") }
    }
    private var generation = 0

    func clear() {
        generation += 1
        lastLaunch = [:]
        defaults.removeObject(forKey: key)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "recordAppLaunches") as? Bool ?? true
        lastLaunch = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
    }

    func launch(_ id: String, at date: Date = .now,
                open: @MainActor () async throws -> Void) async rethrows {
        let requested = generation
        let recording = enabled
        try await open()
        guard recording, enabled, requested == generation else { return }
        // A slower launch can finish after a newer request for the same app.
        if let latest = lastLaunch[id], latest >= date { return }
        lastLaunch[id] = date
        defaults.set(lastLaunch, forKey: key)
    }
}
