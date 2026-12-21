import Foundation
import Testing
import PaletteCore

@Test(arguments: [-1.0, 0.0, 1.0])
func defaultRetentionExpiresAtExactly24Hours(offset: TimeInterval) {
    let copiedAt = Date(timeIntervalSince1970: 0)
    let now = copiedAt.addingTimeInterval(86_400 + offset)
    let expired = ClipboardRetention.default.isExpired(copiedAt: copiedAt, now: now)
    #expect(expired == (offset >= 0))
}

@Test func expirationDependsOnElapsedTimeNotCopyDate() {
    var random = SeededGenerator(seed: 42)
    let retention = ClipboardRetention.default
    for _ in 0..<1_000 {
        let timestamp = Int.random(in: -2_000_000_000...4_000_000_000, using: &random)
        let copiedAt = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let age = TimeInterval(Int.random(in: 0...172_800, using: &random))
        let now = copiedAt.addingTimeInterval(age)
        #expect(retention.isExpired(copiedAt: copiedAt, now: now) == (age >= 86_400))
    }
}
