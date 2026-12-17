import Carbon
import Foundation

@MainActor
final class GlobalHotkey {
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private let action: @MainActor () -> Void
    private(set) var label: String?

    init(shortcut: DeckShortcut?, action: @escaping @MainActor () -> Void) {
        self.action = action
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let result = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var identifier = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
                )
                guard status == noErr, identifier.signature == 0x4445434B, identifier.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let hotkey = Unmanaged<GlobalHotkey>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { hotkey.action() }
                return noErr
            },
            1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard result == noErr else { return }

        if let shortcut, register(shortcut) { return }
        _ = registerDefault()
    }

    func change(to shortcut: DeckShortcut?) -> Bool {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
        label = nil
        if let shortcut { return register(shortcut) }
        return registerDefault()
    }

    private func registerDefault() -> Bool {
        for (modifiers, label) in [(controlKey | optionKey, "⌃⌥ Space"), (controlKey | shiftKey, "⌃⇧ Space")] {
            if register(DeckShortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(modifiers), label: label)) {
                return true
            }
        }
        return false
    }

    private func register(_ shortcut: DeckShortcut) -> Bool {
        guard handler != nil else { return false }
        let id = EventHotKeyID(signature: 0x4445434B, id: 1)
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &registration)
        if status == noErr { label = shortcut.label }
        return status == noErr
    }

    func unregister() {
        suspend()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    /// Releases only the Carbon registration so a replacement instance can
    /// claim the same shortcut while this instance is still terminating.
    func suspend() {
        if let registration { UnregisterEventHotKey(registration) }
        registration = nil
    }
}
