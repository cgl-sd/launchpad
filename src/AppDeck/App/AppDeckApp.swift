import AppKit
import SwiftUI

@main
@MainActor
enum AppDeckApp {
    static func main() {
        if let command = LoginItemCommand.requested(from: CommandLine.arguments) {
            exit(LoginItemCommand.run(command))
        }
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
    private var hotkey: GlobalHotkey?
    private lazy var settings = SettingsController(store: deck.store) { [weak self] shortcut in
        self?.setShortcut(shortcut) ?? false
    }
    private var cornerTimer: Timer?
    private var arrivedAtCorner: Date?
    private var triggeredCorner = false
    private var launchedAsLoginItem = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        launchedAsLoginItem = LaunchOrigin.launchedAsLoginItem
        deck.store.startCatalog()
        if let iconURL = Bundle.main.url(forResource: "Launchpad", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        installAppMenu()
        UpdateChecker.shared.start()
        let hotkey = GlobalHotkey(shortcut: deck.store.options.shortcut) { [weak self] in
            guard let self, !self.settings.isRecordingShortcut else { return }
            self.deck.toggle()
        }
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
        // A login-item launch only primes the app for the hotkey, hot corner
        // and Dock icon. Showing a full-screen launcher here would steal focus
        // from the login session and usually be dismissed immediately.
        if !launchedAsLoginItem { deck.show() }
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

    private func presentSettings(section: SettingsDestination?) {
        deck.showSettings(settings, section: section)
    }

    private func restart() {
        let bundleURL = Bundle.main.bundleURL
        deck.dismiss(reactivatePrevious: false, animated: false)
        // The replacement process registers the global hotkey while this one
        // is still finishing termination. Release it first so the new instance
        // keeps the user's shortcut instead of silently falling back.
        hotkey?.suspend()
        cornerTimer?.invalidate()
        cornerTimer = nil
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { @Sendable [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                guard let error else {
                    NSApp.terminate(nil)
                    return
                }
                // The replacement never started: restore this instance instead
                // of quitting and leaving the user with no running launcher.
                if self.hotkey?.change(to: self.deck.store.options.shortcut) != true {
                    _ = self.hotkey?.change(to: nil)
                }
                self.deck.store.shortcutLabel = self.hotkey?.label
                self.updateCornerTimer()
                self.deck.show()
                let alert = NSAlert()
                alert.messageText = String(localized: "Couldn’t restart Launchpad.")
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: String(localized: "OK"))
                alert.runModal()
            }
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
