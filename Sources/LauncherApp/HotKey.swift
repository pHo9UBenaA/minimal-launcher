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
    private var registration: EventHotKeyRef?
    var toggle: () -> Void = {}
    private var handler: EventHandlerRef?

    init() {
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { key.toggle() }
            return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    isolated deinit {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
    }

    func register(_ shortcut: Shortcut) -> Bool {
        guard handler != nil else { return false }
        let id = EventHotKeyID(signature: 0x50414C54, id: 1)
        var replacement: EventHotKeyRef?
        guard RegisterEventHotKey(UInt32(kVK_Space), shortcut.modifiers, id,
                                  GetApplicationEventTarget(), 0, &replacement) == noErr else { return false }
        if let registration { UnregisterEventHotKey(registration) }
        registration = replacement
        return true
    }
}
