import AppKit
import Carbon
import LauncherCore

@MainActor let browsers = [
    Browser(id: "com.google.Chrome", label: "Google Chrome", regular: { url in
        try await open(url, with: "com.google.Chrome")
    }, incognito: chromePrivateNavigation)
]

@MainActor private var chromePrivateNavigation: Browser.Navigate? {
    guard let resource = Bundle.main.url(forResource: "Incognito", withExtension: "scpt") else { return nil }
    return { url in
        guard let script = NSAppleScript(contentsOf: resource, error: nil) else { throw DispatchFailure.unavailable }
        _ = try navigate(url, using: script)
    }
}

// NSAppleScript is main-thread only. Pass the URL as data, never executable source.
@MainActor func navigate(_ url: URL, using script: NSAppleScript) throws -> NSAppleEventDescriptor {
    let event = NSAppleEventDescriptor(eventClass: AEEventClass(kASAppleScriptSuite),
        eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil,
        returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(NSAppleEventDescriptor(string: "navigate"), forKeyword: AEKeyword(keyASSubroutineName))
    let args = NSAppleEventDescriptor.list()
    args.insert(NSAppleEventDescriptor(string: url.absoluteString), at: 1)
    event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
    var error: NSDictionary?
    let reply = script.executeAppleEvent(event, error: &error)
    if error != nil { throw DispatchFailure.unavailable }
    return reply
}
