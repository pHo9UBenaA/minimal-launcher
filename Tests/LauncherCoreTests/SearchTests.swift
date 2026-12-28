import Foundation
import Testing
import LauncherCore

@Test func voicedKanaMatchAcrossWidthsWithoutMergingDistinctSounds() {
    let items = ["ガイド", "ハン", "パン", "バン"].map { Candidate($0, action: .settings) }
    #expect(search(items, query: "ｶﾞｲﾄﾞ").map(\.title) == ["ガイド"])
    #expect(search(items, query: "ﾊﾟﾝ").map(\.title) == ["パン"])
    #expect(search([Candidate("ｶﾞｲﾄﾞ", action: .settings)], query: "ガイド").count == 1)
}

@Test func ranksExactPrefixSubstringAndSubsequence() {
    let names = ["Calendar", "Local", "Cal", "Calculator", "Camel"]
    #expect(matches(names, "cal") == ["Cal", "Calendar", "Calculator", "Local", "Camel"])
    #expect(matches(names, "zz") == [])
    #expect(matches(["Café"], " CAFE ") == ["Café"])
}

@Test func overlappingPrefixesDoNotHideLateClipboardMatches() {
    let run = String(repeating: "a", count: 256)
    let query = run + "b"
    let titles = [run + "-b", String(repeating: "a", count: 32_768), "x" + run + query, query]
    let items = titles.map { Candidate($0, action: .settings) }
    #expect(search(items, query: query).map(\.title) == [titles[3], titles[2], titles[0]])
}

@Test func repeatedPatternsMatchAnIndependentReferenceRanking() {
    var random = SeededGenerator(seed: 31)
    func word(_ length: Int) -> String {
        String((0..<length).map { _ in random.next().isMultiple(of: 3) ? "b" : "a" }.joined())
    }
    let names = (1...80).map { word($0) }
    for length in 1...32 {
        let query = word(length)
        func rank(_ name: String) -> Int {
            if name == query { return 0 }
            if name.hasPrefix(query) { return 1 }
            if name.contains(query) { return 2 }
            var remaining = query[...]
            for letter in name where remaining.first == letter { remaining.removeFirst() }
            return remaining.isEmpty ? 3 : 4
        }
        let expected = (0...3).flatMap { score in names.filter { rank($0) == score } }
        #expect(matches(names, query) == expected)
    }
}

@Test func laterSubstringOutranksAnEarlierSubsequence() {
    #expect(matches(["a-b-c", "a-b-abc", "abc-xyz"], "abc") == ["abc-xyz", "a-b-abc", "a-b-c"])
    #expect(matches(["日本語", "日本", "本日"], "日本") == ["日本", "日本語"])
    #expect(matches(["日本語", "にほんご"], "日語") == ["日本語"])
    #expect(matches(["apple", "example"], "🍎").isEmpty)
    #expect(matches(["あい"], "ぁ").isEmpty)
}

@Test(arguments: [1023, 1024, 1025])
func unicodeRankingIsStableAcrossTheLengthCacheBoundary(byteCount: Int) {
    let prefix = "本" + String(repeating: "a", count: byteCount - 4)
    let query = prefix + "b"
    let names = [prefix + "-b", prefix + "c", query + "c", query, prefix]
    #expect(matches(names, query) == [query, query + "c", prefix + "-b"])
}

@Test func fullLengthUnicodeQueriesKeepAliasAndGraphemeMatches() {
    let query = "開発プロジェクト-15000"
    let titles = ["開発プロジェクト-1500", "開発プロジェクト-15001", query, "開発プロジェクト-1👩‍💻5000"]
    let items = titles.map { Candidate($0, action: .settings) }
        + [Candidate("開発", action: .clipboard, aliases: [query])]
    #expect(search(items, query: query).map(\.title) == [query, "開発", titles[3]])
    #expect(matches(["가1", "가2"], "가1") == ["가1"])
}

@Test func unrelatedDirectoriesDoNotMatchTheirParentPath() {
    let item = Candidate("project", action: .directory(URL(filePath: "/work/project")))
    #expect(search([item], query: "work").isEmpty)
}

@Test func bestNameDeterminesRankWithoutDuplicatingResults() {
    let item = Candidate("My System", action: .settings, aliases: ["System", "システム"])
    let other = Candidate("System Settings", action: .clipboard)
    #expect(search([other, item], query: "system").map(\.action) == [.settings, .clipboard])
    #expect(search([item], query: "My System").count == 1)
}

@Test func localizedAliasPrefixesAlwaysFindTheCandidate() {
    var random = SeededGenerator(seed: 42)
    for _ in 0..<100 {
        let alias = "システム\(random.next())"
        let candidate = Candidate("Settings", action: .settings, aliases: [alias])
        let query = String(alias.prefix(Int.random(in: 1...alias.count, using: &random)))
        #expect(search([candidate], query: query).count == 1)
    }
}

@Test func limitingSearchPreservesBestMatches() {
    var random = SeededGenerator(seed: 99)
    for _ in 0..<100 {
        let names = (0..<100).map { _ in String(random.next()) }
        let all = matches(names, "42")
        #expect(matches(names, "42", limit: 4) == Array(all.prefix(4)))
    }
}

private func matches(_ names: [String], _ query: String, limit: Int = 100) -> [String] {
    let items = names.map { Candidate($0, action: .settings) }
    return search(items, query: query, limit: limit).map(\.title)
}
