import Foundation
import Testing
import LauncherCore

private func app(_ name: String, aliases: [String] = []) -> Candidate {
    Candidate(name, action: .application(URL(filePath: "/\(name).app")), aliases: aliases, appID: name)
}

@Test func exactNamesAndAliasesBeatRecentAppsBeforeTheResultLimit() {
    let apps = (0..<60).map { app("Code \($0)") } + [
        app("Code"), app("Editor", aliases: ["Code"]), app("Xcode"), app("C-o-d-e"), app("Other"),
    ]
    let scope = SearchScope.launcher(commands: [], applications: apps, folders: [], web: .off)
    let recent = ["Code 59": Date(timeIntervalSince1970: 1), "Xcode": Date(timeIntervalSince1970: 2),
                  "C-o-d-e": Date(timeIntervalSince1970: 3), "Other": Date(timeIntervalSince1970: 4)]
    let results = scope.matches(" CODE ", lastLaunch: recent)
    #expect(results.count == 50)
    #expect(results.prefix(6).map(\.title) == ["Code", "Editor", "C-o-d-e", "Xcode", "Code 59", "Code 0"])
    #expect(scope.matches(" ", lastLaunch: recent).first?.title == "Other")
}

@Test func recentAppsPreserveTheRemainingSearchOrder() {
    var random = SeededGenerator(seed: 17)
    let apps = ["Local", "Camel", "Calendar", "Calculator", "Cal", "Other"].map { app($0) }
    let scope = SearchScope.launcher(commands: [], applications: apps, folders: [], web: .off)
    for _ in 0..<100 {
        let used = apps.shuffled(using: &random).prefix(Int.random(in: 0...apps.count, using: &random))
        var dates: [String: Date] = [:]
        for (i, item) in used.enumerated() { dates[item.title] = Date(timeIntervalSince1970: Double(i)) }
        let recent = used.reversed().map(\.title).filter { $0 != "Cal" && $0 != "Other" }
        let unused = ["Calendar", "Calculator", "Local", "Camel"].filter { dates[$0] == nil }
        #expect(scope.matches("cal", lastLaunch: dates).map(\.title) == ["Cal"] + recent + unused)
    }
}

@Test func launchDatesNeverChangeWhichNamesMatch() {
    var random = SeededGenerator(seed: 731)
    let apps = ["Café", "CAFE", "Calculator", "Calendar", "システム", "🗓️"].map { app($0) }
    let dates = Dictionary(uniqueKeysWithValues: apps.map { ($0.title, Date.distantPast) })
    for _ in 0..<100 {
        let query = String((0..<Int.random(in: 0...4, using: &random)).map { _ in
            "CaéＡシ🗓️ \n".randomElement(using: &random)!
        })
        let expected = search(apps, query: query).map(\.title).sorted()
        #expect(search(apps, query: query, lastLaunch: dates).map(\.title).sorted() == expected)
    }
}

@Test func historyNeverOffersWebActions() {
    let scope = SearchScope.history([Candidate("copy", action: .copy(1))])
    #expect(scope.matches("no match").isEmpty)
    #expect(scope.matches("copy").map(\.action) == [.copy(1)])
}

@Test func disabledFeaturesAndBlankInputNeverOfferWebActions() {
    for mode in [WebMode.off, .regular, .privateAvailable] {
        let scope = SearchScope.launcher(commands: [], applications: [], folders: [], web: mode)
        #expect(scope.matches(" \n").isEmpty)
        let actions = scope.matches("google").map(\.action)
        #expect(actions.contains(.web(privateMode: false)) == (mode != .off))
        #expect(actions.contains(.web(privateMode: true)) == (mode == .privateAvailable))
    }
}
