import Foundation

public enum Action: Hashable, Sendable {
    case settings, clipboard, copy(Int64)
    case application(URL), directory(URL)
    case web(privateMode: Bool)
}

public struct Candidate: Sendable {
    public let title: String
    public let action: Action
    fileprivate let key: String

    public init(_ title: String, action: Action) {
        self.title = title
        self.action = action
        key = normalized(title)
    }
}

private func normalized(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
}

private enum Rank: Int, CaseIterable {
    case exact, prefix, substring, subsequence
}

private func rank(_ key: String, query: String) -> Rank? {
    if key == query { return .exact }
    if key.hasPrefix(query) { return .prefix }
    if key.contains(query) { return .substring }
    var rest = key[...]
    for letter in query {
        guard let index = rest.firstIndex(of: letter) else { return nil }
        rest = rest[rest.index(after: index)...]
    }
    return .subsequence
}

public func search(_ items: [Candidate], query: String, limit: Int = 50) -> [Candidate] {
    guard limit > 0 else { return [] }
    let needle = normalized(query.trimmingCharacters(in: .whitespacesAndNewlines))
    if needle.isEmpty { return Array(items.prefix(limit)) }

    // Preserve index order within each rank without sorting every match on each keystroke.
    var buckets = Array(repeating: [Candidate](), count: Rank.allCases.count)
    for item in items {
        if Task.isCancelled { return [] }
        guard let rank = rank(item.key, query: needle) else { continue }
        if buckets[rank.rawValue].count < limit { buckets[rank.rawValue].append(item) }
        if buckets[Rank.exact.rawValue].count == limit { break }
    }
    return Array(buckets.joined().prefix(limit))
}
