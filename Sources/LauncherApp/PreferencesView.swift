import ServiceManagement
import SwiftUI
import LauncherCore

struct PreferencesView: View {
    @Bindable var model: LauncherModel
    @State private var confirmClear = false
    @State private var loginItem = LoginItemSetting(service: SMAppService.mainApp)

    var body: some View {
        @Bindable var index = model.index
        @Bindable var history = model.history
        Form {
            Section("General") {
                Toggle("Launch at Login", isOn: Binding(
                    get: { loginItem.enabled }, set: { loginItem.setEnabled($0) }
                ))
                .disabled(loginItem.needsApproval)
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
                    guard (notification.object as? NSWindow)?.isKeyWindow == true,
                          notification.object as? LauncherPanel == nil else { return }
                    loginItem.refresh()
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
                Toggle("Directories", isOn: $index.directoriesEnabled)
                if model.index.directoriesEnabled {
                    Picker("Open folders with", selection: $model.opener) {
                        ForEach(directoryOpeners) { Text($0.label).tag($0.id) }
                    }
                    ForEach(model.index.roots, id: \.self) { root in
                        HStack {
                            Text(root.path).truncationMode(.middle).lineLimit(1)
                            Spacer()
                            Button("Remove") { model.index.remove(root) }
                        }
                    }
                    Button("Add Search Folder…") { model.index.addFolder() }
                    Text("Read-only access to selected folders. Hidden folders, links and packages are excluded.")
                        .font(.caption).foregroundStyle(.secondary)
                    if let warning = model.index.warning { Text(warning).foregroundStyle(.orange) }
                }
                Button("Refresh Index") { model.index.reloadApps(); model.index.reloadFolders() }
            }
            Section("Web search") {
                Toggle("Search Google", isOn: $model.webEnabled)
                if model.webEnabled {
                    Picker("Browser", selection: $model.browserID) {
                        ForEach(browsers) { Text($0.label).tag($0.id) }
                    }
                    if model.browser?.supportsPrivateSearch == true {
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
                LabeledContent("Pasteboard access", value: history.policy)
                if let problem = history.problem { Text(problem).foregroundStyle(.orange) }
                Button("Clear History…", role: .destructive) { confirmClear = true }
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
