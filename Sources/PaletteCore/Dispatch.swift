import Foundation

public enum DispatchFailure: Error {
    case unavailable
}

public struct DirectoryOpener: Identifiable, Sendable {
    public let id: String
    public let label: String
    public let open: @MainActor @Sendable (URL) async throws -> Void

    public init(id: String, label: String, open: @escaping @MainActor @Sendable (URL) async throws -> Void) {
        self.id = id
        self.label = label
        self.open = open
    }
}

@MainActor public func openDirectory(_ url: URL, using id: String, in openers: [DirectoryOpener]) async throws {
    guard let opener = openers.first(where: { $0.id == id }) else { throw DispatchFailure.unavailable }
    try await opener.open(url)
}
