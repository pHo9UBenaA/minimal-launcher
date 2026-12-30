import SwiftUI

@main
struct LauncherApp: App {
    @NSApplicationDelegateAdaptor(LauncherController.self) private var controller

    var body: some Scene {
        MenuBarExtra {
            if let warning = controller.model.history.warning {
                Text(warning)
                Button("Dismiss Warning") { controller.model.history.acknowledgeWarning() }
                Divider()
            }
            if let conflict = controller.model.shortcutConflict { Text("\(conflict.rawValue) unavailable") }
            Button("Open Minimal Launcher") { controller.toggle() }
            Button("Settings…") { controller.openSettings() }.keyboardShortcut(",")
            Divider()
            Button("Quit Minimal Launcher") { NSApplication.shared.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            if controller.model.history.warning != nil {
                Label("Copy not saved", systemImage: "exclamationmark.triangle.fill")
            } else {
                Label("Minimal Launcher", systemImage: controller.model.shortcutConflict == nil ? "command" : "exclamationmark.triangle")
            }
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
    let model: LauncherModel

    private let workspaceEvents: NotificationCenter
    private let lockEvents: NotificationCenter
    private let registerShortcut: (Shortcut) -> Bool
    private let present: (NSWindow) -> Void
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    override convenience init() {
        let hotKey = HotKey()
        self.init(model: LauncherModel(), workspaceEvents: NSWorkspace.shared.notificationCenter,
                  lockEvents: DistributedNotificationCenter.default(), registerShortcut: hotKey.register) { window in
            if window is LauncherPanel { window.makeKeyAndOrderFront(nil) }
            else if window is NSPanel { window.orderFrontRegardless() }
            else {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
        hotKey.toggle = { [weak self] in self?.toggle() }
    }

    init(model: LauncherModel, workspaceEvents: NotificationCenter, lockEvents: NotificationCenter,
         registerShortcut: @escaping (Shortcut) -> Bool, present: @escaping (NSWindow) -> Void) {
        self.model = model
        self.workspaceEvents = workspaceEvents
        self.lockEvents = lockEvents
        self.registerShortcut = registerShortcut
        self.present = present
        super.init()
    }
    private var keyMonitor: Any?
    private let banner = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
    private var dismissBanner: Task<Void, Never>?

    private func notify(_ message: String) {
        guard let frame = NSScreen.main?.visibleFrame else { return }
        let view = NSHostingView(rootView: Label(message, systemImage: "exclamationmark.triangle.fill")
            .padding().frame(width: 340).fixedSize(horizontal: false, vertical: true))
        banner.contentView = view
        banner.setContentSize(view.fittingSize)
        banner.setFrameTopLeftPoint(NSPoint(x: frame.maxX - banner.frame.width - 12, y: frame.maxY - 12))
        banner.level = .floating
        banner.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        banner.hidesOnDeactivate = false
        present(banner)
        dismissBanner?.cancel()
        dismissBanner = Task {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            banner.orderOut(nil)
        }
    }
    let panel = LauncherPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
    private lazy var settings = NSWindow(contentViewController: NSHostingController(rootView: PreferencesView(model: model)))

    func applicationDidFinishLaunching(_ notification: Notification) {
        configurePanel()
        model.start()
        register(model.shortcut)
        observeSession()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            return self.handleKey(event)
        }
    }

    func configurePanel() {
        model.history.notifySkippedCopy = { [weak self] in self?.notify($0) }
        model.resetPanel(hidden: true)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self
        model.dismiss = { [weak self] in self?.hide() }
        model.showSettings = { [weak self] in self?.openSettings() }
        model.showLaunchError = { [weak self] in self?.notify($0) }
        model.changeShortcut = { [weak self] shortcut in self?.register(shortcut) }
    }

    func handleKey(_ event: NSEvent) -> NSEvent? {
        if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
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
            let privateMode = modifiers.contains(.shift)
            guard model.canSearchWeb(privateMode: privateMode) else { return event }
            if !event.isARepeat { model.searchWeb(privateMode: privateMode) }
        case 43 where modifiers == .command: model.showSettings()
        default: return event
        }
        return nil
    }

    private func observeSession() {
        let workspace = workspaceEvents
        for (center, name) in [(workspace, NSWorkspace.didWakeNotification), (.default, .NSSystemClockDidChange)] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.model.history.configure() }
            }
            observers.append((center, token))
        }
        func observe(_ center: NotificationCenter, _ reason: String, _ inactive: Notification.Name, _ active: Notification.Name) {
            for name in [inactive, active] {
                let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        if name == inactive && self.panel.isVisible { self.hide() }
                        self.model.history.suspend(reason, active: name == inactive)
                    }
                }
                observers.append((center, token))
            }
        }
        observe(workspace, "screen", NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification)
        observe(workspace, "session", NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification)
        observe(lockEvents, "lock", .init("com.apple.screenIsLocked"), .init("com.apple.screenIsUnlocked"))
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        dismissBanner?.cancel()
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
    }

    private func register(_ shortcut: Shortcut) {
        guard registerShortcut(shortcut) else {
            model.shortcutConflict = shortcut
            return
        }
        model.shortcutConflict = nil
        model.shortcut = shortcut
        model.shortcutActive = true
    }

    func toggle() {
        if panel.isVisible { hide(); return }
        interactions.emitEvent("Open requested")
        preparePanel()
        present(panel)
        if panel.makeFirstResponder(panel.searchField) { interactions.emitEvent("Search focused") }
    }

    func preparePanel() {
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
    }

    private func hide() {
        panel.orderOut(nil)
        interactions.emitEvent("Panel dismissed")
        if model.history.visible { panel.contentView = nil }
        panel.searchField.stringValue = ""
        model.resetPanel(hidden: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        if panel.isVisible && panel.attachedSheet == nil { hide() }
    }

    func openSettings() {
        hide()
        settings.identifier = PreferencesView.windowID
        settings.title = "Minimal Launcher Settings"
        settings.isReleasedWhenClosed = false
        settings.center()
        present(settings)
    }
}
