import SwiftUI

struct PreferencesView: View {
    @Bindable var model: PaletteModel

    var body: some View {
        @Bindable var index = model.index
        Form {
            Section("General") {
                Picker("Global shortcut", selection: Binding(get: { model.shortcut }, set: { model.changeShortcut($0) })) {
                    ForEach(Shortcut.allCases, id: \.self) { Text($0.rawValue) }
                }
                if !model.shortcutActive {
                    Text("Shortcut unavailable. Try another combination.").foregroundStyle(.orange)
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
        }.formStyle(.grouped).frame(width: 540, height: 550)
    }
}
