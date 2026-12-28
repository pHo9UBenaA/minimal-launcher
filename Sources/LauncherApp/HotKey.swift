import Carbon.HIToolbox
import Foundation

enum Shortcut: String, CaseIterable {
    case option = "⌥ Space"
    case controlOption = "⌃ ⌥ Space"
    case command = "⌘ Space"

    init(savedValue: String?) {
        self = savedValue.flatMap(Shortcut.init(rawValue:)) ?? .command
    }

    var modifiers: UInt32 {
        switch self {
        case .option: UInt32(optionKey)
        case .controlOption: UInt32(controlKey | optionKey)
        case .command: UInt32(cmdKey)
        }
    }
}

@MainActor
final class HotKey {
    typealias Release = @MainActor () -> Void
    typealias Reserve = @MainActor (Shortcut) -> Release?
    private let reserve: Reserve
    private var release: Release?
    private var current: Shortcut?
    var toggle: () -> Void = {}
    private var handler: EventHandlerRef?

    init(reserve: @escaping Reserve = HotKey.reserveSpace) {
        self.reserve = reserve
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            var id = EventHotKeyID()
            guard let context, let event,
                  GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == 0x50414C54, id.id == 1 else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { key.toggle() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        release?()
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil else { return false }
        if shortcut == current { return true }
        guard let replacement = reserve(shortcut) else { return false }
        release?()
        release = replacement
        current = shortcut
        return true
    }

    private static func reserveSpace(_ shortcut: Shortcut) -> Release? {
        let id = EventHotKeyID(signature: 0x50414C54, id: 1)
        var registration: EventHotKeyRef?
        guard RegisterEventHotKey(UInt32(kVK_Space), shortcut.modifiers, id,
                                  GetApplicationEventTarget(), 0, &registration) == noErr, let registration else { return nil }
        return { UnregisterEventHotKey(registration) }
    }
}
