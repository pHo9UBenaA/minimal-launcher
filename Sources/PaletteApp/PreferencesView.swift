import SwiftUI

struct PreferencesView: View {
    @Bindable var model: PaletteModel

    var body: some View {
        Form {
            Section("General") {
                Picker("Global shortcut", selection: Binding(get: { model.shortcut }, set: { model.changeShortcut($0) })) {
                    ForEach(Shortcut.allCases, id: \.self) { Text($0.rawValue) }
                }
                if !model.shortcutActive {
                    Text("Shortcut unavailable. Try another combination.").foregroundStyle(.orange)
                }
            }
        }.formStyle(.grouped).frame(width: 540, height: 550)
    }
}
