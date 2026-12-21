import Foundation

public struct Browser: Identifiable, Sendable {
    public typealias Navigate = @MainActor @Sendable (URL) async throws -> Void
    public let id: String
    public let label: String
    private let regular: Navigate
    private let incognito: Navigate?
    public var supportsPrivateSearch: Bool { incognito != nil }

    public init(id: String, label: String, regular: @escaping Navigate, incognito: Navigate? = nil) {
        self.id = id
        self.label = label
        self.regular = regular
        self.incognito = incognito
    }

    @MainActor public func search(_ text: String, privateMode: Bool) async throws {
        guard let url = googleSearchURL(for: text), let navigate = privateMode ? incognito : regular else {
            throw DispatchFailure.unavailable
        }
        try await navigate(url)
    }
}
