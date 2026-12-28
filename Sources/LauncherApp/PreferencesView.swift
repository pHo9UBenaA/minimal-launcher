import ServiceManagement
import SwiftUI
import LauncherCore

private struct HistoryControls: View {
    @Bindable var history: ClipboardHistory

    var body: some View {
        if let warning = history.warning {
            Text(warning).foregroundStyle(.orange)
            Button("Dismiss Warning") { history.acknowledgeWarning() }
        }
        if history.enabled {
            if history.keyAccessPaused || history.pausedUntil != nil {
                Button("Resume Recording") { history.pause(minutes: nil) }
            } else {
                Menu("Pause Recording") {
                    ForEach([5, 15, 60], id: \.self) { minutes in
                        Button("\(minutes) minutes") { history.pause(minutes: minutes) }
                    }
                }
            }
        }
        Toggle("Mask clipboard previews", isOn: $history.masked)
        TextField("Excluded app bundle IDs", text: $history.excludedApps)
        Text("Separate IDs with commas. Exclusions use the foreground app and any reported source; the actual source may be unknown.")
            .font(.caption).foregroundStyle(.secondary)
        Stepper("Per copy: \(history.itemMiB) MiB", value: $history.itemMiB, in: 1...16)
        Stepper("History: \(history.totalMiB) MiB", value: $history.totalMiB, in: 1...1024)
        Stepper("Entries: \(history.maxEntries)", value: $history.maxEntries, in: 100...100_000, step: 100)
        Text("New copies replace the oldest entries at capacity. Lowering a limit below current usage stops new saves until space is available.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

struct PreferencesView: View {
    static let windowID = NSUserInterfaceItemIdentifier("launcher.settings")
    @Bindable var model: LauncherModel
    @State private var confirmClear = false
    @State private var loginItem = LoginItemSetting(service: SMAppService.mainApp)

    var body: some View {
        @Bindable var index = model.index
        @Bindable var history = model.history
        @Bindable var launches = model.appHistory
        Form {
            Section("General") {
                Toggle("Launch at Login", isOn: Binding(
                    get: { loginItem.enabled }, set: { loginItem.setEnabled($0) }
                ))
                .disabled(loginItem.needsApproval)
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
                    guard (notification.object as? NSWindow)?.identifier == Self.windowID else { return }
                    loginItem.refresh()
                    history.updatePolicy()
                    model.refreshTargets()
                }
                if loginItem.needsApproval {
                    Text("Allow Minimal Launcher in System Settings to launch at login.")
                }
                if let error = loginItem.error {
                    Text("Could not change Launch at Login. \(error)").foregroundStyle(.orange)
                }
                if loginItem.needsApproval || loginItem.error != nil {
                    Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                Picker("Global shortcut", selection: Binding(get: { model.shortcut }, set: { model.changeShortcut($0) })) {
                    ForEach(Shortcut.allCases, id: \.self) { Text($0.rawValue) }
                }
                if let conflict = model.shortcutConflict {
                    Text("\(conflict.rawValue) unavailable. Try another combination.").foregroundStyle(.orange)
                }
            }
            Section("Local search") {
                Toggle("Applications", isOn: $index.applicationsEnabled)
                Toggle("Record application launches for ranking", isOn: $launches.enabled)
                Button("Clear Application Ranking History") { launches.clear() }
                    .disabled(launches.lastLaunch.isEmpty)
                Toggle("Directories", isOn: $index.directoriesEnabled)
                if model.index.directoriesEnabled {
                    Picker("Open folders with", selection: $model.opener) {
                        ForEach(directoryApplications) { target in
                            Text(target.label).tag(target.id).disabled(model.missingOpeners.contains(target.id))
                        }
                    }
                    if model.missingOpeners.contains(model.opener) {
                        Text("The selected folder opener is not installed.").foregroundStyle(.orange)
                    }
                    if index.indexingFolders { ProgressView("Indexing folders…") }
                    if !index.unavailable.isEmpty {
                        Button("Forget Unavailable Folders", role: .destructive) { index.forgetUnavailableFolders() }
                            .disabled(index.indexingFolders)
                    }
                    ForEach(model.index.roots, id: \.self) { root in
                        HStack {
                            Text(root.path).truncationMode(.middle).lineLimit(1)
                            Spacer()
                            Button("Remove") { model.index.remove(root) }.disabled(index.indexingFolders)
                        }
                    }
                    Button("Add Search Folder…") { model.index.addFolder() }.disabled(index.indexingFolders)
                    Text("Read-only access to selected folders. Hidden folders, links and packages are excluded.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let warning = model.index.warning { Text(warning).foregroundStyle(.orange) }
                }
                if index.applicationsEnabled && !index.isMonitoringApps {
                    Text("Application monitoring unavailable. Refresh manually.").foregroundStyle(.orange)
                }
                Button("Refresh Index") { model.refreshTargets(); index.reloadApps(); index.reloadFolders() }
            }
            Section("Web search") {
                Toggle("Search Google", isOn: $model.webEnabled)
                if model.webEnabled {
                    Picker("Browser", selection: $model.browserID) {
                        ForEach(model.availableBrowsers) { target in
                            Text(target.label).tag(target.id).disabled(model.missingBrowsers.contains(target.id))
                        }
                    }
                    if model.browser == nil {
                        Text("Install the selected browser to enable web search.").foregroundStyle(.orange)
                    } else if model.browser?.supportsPrivateSearch == true {
                        Toggle("Private window action", isOn: $model.privateEnabled)
                        Text("Requires Automation. macOS grants control of Chrome, not just private windows. Permission is requested on use.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Private search unavailable in this build. No browser automation requested.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Clipboard History") {
                Toggle("Record copied text", isOn: $history.enabled)
                Text("Stores new text locally with encryption. Some passwords may not be marked as sensitive. Turning this off stops capture but does not clear history.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Keep history for", selection: $history.retention) {
                    ForEach(ClipboardRetention.allCases, id: \.self) { Text($0.rawValue) }
                }
                HistoryControls(history: history)
                LabeledContent("Pasteboard access", value: history.policy)
                if let problem = history.problem { Text(problem).foregroundStyle(.orange) }
                if history.cleared { Text("Clipboard history cleared.") }
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(history.removing)
                    .confirmationDialog("Delete all clipboard history?", isPresented: $confirmClear) {
                        Button("Delete All", role: .destructive) { history.remove() }
                    }
            }
            Section("Privacy") {
                Text("Feature switches do not revoke macOS permissions. No Accessibility, Input Monitoring or Full Disk Access required.")
                Button("Open System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }.formStyle(.grouped).frame(width: 540, height: 610)
    }
}
