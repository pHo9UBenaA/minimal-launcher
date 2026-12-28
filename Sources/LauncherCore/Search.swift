import Foundation

public enum Action: Hashable, Sendable {
    case settings, clipboard, copy(Int64)
    case application(URL), directory(URL)
    case web(privateMode: Bool)
}

public struct Candidate: Sendable {
    public let title: String
    public let action: Action
    public let appID: String?
    fileprivate let key: String
    fileprivate let ascii: Bool
    fileprivate let aliases: [String]

    public init(_ title: String, action: Action, aliases: [String] = [], appID: String? = nil) {
        if case .application(let url) = action {
            self.appID = appID ?? url.path
        } else {
            self.appID = nil
        }
        self.title = title
        self.action = action
        key = normalized(title)
        ascii = key.utf8.allSatisfy { $0 < 128 }
        self.aliases = aliases.isEmpty ? [] : Array(Set(aliases.map(normalized)).subtracting([key]))
    }
}

private func normalized(_ text: String) -> String {
    // Width folding alone leaves half-width voicing marks detached from their kana.
    let kana = text.unicodeScalars.contains { $0.value == 0xFF9E || $0.value == 0xFF9F }
        ? text.applyingTransform(.fullwidthToHalfwidth, reverse: true) ?? text : text
    return kana.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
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
    guard let first = query.first, let start = key.firstIndex(of: first) else { return nil }
    let afterFirst = key.index(after: start)
    if start != key.startIndex && key[start...].hasPrefix(query) { return .substring }
    if let next = key[afterFirst...].firstIndex(of: first), key[next...].contains(query) { return .substring }
    var rest = key[afterFirst...]
    for letter in query.dropFirst() {
        guard let index = rest.firstIndex(of: letter) else { return nil }
        rest = rest[rest.index(after: index)...]
    }
    return .subsequence
}

private func bestRank(_ item: Candidate, needle: String, bytes: [UInt8]) -> Rank? {
    if needle.isEmpty { return .prefix }
    var match = item.ascii ? asciiRank(item.key, query: bytes) : rank(item.key, query: needle)
    for alias in item.aliases {
        if match == .exact { break }
        guard let alternative = rank(alias, query: needle) else { continue }
        if let current = match, current.rawValue <= alternative.rawValue { continue }
        match = alternative
    }
    return match
}

public func search(_ items: [Candidate], query: String, limit: Int = 50,
                   lastLaunch: [String: Date] = [:]) -> [Candidate] {
    rankedMatches([items], query: query, limit: limit, lastLaunch: lastLaunch)
}

func rankedMatches(_ groups: [[Candidate]], query: String, limit: Int,
                   lastLaunch: [String: Date]) -> [Candidate] {
    guard limit > 0 else { return [] }
    let needle = normalized(query.trimmingCharacters(in: .whitespacesAndNewlines))
    if needle.isEmpty && lastLaunch.isEmpty { return Array(groups.joined().prefix(limit)) }
    var recent: [(item: Candidate, date: Date)] = []

    // Preserve index order within each rank without sorting every match on each keystroke.
    let bytes = Array(needle.utf8)
    var buckets = Array(repeating: [Candidate](), count: Rank.allCases.count)
    for group in groups {
        for item in group {
            if Task.isCancelled { return [] }
            guard let rank = bestRank(item, needle: needle, bytes: bytes) else { continue }
            if rank != .exact, let id = item.appID, let date = lastLaunch[id] {
                recent.append((item, date))
                continue
            }
            if buckets[rank.rawValue].count < limit { buckets[rank.rawValue].append(item) }
            if buckets[Rank.exact.rawValue].count == limit { return buckets[Rank.exact.rawValue] }
        }
    }
    if !recent.isEmpty {
        recent.sort { $0.date > $1.date }
        buckets.insert(recent.prefix(limit).map(\.item), at: Rank.prefix.rawValue)
    }
    return Array(buckets.joined().prefix(limit))
}
