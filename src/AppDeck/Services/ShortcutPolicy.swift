import AppKit

/// Rejects combinations that the app menu or standard text editing already
/// uses, so a global shortcut cannot make ⌘Q/⌘W or undo/copy/paste unreachable.
enum ShortcutPolicy {
    private static let reservedCommandCharacters: Set<Character> = [
        "q", "w", "h", "m", ",", "a", "z", "c", "v", "x", "f"
    ]

    static func isReserved(modifiers: NSEvent.ModifierFlags, characters: String?) -> Bool {
        let pressed = modifiers.intersection([.command, .option, .control, .shift])
        guard pressed == .command,
              let first = characters?.lowercased().first else { return false }
        return reservedCommandCharacters.contains(first)
    }
}
