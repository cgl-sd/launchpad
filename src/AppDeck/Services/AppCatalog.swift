import AppKit

enum AppCatalog {
    static func scan(extraFolders: [URL] = []) -> [InstalledApp] {
        let homeApplications = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
        let roots = [
            homeApplications.path,
            "/Applications",
            "/System/Applications",
            "/System/Library/CoreServices/Applications",
            "/System/Cryptexes/App/System/Applications"
        ]
        var apps: [String: InstalledApp] = [:]
        let ownID = Bundle.main.bundleIdentifier

        for rootURL in roots.map({ URL(fileURLWithPath: $0, isDirectory: true) }) + extraFolders {
            guard let entries = FileManager.default.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .addedToDirectoryDateKey, .creationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }

            for case let url as URL in entries {
                guard url.pathExtension.lowercased() == "app" else { continue }
                entries.skipDescendants()
                guard let bundle = Bundle(url: url), bundle.executableURL != nil,
                      (bundle.infoDictionary?["LSBackgroundOnly"] as? Bool) != true else { continue }

                let bundleID = bundle.bundleIdentifier
                guard bundleID == nil || bundleID != ownID else { continue }
                let id = bundleID.map { "bundle:" + $0 } ?? "path:" + url.path
                guard apps[id] == nil else { continue }

                let filename = url.deletingPathExtension().lastPathComponent
                let names = [
                    bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String,
                    bundle.localizedInfoDictionary?["CFBundleName"] as? String,
                    bundle.infoDictionary?["CFBundleDisplayName"] as? String,
                    filename
                ]
                let name = names.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty }) ?? url.lastPathComponent
                let latin = name.applyingTransform(.toLatin, reverse: false)?
                    .folding(options: .diacriticInsensitive, locale: .current) ?? name
                let compactLatin = latin.filter { !$0.isWhitespace }
                let initials = String(latin.split(whereSeparator: \.isWhitespace).compactMap(\.first))

                let dates = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
                apps[id] = InstalledApp(
                    id: id, name: name, url: url,
                    searchTerms: [filename, latin, compactLatin, initials, bundleID ?? ""],
                    added: dates?.addedToDirectoryDate ?? dates?.creationDate ?? .distantPast
                )
            }
        }
        return apps.values.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }
}

@MainActor
enum AppIcons {
    private static let cache = NSCache<NSURL, NSImage>()

    static func image(for app: InstalledApp) -> NSImage {
        let key = app.url as NSURL
        if let image = cache.object(forKey: key) { return image }
        let image = NSWorkspace.shared.icon(forFile: app.url.path)
        cache.setObject(image, forKey: key)
        return image
    }
}
