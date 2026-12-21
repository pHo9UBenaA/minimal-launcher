import Foundation
import Testing
import PaletteCore

@Test func ranksExactPrefixSubstringAndSubsequence() {
    let names = ["Calendar", "Local", "Cal", "Calculator", "Camel"]
    #expect(matches(names, "cal") == ["Cal", "Calendar", "Calculator", "Local", "Camel"])
    #expect(matches(names, "zz") == [])
    #expect(matches(["Café"], " CAFE ") == ["Café"])
}

@Test func unrelatedDirectoriesDoNotMatchTheirParentPath() {
    let item = Candidate("project", action: .directory(URL(filePath: "/work/project")))
    #expect(search([item], query: "work").isEmpty)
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
