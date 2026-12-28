import SwiftUI

@main
struct LauncherApp: App {
    @NSApplicationDelegateAdaptor(LauncherController.self) private var controller

    var body: some Scene {
        MenuBarExtra("Minimal Launcher", systemImage: "command") {
            Button("Open Minimal Launcher") { controller.toggle() }
            Button("Settings…") { controller.openSettings() }.keyboardShortcut(",")
            Divider()
            Button("Quit Minimal Launcher") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        }
    }
}

final class LauncherPanel: NSPanel {
    let searchField = NSTextField()
    override var canBecomeKey: Bool { true }

    func selectionStep(for event: NSEvent) -> Int? {
        let modifiers = event.modifierFlags.intersection([.control, .command, .option, .shift])
        if modifiers.isEmpty {
            if event.keyCode == 126 { return -1 }
            if event.keyCode == 125 { return 1 }
        }
        guard modifiers == .control, searchField.currentEditor() != nil else { return nil }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "p": return -1
        case "n": return 1
        default: return nil
        }
    }

    func focusSearchIfNeeded(_ characters: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard characters == "/", modifiers.isDisjoint(with: [.command, .control, .option]),
              searchField.currentEditor() == nil else { return false }
        return makeFirstResponder(searchField)
    }
}

@MainActor
final class LauncherController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = LauncherModel()
    private var keyMonitor: Any?
    private lazy var hotKey = HotKey { [weak self] in self?.toggle() }
    private let panel = LauncherPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
    private lazy var settings = NSWindow(contentViewController: NSHostingController(rootView: PreferencesView(model: model)))

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.resetPanel(hidden: true)
        model.start()
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        model.dismiss = { [weak self] in self?.hide() }
        model.showSettings = { [weak self] in self?.openSettings() }
        model.showLaunchError = {
            let alert = NSAlert()
            alert.messageText = "Could not open the selected item."
            alert.informativeText = "Check the app and its permissions in Settings."
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        model.changeShortcut = { [weak self] shortcut in self?.register(shortcut) }
        register(model.shortcut)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification,
            object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.model.history.configure() }
            }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === panel,
                  (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
            if panel.focusSearchIfNeeded(event.characters, modifiers: event.modifierFlags) { return nil }
            if let step = panel.selectionStep(for: event) {
                model.move(step)
                return nil
            }
            let modifiers = event.modifierFlags.intersection([.control, .command, .option, .shift])
            switch event.keyCode {
            case 53 where modifiers.isEmpty: model.back()
            case 51 where modifiers == [.command, .shift] && model.history.visible:
                if !event.isARepeat { model.deleteSelection() }
            case 36 where !model.history.visible && (modifiers == .command || modifiers == [.command, .shift]):
                if !event.isARepeat { model.searchWeb(privateMode: modifiers.contains(.shift)) }
            case 43 where modifiers == .command: openSettings()
            default: return event
            }
            return nil
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func register(_ shortcut: Shortcut) {
        guard hotKey.register(shortcut) else {
            model.shortcutConflict = shortcut
            return
        }
        model.shortcutConflict = nil
        model.shortcut = shortcut
        model.shortcutActive = true
        UserDefaults.standard.set(shortcut.rawValue, forKey: "shortcut")
    }

    func toggle() {
        if panel.isVisible { hide(); return }
        model.resetPanel(hidden: false)
        if panel.contentView as? NSHostingView<LauncherView> == nil {
            panel.contentView = NSHostingView(rootView: LauncherView(model: model, searchField: panel.searchField))
        }
        panel.setContentSize(NSSize(width: 680, height: 448))
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2,
                                         y: frame.midY - panel.frame.height / 2))
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(panel.searchField)
    }

    private func hide() {
        panel.orderOut(nil)
        if model.history.visible { panel.contentView = nil }
        panel.searchField.stringValue = ""
        model.resetPanel(hidden: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible && panel.attachedSheet == nil { hide() }
    }

    func openSettings() {
        hide()
        settings.title = "Minimal Launcher Settings"
        settings.isReleasedWhenClosed = false
        settings.center()
        NSApp.activate(ignoringOtherApps: true)
        settings.makeKeyAndOrderFront(nil)
    }
}
