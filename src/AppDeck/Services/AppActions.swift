import AppKit

@MainActor
enum AppActions {
    private static func dialog(_ app: InstalledApp, title: String) -> NSAlert {
        let alert = NSAlert()
        alert.icon = NSWorkspace.shared.icon(forFile: app.url.path)
        alert.messageText = title
        alert.window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        return alert
    }

    static func rename(_ app: InstalledApp, store: DeckStore) {
        let alert = dialog(app, title: String(localized: "Rename in Launchpad"))
        alert.informativeText = String(localized: "Leave blank to restore the original name.")
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 270, height: 24))
        field.stringValue = store.displayName(for: .app(app))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: String(localized: "Rename"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            store.renameApp(app, to: field.stringValue)
        }
    }

    static func showInfo(_ app: InstalledApp) {
        let bundle = Bundle(url: app.url)
        let version = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let alert = dialog(app, title: app.name)
        alert.informativeText = [version, bundle?.bundleIdentifier, app.url.path].compactMap { $0 }.joined(separator: "\n")
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Show in Finder"))
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([app.url])
        }
    }

    static func canTrash(_ app: InstalledApp) -> Bool {
        let url = app.url.standardizedFileURL
        let path = url.resolvingSymlinksInPath().path
        return url.pathExtension == "app" && !path.hasPrefix("/System/")
            && path != Bundle.main.bundleURL.resolvingSymlinksInPath().path
            && (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
    }

    static func confirmTrash(_ app: InstalledApp, store: DeckStore) {
        guard canTrash(app) else { return }
        let alert = dialog(app, title: String(localized: "Move \(app.name) to the Trash?"))
        alert.informativeText = app.url.path + "\n\n" + String(localized: "Only the application will be moved. Its data will be kept.")
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Move to Trash")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn, canTrash(app) else { return }
        do {
            try FileManager.default.trashItem(at: app.url, resultingItemURL: nil)
            store.clearSelection()
            store.refresh(force: true)
        } catch {
            dialog(app, title: error.localizedDescription).runModal()
        }
    }

    static func adding(_ app: InstalledApp, to tiles: [[String: Any]]) -> [[String: Any]]? {
        let url = app.url.standardizedFileURL
        let bundleID = Bundle(url: url)?.bundleIdentifier
        for tile in tiles {
            guard let data = tile["tile-data"] as? [String: Any] else { continue }
            let file = data["file-data"] as? [String: Any]
            let path = (file?["_CFURLString"] as? String).flatMap(URL.init(string:))?.standardizedFileURL.path
            if path == url.path || (bundleID != nil && data["bundle-identifier"] as? String == bundleID) {
                return nil
            }
        }
        let data: [String: Any] = ["file-data": ["_CFURLString": url.absoluteString, "_CFURLStringType": 15],
                                   "file-label": app.name, "file-type": 41]
        return tiles + [["tile-type": "file-tile", "tile-data": data]]
    }

    static func addToDock(_ app: InstalledApp) {
        let domain = "com.apple.dock" as CFString
        let key = "persistent-apps" as CFString
        guard CFPreferencesAppSynchronize(domain),
              let current = CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] else {
            dialog(app, title: String(localized: "Could not update the Dock.")).runModal()
            return
        }
        guard let tiles = adding(app, to: current) else {
            dialog(app, title: String(localized: "Already in the Dock")).runModal()
            return
        }
        CFPreferencesSetAppValue(key, tiles as CFArray, domain)
        guard CFPreferencesAppSynchronize(domain) else {
            dialog(app, title: String(localized: "Could not update the Dock.")).runModal()
            return
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.apple.dock.prefchanged"), object: nil, userInfo: nil, deliverImmediately: true
        )
    }
}
