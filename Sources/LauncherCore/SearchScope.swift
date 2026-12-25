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
            let apps = search(applications, query: input, lastLaunch: lastLaunch)
            let local = commands + apps + search(folders, query: input)
            if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return search(local, query: input)
            }
            var results = search(local, query: input, lastLaunch: lastLaunch)
            guard web != .off else { return results }
            results.append(Candidate("Search Google for “\(input)”", action: .web(privateMode: false)))
            if web == .privateAvailable {
                results.append(Candidate("Search in Private Window", action: .web(privateMode: true)))
            }
            return results
        }
    }
}
