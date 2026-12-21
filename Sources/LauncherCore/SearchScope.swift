import Foundation

public enum WebMode: Sendable {
    case off, regular, privateAvailable
}

public enum SearchScope: Sendable {
    case history([Candidate])
    case launcher(commands: [Candidate], applications: [Candidate], folders: [Candidate], web: WebMode)

    public func matches(_ input: String) -> [Candidate] {
        switch self {
        case .history(let clips):
            return search(clips, query: input, limit: clips.count)
        case let .launcher(commands, applications, folders, web):
            let local = search(applications, query: input) + search(folders, query: input)
            var results = search(commands + local, query: input)
            guard web != .off, !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return results
            }
            results.append(Candidate("Search Google for “\(input)”", action: .web(privateMode: false)))
            if web == .privateAvailable {
                results.append(Candidate("Search in Private Window", action: .web(privateMode: true)))
            }
            return results
        }
    }
}
