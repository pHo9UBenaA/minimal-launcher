import Accessibility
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
                    .fixedSize(horizontal: false, vertical: true)
                Button { model.showSettings() } label: { Image(systemName: "gearshape") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Settings (⌘,)")
            }
            .font(.system(size: 17)).padding(.horizontal, 20).frame(height: 52, alignment: .center)
            Divider()
            results.overlay(alignment: .bottomTrailing) {
                if model.actionsVisible {
                    actions.paletteSurface()
                        .shadow(color: .black.opacity(0.22), radius: 12, y: 3).padding(10)
                }
            }
            Divider()
            HStack(spacing: 10) {
                Image(systemName: "command.square.fill").font(.title3)
                Text(model.history.warning ?? model.message ?? "Minimal Launcher").lineLimit(1)
                Spacer()
                if model.searching {
                    Text("Searching…")
                } else if let current = model.current {
                    Text(current.action.verb).foregroundStyle(.primary)
                    shortcut("↩")
                    Divider().frame(height: 15)
                }
                Button { model.actionsVisible.toggle() } label: { HStack { Text("Actions"); shortcut("⌘", "K") } }
                    .buttonStyle(.plain).keyboardShortcut("k")
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 16).frame(height: 42).background(.primary.opacity(0.035))
        }
        .frame(width: 680, height: 448)
        .paletteSurface()
    }

    private var results: some View {
        let displayed = model.revision
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    Text(model.history.visible ? "Clipboard History" : (model.query.isEmpty ? "Suggestions" : "Results"))
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(8)
                        .id("heading")
                    ForEach(model.results.enumerated(), id: \.element.action) { index, item in
                        Button {
                            model.activateRow(index, revision: displayed)
                        } label: {
                            HStack(spacing: 12) {
                                item.action.icon.frame(width: 24, height: 24)
                                Text(model.history.visible && model.history.masked ? "Hidden entry \(index + 1)" : item.title)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(item.action.detail).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            .paletteRow(highlighted: !model.searching && model.selection == index)
                        }
                        .buttonStyle(.plain).id(item.action)
                        .disabled(model.searching)
                        .onAppear {
                            if model.history.visible && index == model.results.count - 1 { model.history.requestAll() }
                        }
                        .accessibilityAddTraits(!model.searching && model.selection == index ? .isSelected : [])
                    }
                }.padding(8)
            }
            .onChange(of: model.searching ? nil : model.current?.action) { _, action in
                guard !model.searching else { return }
                interactions.emitEvent("Selection updated")
                if NSWorkspace.shared.isVoiceOverEnabled, model.selection >= 0 {
                    AccessibilityNotification.Announcement("Result \(model.selection + 1) of \(model.results.count)").post()
                }
                if model.selection <= 0 { proxy.scrollTo("heading", anchor: .top) }
                else if let action { proxy.scrollTo(action) }
            }
            .overlay {
                if !model.history.visible && model.results.isEmpty && (model.index.indexingApps || model.index.indexingFolders) {
                    ProgressView("Indexing…")
                } else if model.results.isEmpty && !model.searching {
                    ContentUnavailableView(model.history.visible && model.history.problem != nil ? "History Unavailable" : "No Results", systemImage: "magnifyingglass")
                }
            }
        }
    }

    private var actions: some View {
        let displayed = model.revision
        return VStack(alignment: .leading, spacing: 2) {
            Text("Actions").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(8)
            if let current = model.current, !model.searching {
                Button {
                    if model.revision == displayed && model.current?.action == current.action { model.performMenu(.primary) }
                } label: {
                    HStack { Text(current.action.verb); Spacer(); shortcut("↩") }
                }.buttonStyle(ActionRowStyle(selected: model.menuSelection == .primary))
                if model.history.visible {
                    Button {
                        if model.revision == displayed && model.current?.action == current.action { model.performMenu(.delete) }
                    } label: {
                        HStack { Text("Delete Entry"); Spacer(); shortcut("⌘", "⇧", "⌫") }
                    }.buttonStyle(ActionRowStyle(selected: model.menuSelection == .delete))
                }
            }
            Button { model.performMenu(.settings) } label: {
                HStack { Text("Settings…"); Spacer(); shortcut("⌘", ",") }
            }.buttonStyle(ActionRowStyle(selected: model.menuSelection == .settings))
        }
        .padding(8).frame(width: 240)
    }

    private func shortcut(_ keys: String...) -> some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(.primary.opacity(0.09), in: .rect(cornerRadius: 4))
            }
        }
    }
}

private struct ActionRowStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.paletteRow(highlighted: selected || hovered || configuration.isPressed)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { hovered = $0 }
    }
}

private extension View {
    func paletteSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        return background(.regularMaterial).clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.14)))
    }

    func paletteRow(highlighted: Bool) -> some View {
        padding(.horizontal, 12).frame(height: 40)
            .background(.primary.opacity(highlighted ? 0.10 : 0), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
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
        field.font = .systemFont(ofSize: 17)
        field.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        field.placeholderString = model.history.visible ? "Search Clipboard History…" : "Search for apps and commands…"
        guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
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
            guard !textView.hasMarkedText(), NSApp.currentEvent?.modifierFlags.contains(.command) != true,
                  selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            model.perform()
            return true
        }
    }
}

@MainActor private enum AppIcons {
    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    static func icon(for url: URL) -> NSImage {
        if let icon = cache.object(forKey: url as NSURL) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: url as NSURL)
        return icon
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
        case .application(let url): url.deletingLastPathComponent().path
        case .directory(let url): url.deletingLastPathComponent().path
        case .copy: "Text"
        case .web: "Google"
        default: "Command"
        }
    }

    @MainActor @ViewBuilder var icon: some View {
        switch self {
        case .application(let url): Image(nsImage: AppIcons.icon(for: url)).resizable()
        case .directory: Image(systemName: "folder.fill").foregroundStyle(.blue).font(.title2)
        case .clipboard, .copy: Image(systemName: "clipboard").foregroundStyle(.orange)
        case .settings: Image(systemName: "gearshape.fill").font(.title2)
        case .web(let isPrivate): Image(systemName: isPrivate ? "eyeglasses" : "globe").foregroundStyle(.blue)
        }
    }
}
