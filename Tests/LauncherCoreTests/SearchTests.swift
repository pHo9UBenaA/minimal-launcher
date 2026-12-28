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

@Test func laterSubstringOutranksAnEarlierSubsequence() {
    #expect(matches(["a-b-c", "a-b-abc", "abc-xyz"], "abc") == ["abc-xyz", "a-b-abc", "a-b-c"])
    #expect(matches(["日本語", "日本", "本日"], "日本") == ["日本", "日本語"])
    #expect(matches(["日本語", "にほんご"], "日語") == ["日本語"])
    #expect(matches(["apple", "example"], "🍎").isEmpty)
    #expect(matches(["あい"], "ぁ").isEmpty)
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
