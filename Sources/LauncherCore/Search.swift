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
    fileprivate let ascii: Bool
    fileprivate let aliases: [String]

    public init(_ title: String, action: Action, aliases: [String] = []) {
        self.title = title
        self.action = action
        key = normalized(title)
        ascii = key.utf8.allSatisfy { $0 < 128 }
        self.aliases = aliases.isEmpty ? [] : Array(Set(aliases.map(normalized)).subtracting([key]))
    }
}

private func normalized(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
}

private enum Rank: Int, CaseIterable {
    case exact, prefix, substring, subsequence
}

// Avoid Foundation substring search on the common ASCII path. Unicode uses grapheme boundaries below.
private func asciiRank(_ key: String, query: [UInt8]) -> Rank? {
    let bytes = key.utf8
    guard bytes.count >= query.count else { return nil }
    if bytes.starts(with: query) { return bytes.count == query.count ? .exact : .prefix }
    var matched = 0
    for index in bytes.indices {
        let byte = bytes[index]
        if byte == query[0], bytes[index...].starts(with: query) { return .substring }
        if matched < query.count, byte == query[matched] { matched += 1 }
    }
    return matched == query.count ? .subsequence : nil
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
    let bytes = Array(needle.utf8)
    var buckets = Array(repeating: [Candidate](), count: Rank.allCases.count)
    for item in items {
        if Task.isCancelled { return [] }
        var match = item.ascii ? asciiRank(item.key, query: bytes) : rank(item.key, query: needle)
        for alias in item.aliases {
            if match == .exact { break }
            guard let alternative = rank(alias, query: needle) else { continue }
            if let current = match, current.rawValue <= alternative.rawValue { continue }
            match = alternative
        }
        guard let rank = match else { continue }
        if buckets[rank.rawValue].count < limit { buckets[rank.rawValue].append(item) }
        if buckets[Rank.exact.rawValue].count == limit { break }
    }
    return Array(buckets.joined().prefix(limit))
}
