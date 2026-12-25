import Foundation

@MainActor
final class AppLaunchHistory {
    private let defaults: UserDefaults
    private let key = "lastApplicationLaunch"
    private(set) var lastLaunch: [String: Date]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        lastLaunch = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
    }

    func launch(_ id: String, at date: Date = .now,
                open: @MainActor () async throws -> Void) async rethrows {
        try await open()
        // A slower launch can finish after a newer request for the same app.
        if let latest = lastLaunch[id], latest >= date { return }
        lastLaunch[id] = date
        defaults.set(lastLaunch, forKey: key)
    }
}
