import AppKit
import Carbon
import SwiftUI

@MainActor
final class SettingsController: NSObject, NSWindowDelegate {
    private let store: DeckStore
    private let setShortcut: (DeckShortcut?) -> Bool
    private var window: NSWindow?
    private var eventMonitor: Any?
    private let recording = ShortcutRecording()

    init(store: DeckStore, setShortcut: @escaping (DeckShortcut?) -> Bool) {
        self.store = store
        self.setShortcut = setShortcut
    }

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 580, height: 590),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: true
            )
            window.title = String(localized: "Launchpad Settings")
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: SettingsView(
                store: store,
                recording: recording,
                startRecording: { [weak self] in self?.beginRecording() },
                resetShortcut: { [weak self] in self?.resetShortcut() }
            ))
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { stopRecording() }
    func windowDidResignKey(_ notification: Notification) { stopRecording() }

    private func beginRecording() {
        stopRecording()
        recording.error = nil
        recording.active = true
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.capture(event)
        }
    }

    private func stopRecording() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
            self.eventMonitor = nil
        }
        recording.active = false
    }

    private func resetShortcut() {
        stopRecording()
        recording.error = setShortcut(nil) ? nil : String(localized: "The default shortcut is unavailable.")
    }

    private func capture(_ event: NSEvent) -> NSEvent? {
        guard window?.isKeyWindow == true else { return event }
        if Int(event.keyCode) == kVK_Escape {
            stopRecording()
            return nil
        }
        let flags = event.modifierFlags
        let modifiers: [(NSEvent.ModifierFlags, Int, String)] = [
            (.control, controlKey, "⌃"), (.option, optionKey, "⌥"),
            (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")
        ]
        let pressed = modifiers.filter { flags.contains($0.0) }
        let functionKeys = [
            kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
            kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20
        ]
        let key = Int(event.keyCode)
        let title: String
        if let index = functionKeys.firstIndex(of: key) {
            title = "F\(index + 1)"
        } else {
            guard !flags.intersection([.control, .command, .option]).isEmpty,
                  let characters = event.charactersIgnoringModifiers,
                  let first = characters.first, first.isASCII && (first.isLetter || first.isNumber || first == " ") else {
                recording.error = String(localized: "Use a function key or add a modifier to a letter or number.")
                return nil
            }
            title = first == " " ? "Space" : characters.uppercased()
        }
        let shortcut = DeckShortcut(
            keyCode: UInt32(key),
            modifiers: UInt32(pressed.reduce(0) { $0 | $1.1 }),
            label: pressed.map(\.2).joined() + (pressed.isEmpty ? "" : " ") + title
        )
        if setShortcut(shortcut) {
            recording.error = nil
            stopRecording()
        } else {
            recording.error = String(localized: "This shortcut is already in use.")
        }
        return nil
    }
}
