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
    fileprivate let characterCount: Int?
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
        // Avoid a full grapheme scan when loading long clipboard entries.
        characterCount = !ascii && key.utf8.count <= 1024 ? key.count : nil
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

// Rechecking a pasted prefix at every byte can take seconds on repetitive clipboard text.
private struct ASCIIQuery {
    let bytes: [UInt8]
    let fallback: [Int]

    init(_ text: String) {
        let query = Array(text.utf8)
        var prefix = Array(repeating: 0, count: query.count)
        var length = 0
        for i in query.indices.dropFirst() {
            while length > 0 && query[i] != query[length] { length = prefix[length - 1] }
            if query[i] == query[length] { length += 1 }
            prefix[i] = length
        }
        bytes = query
        fallback = prefix
    }

    func match(_ key: String) -> Rank? {
        let text = key.utf8
        guard text.count >= bytes.count else { return nil }
        if text.starts(with: bytes) { return text.count == bytes.count ? .exact : .prefix }
        var contiguous = 0
        var subsequence = 0
        for (i, byte) in text.enumerated() {
            if i > 0 && i.isMultiple(of: 4096) && Task.isCancelled { return nil }
            while contiguous > 0 && byte != bytes[contiguous] { contiguous = fallback[contiguous - 1] }
            if byte == bytes[contiguous] { contiguous += 1 }
            if contiguous == bytes.count { return .substring }
            if subsequence < bytes.count && byte == bytes[subsequence] { subsequence += 1 }
        }
        return subsequence == bytes.count ? .subsequence : nil
    }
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

private func bestRank(_ item: Candidate, needle: String, length: Int, ascii: ASCIIQuery) -> Rank? {
    if needle.isEmpty { return .prefix }
    var match: Rank?
    if item.ascii {
        match = ascii.match(item.key)
    } else if let count = item.characterCount, count <= length {
        // A subsequence of equal length must be an exact match. Aliases can still be longer.
        match = count == length && item.key == needle ? .exact : nil
    } else {
        match = rank(item.key, query: needle)
    }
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
    let ascii = ASCIIQuery(needle)
    let length = needle.count
    var buckets = Array(repeating: [Candidate](), count: Rank.allCases.count)
    for group in groups {
        for item in group {
            if Task.isCancelled { return [] }
            guard let rank = bestRank(item, needle: needle, length: length, ascii: ascii) else { continue }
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
