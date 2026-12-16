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
        deck.store.startCatalog()
        if let iconURL = Bundle.main.url(forResource: "Launchpad", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        installAppMenu()
        installStatusItem()
        let hotkey = GlobalHotkey(shortcut: deck.store.options.shortcut) { [weak self] in self?.deck.toggle() }
        self.hotkey = hotkey
        deck.store.shortcutLabel = hotkey.label
        deck.store.showSettings = { [weak self] section in self?.presentSettings(section: section) }
        deck.store.restart = { [weak self] in self?.restart() }
        deck.store.hotCornerChanged = { [weak self] in self?.updateCornerTimer() }

        NotificationCenter.default.addObserver(
            self, selector: #selector(showLauncher),
            name: .reopenForLaunchError, object: nil
        )
        updateCornerTimer()
        deck.show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        deck.show()
        return false
    }

    func applicationDidResignActive(_ notification: Notification) {
        deck.dismiss(reactivatePrevious: false, animated: false)
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        deck.updateVisibleScreen()
    }

    func applicationWillTerminate(_ notification: Notification) {
        deck.dismiss(reactivatePrevious: false, animated: false)
        hotkey?.unregister()
        cornerTimer?.invalidate()
    }

    @objc private func showLauncher() { deck.show() }
    @objc private func showSettings() {
        presentSettings(section: nil)
    }

    private func presentSettings(section: SettingsSection?) {
        deck.dismiss(reactivatePrevious: false, animated: false)
        settings.show(section: section)
    }

    private func restart() {
        let bundleURL = Bundle.main.bundleURL
        deck.dismiss(reactivatePrevious: false, animated: false)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { @Sendable _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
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

    private func updateCornerTimer() {
        cornerTimer?.invalidate()
        cornerTimer = nil
        arrivedAtCorner = nil
        triggeredCorner = false
        guard deck.store.options.corner != .off else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkHotCorner() }
        }
        timer.tolerance = 0.04
        cornerTimer = timer
    }

    private func checkHotCorner() {
        let corner = deck.store.options.corner
        let pointer = NSEvent.mouseLocation
        guard corner != .off,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }),
              corner.contains(pointer, in: screen.frame) else {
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
            accessibilityDescription: "Launchpad"
        )
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = "Launchpad"
        let menu = NSMenu()
        let show = menu.addItem(withTitle: String(localized: "Show Launchpad"), action: #selector(showLauncher), keyEquivalent: "")
        show.target = self
        let preferences = menu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: "")
        preferences.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "Quit Launchpad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    private func installAppMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Launchpad")
        let settings = appMenu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Quit Launchpad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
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
