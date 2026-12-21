import AppKit
import Testing
@testable import LauncherApp

@Test @MainActor func captureSkipsSensitiveAndNonTextFormats() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("sample", forType: .string)
    #expect(captureText(from: board) == "sample")
    let excluded: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff,
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType")]
    for type in excluded {
        board.clearContents()
        board.setString("sample", forType: .string)
        board.setData(Data(), forType: type)
        #expect(captureText(from: board) == nil)
    }
}
