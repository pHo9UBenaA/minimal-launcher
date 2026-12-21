import Foundation

public func googleSearchURL(for text: String) -> URL? {
    var components = URLComponents()
    components.scheme = "https"
    components.host = "www.google.com"
    components.path = "/search"
    components.queryItems = [URLQueryItem(name: "q", value: text)]
    // Google interprets a literal plus as a space in form-encoded queries.
    components.percentEncodedQuery = components.percentEncodedQuery?
        .replacingOccurrences(of: "+", with: "%2B")
    return components.url
}
