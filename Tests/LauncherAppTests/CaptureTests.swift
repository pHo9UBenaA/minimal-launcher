import AppKit
import Testing
@testable import LauncherApp

@Test @MainActor func capacityWarningSurvivesRestartUntilAcknowledged() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let history = ClipboardHistory(defaults: defaults)
    var banners: [String] = []
    history.notifySkippedCopy = { banners.append($0) }
    history.recordSkippedCopy(.overBudget)
    history.recordSkippedCopy(.itemTooLarge)
    #expect(banners.count == 2)
    #expect(banners.last == history.warning)
    let restarted = ClipboardHistory(defaults: defaults)
    #expect(restarted.warning?.contains("not saved") == true)
    restarted.acknowledgeWarning()
    #expect(ClipboardHistory(defaults: defaults).warning == nil)
}

@Test @MainActor func captureSkipsSensitiveAndNonTextFormats() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("sample", forType: .string)
    #expect(captureText(from: board) == "sample")
    board.setString("example.private", forType: .init("org.nspasteboard.source"))
    #expect(captureText(from: board, excluding: ["example.private"]) == nil)
    #expect(captureText(from: board, excluding: ["example.other"]) == "sample")
    let excluded: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff,
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")]
    for type in excluded {
        board.clearContents()
        board.setString("sample", forType: .string)
        board.setData(Data(), forType: type)
        #expect(captureText(from: board) == nil)
    }
}
