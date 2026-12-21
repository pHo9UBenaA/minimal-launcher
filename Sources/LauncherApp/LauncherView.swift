import SwiftUI
import LauncherCore

struct LauncherView: View {
    @Bindable var model: LauncherModel
    let searchField: NSTextField

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if model.history.visible {
                    Button { model.back() } label: { Image(systemName: "arrow.left") }
                        .buttonStyle(.plain).help("Back (Esc)")
                } else { Image(systemName: "magnifyingglass").foregroundStyle(.secondary) }
                SearchField(field: searchField, model: model)
                Button { model.showSettings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Settings (⌘,)")
            }
            .font(.system(size: 19)).padding(.horizontal, 20).frame(height: 64)
            Divider()
            results.overlay(alignment: .bottomTrailing) {
                if model.actionsVisible {
                    actions.background(.thickMaterial, in: .rect(cornerRadius: 12))
                        .shadow(color: .black.opacity(0.22), radius: 12, y: 3).padding(10)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "command.square.fill").font(.title3)
                Text(model.message ?? "Minimal Launcher").lineLimit(1)
                Spacer()
                if let current = model.current {
                    Text(current.action.verb).foregroundStyle(.primary)
                    key("↩")
                    Divider().frame(height: 15)
                }
                Button { model.actionsVisible.toggle() } label: { HStack { Text("Actions"); key("⌘ K") } }
                    .buttonStyle(.plain).keyboardShortcut("k")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 42).background(.primary.opacity(0.035))
        }
        .frame(width: 680, height: 448)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.14)))
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text(model.history.visible ? "Clipboard History" : (model.query.isEmpty ? "Suggestions" : "Results"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(8)
                    ForEach(model.results.enumerated(), id: \.offset) { index, item in
                        Button {
                            guard model.results.indices.contains(index), model.results[index].action == item.action else { return }
                            model.selection = index
                            model.perform()
                        } label: {
                            HStack(spacing: 12) {
                                item.action.icon.frame(width: 24, height: 24)
                                Text(item.title).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(item.action.detail).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .padding(.horizontal, 12).frame(height: 40)
                            .background(.primary.opacity(model.selection == index ? 0.10 : 0), in: .rect(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).id(index)
                        .accessibilityAddTraits(model.selection == index ? .isSelected : [])
                    }
                }.padding(8)
            }
            .onChange(of: model.selection) { _, index in proxy.scrollTo(index) }
            .onChange(of: model.query) { proxy.scrollTo(0, anchor: .top) }
            .overlay {
                if model.results.isEmpty && !model.searching {
                    ContentUnavailableView("No Results", systemImage: "magnifyingglass")
                }
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let current = model.current {
                Button(current.action.verb) { model.perform() }
            }
            if model.history.visible {
                Button("Delete Entry    ⌘⌫") { model.actionsVisible = false; model.deleteSelection() }
            }
            Button("Settings…    ⌘,") { model.showSettings() }
        }.buttonStyle(.plain).padding().frame(minWidth: 180, alignment: .leading)
    }

    private func key(_ label: String) -> some View {
        Text(label).padding(.horizontal, 5).padding(.vertical, 2)
            .background(.primary.opacity(0.09), in: .rect(cornerRadius: 4))
    }
}

private struct SearchField: NSViewRepresentable {
    let field: NSTextField
    let model: LauncherModel

    func makeCoordinator() -> Coordinator { Coordinator(model) }

    func makeNSView(context: Context) -> NSTextField {
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 19)
        field.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.placeholderString = model.history.visible ? "Search Clipboard History…" : "Search for apps and commands…"
        if field.stringValue != model.query { field.stringValue = model.query }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: LauncherModel
        init(_ model: LauncherModel) { self.model = model }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            model.query = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            model.perform()
            return true
        }
    }
}

private extension Action {
    var verb: String {
        switch self {
        case .copy: "Copy"
        case .web: "Search"
        default: "Open"
        }
    }

    var detail: String {
        switch self {
        case .application: "Application"
        case .directory(let url): url.deletingLastPathComponent().path
        case .copy: "Text"
        case .web: "Google"
        default: "Command"
        }
    }

    @MainActor @ViewBuilder var icon: some View {
        switch self {
        case .application(let url): Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        case .directory: Image(systemName: "folder.fill").foregroundStyle(.blue).font(.title2)
        case .clipboard, .copy: Image(systemName: "clipboard").foregroundStyle(.orange)
        case .settings: Image(systemName: "gearshape.fill").font(.title2)
        case .web(let isPrivate): Image(systemName: isPrivate ? "eyeglasses" : "globe").foregroundStyle(.blue)
        }
    }
}
