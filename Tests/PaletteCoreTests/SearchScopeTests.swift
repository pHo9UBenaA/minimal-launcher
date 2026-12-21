import Testing
import PaletteCore

@Test func historyNeverOffersWebActions() {
    let scope = SearchScope.history([Candidate("copy", action: .copy(1))])
    #expect(scope.matches("no match").isEmpty)
    #expect(scope.matches("copy").map(\.action) == [.copy(1)])
}

@Test func disabledFeaturesAndBlankInputNeverOfferWebActions() {
    for mode in [WebMode.off, .regular, .privateAvailable] {
        let scope = SearchScope.palette(commands: [], applications: [], folders: [], web: mode)
        #expect(scope.matches(" \n").isEmpty)
        let actions = scope.matches("google").map(\.action)
        #expect(actions.contains(.web(privateMode: false)) == (mode != .off))
        #expect(actions.contains(.web(privateMode: true)) == (mode == .privateAvailable))
    }
}
