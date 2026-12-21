import Foundation
import Testing
import LauncherCore

@Test(arguments: ["C++ & Swift", "日本語 🔍", "#x&other=1", "%2B", "a\nb"])
func searchUsesOneGoogleQuery(text: String) throws {
    let url = try #require(googleSearchURL(for: text))
    #expect(url.scheme == "https")
    #expect(url.host == "www.google.com")
    #expect(url.path == "/search")
    #expect(url.fragment == nil)
    #expect(decodedQuery(url) == "q=" + text)
}

@Test func fuzzSearchQueryEncoding() throws {
    var random = SeededGenerator(seed: 1234)
    for _ in 0..<512 {
        let length = Int.random(in: 0...256, using: &random)
        let bytes = (0..<length).map { _ in UInt8.random(in: .min ... .max, using: &random) }
        let text = String(decoding: bytes, as: UTF8.self)
        let url = try #require(googleSearchURL(for: text))
        #expect(decodedQuery(url) == "q=" + text)
    }
}

private func decodedQuery(_ url: URL) -> String? {
    guard let query = url.query, !query.contains("&") else { return nil }
    return query.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
}
