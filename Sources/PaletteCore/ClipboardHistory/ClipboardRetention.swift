import Foundation

public struct ClipboardRetention: Sendable {
    public static let `default` = ClipboardRetention(duration: 24 * 60 * 60)

    private let duration: TimeInterval

    public func isExpired(copiedAt: Date, now: Date) -> Bool {
        now >= copiedAt.addingTimeInterval(duration)
    }
}
