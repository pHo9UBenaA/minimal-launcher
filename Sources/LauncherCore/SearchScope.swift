import Foundation

public enum WebMode: Sendable {
    case off, regular, privateAvailable
}

public enum SearchScope: Sendable {
    case history([Candidate])
    case launcher(commands: [Candidate], applications: [Candidate], folders: [Candidate], web: WebMode)

    public func matches(_ input: String, lastLaunch: [String: Date] = [:]) -> [Candidate] {
        switch self {
        case .history(let clips):
            return search(clips, query: input, limit: clips.count)
        case let .launcher(commands, applications, folders, web):
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let apps = search(applications, query: input, lastLaunch: lastLaunch)
                return Array([commands, apps, folders].joined().prefix(50))
            }
            var results = rankedMatches([commands, applications, folders].joined(), query: input,
                                        limit: 50, lastLaunch: lastLaunch)
            guard web != .off else { return results }
            results.append(Candidate("Search Google for “\(input)”", action: .web(privateMode: false)))
            if web == .privateAvailable {
                results.append(Candidate("Search in Private Window", action: .web(privateMode: true)))
            }
            return results
        }
    }
}
