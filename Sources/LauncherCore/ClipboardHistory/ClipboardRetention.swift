import Foundation

public enum ClipboardRetention: String, CaseIterable, Sendable {
    case day = "1 Day"
    case week = "1 Week"
    case month = "1 Month"
    case quarter = "3 Months"
    case halfYear = "6 Months"
    case year = "1 Year"
    case unlimited = "Unlimited"

    public static let `default` = Self.day

    public func deadline(for copy: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .day: copy.addingTimeInterval(86_400)
        case .week: calendar.date(byAdding: .day, value: 7, to: copy)
        case .month: calendar.date(byAdding: .month, value: 1, to: copy)
        case .quarter: calendar.date(byAdding: .month, value: 3, to: copy)
        case .halfYear: calendar.date(byAdding: .month, value: 6, to: copy)
        case .year: calendar.date(byAdding: .year, value: 1, to: copy)
        case .unlimited: nil
        }
    }

    public func isExpired(copiedAt: Date, now: Date) -> Bool {
        guard let deadline = deadline(for: copiedAt) else { return false }
        return now >= deadline
    }
}
