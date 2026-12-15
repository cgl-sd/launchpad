import AppKit
import SwiftUI

@main
@MainActor
enum AppDeckApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let deck = DeckWindowController()
    private var statusItem: NSStatusItem?
    private var hotkey: GlobalHotkey?
    private lazy var settings = SettingsController(store: deck.store) { [weak self] shortcut in
        self?.setShortcut(shortcut) ?? false
    }
    private var cornerTimer: Timer?
    private var arrivedAtCorner: Date?
    private var triggeredCorner = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installAppMenu()
        installStatusItem()
        let hotkey = GlobalHotkey(shortcut: deck.store.options.shortcut) { [weak self] in self?.deck.toggle() }
        self.hotkey = hotkey
        deck.store.shortcutLabel = hotkey.label
        deck.store.showSettings = { [weak self] in self?.showSettings() }

        NotificationCenter.default.addObserver(
            self, selector: #selector(showLauncher),
            name: .reopenForLaunchError, object: nil
        )
        cornerTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHotCorner() }
        }
        deck.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        deck.show()
        return false
    }

    func applicationDidResignActive(_ notification: Notification) {
        deck.dismiss(reactivatePrevious: false)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        deck.fitScreen()
    }

    func applicationWillTerminate(_ notification: Notification) {
        deck.dismiss(reactivatePrevious: false)
        hotkey?.unregister()
        cornerTimer?.invalidate()
    }

    @objc private func showLauncher() { deck.show() }
    @objc private func showSettings() {
        deck.dismiss(reactivatePrevious: false)
        settings.show()
    }

    private func setShortcut(_ shortcut: DeckShortcut?) -> Bool {
        guard let hotkey else { return false }
        if hotkey.change(to: shortcut) {
            deck.store.options.shortcut = shortcut
            deck.store.shortcutLabel = hotkey.label
            return true
        }
        _ = hotkey.change(to: deck.store.options.shortcut) || hotkey.change(to: nil)
        deck.store.shortcutLabel = hotkey.label
        return false
    }

    private func checkHotCorner() {
        let corner = deck.store.options.corner
        guard corner != .off,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }),
              corner.contains(NSEvent.mouseLocation, in: screen.frame) else {
            arrivedAtCorner = nil
            triggeredCorner = false
            return
        }
        guard !triggeredCorner else { return }
        if let arrivedAtCorner {
            if Date().timeIntervalSince(arrivedAtCorner) >= 0.38 {
                triggeredCorner = true
                deck.show()
            }
        } else {
            arrivedAtCorner = Date()
        }
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = NSImage(
            systemSymbolName: "square.grid.3x3",
            accessibilityDescription: "AppDeck"
        )
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "AppDeck"
        let menu = NSMenu()
        let show = menu.addItem(withTitle: String(localized: "Show AppDeck"), action: #selector(showLauncher), keyEquivalent: "")
        show.target = self
        let preferences = menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: "")
        preferences.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit AppDeck"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func installAppMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "AppDeck")
        let settings = appMenu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Quit AppDeck"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: String(localized: "Edit"))
        for (title, action, key) in [
            (String(localized: "Cut"), "cut:", "x"),
            (String(localized: "Copy"), "copy:", "c"),
            (String(localized: "Paste"), "paste:", "v"),
            (String(localized: "Select All"), "selectAll:", "a")
        ] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        editItem.submenu = edit
        menu.addItem(editItem)
        NSApp.mainMenu = menu
    }
}
