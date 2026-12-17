import AppKit
import ImageIO
import SwiftUI

enum AppCatalog {
    // Only a startup snapshot. Every launch still reconciles against the disk.
    private struct Snapshot: Codable {
        let locale: String
        let sources: [URL]
        let apps: [InstalledApp]
    }

    private static var cacheURL: URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return URL.cachesDirectory.appending(path: id).appending(path: "catalog-v1.json")
    }

    static func cachedApps(sources: [URL]) -> [InstalledApp]? {
        guard let url = cacheURL, let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
              snapshot.locale == Locale.current.identifier, snapshot.sources == sources,
              Set(snapshot.apps.map(\.id)).count == snapshot.apps.count,
              snapshot.apps.allSatisfy({ $0.url.isFileURL && $0.url.pathExtension.lowercased() == "app" })
        else { return nil }
        return snapshot.apps
    }

    private static let saveQueue = DispatchQueue(label: "com.cgl.appdeck.catalog-cache", qos: .utility)

    static func save(_ apps: [InstalledApp], sources: [URL]) {
        write(apps, sources: sources, locale: Locale.current.identifier)
    }

    /// Serial writes keep the last completed scan as the cache winner even
    /// when two scans finish close together.
    static func saveInBackground(_ apps: [InstalledApp], sources: [URL]) {
        let locale = Locale.current.identifier
        saveQueue.async {
            write(apps, sources: sources, locale: locale)
        }
    }

    private static func write(_ apps: [InstalledApp], sources: [URL], locale: String) {
        guard let url = cacheURL else { return }
        let snapshot = Snapshot(locale: locale, sources: sources, apps: apps)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
    }

    struct ScanOutcome: Sendable {
        let apps: [InstalledApp]
        let isComplete: Bool
        let unavailableSources: [URL]
    }

    static func scan(extraFolders: [URL] = []) -> [InstalledApp] {
        scanOutcome(extraFolders: extraFolders).apps
    }

    static func scanOutcome(extraFolders: [URL] = []) -> ScanOutcome {
        let homeApplications = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
        let standardRoots = [
            homeApplications.path, "/Applications", "/System/Applications",
            "/System/Library/CoreServices/Applications", "/System/Cryptexes/App/System/Applications"
        ].map { URL(fileURLWithPath: $0, isDirectory: true) }
        var apps: [String: InstalledApp] = [:]
        var unavailableSources: [URL] = []
        let ownID = Bundle.main.bundleIdentifier
        var isComplete = true

        for (index, rootURL) in (standardRoots + extraFolders).enumerated() {
            let isExtraSource = index >= standardRoots.count
            var isDirectory: ObjCBool = false
            if !FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) {
                if isExtraSource {
                    isComplete = false
                    unavailableSources.append(rootURL)
                }
                continue
            }
            guard isDirectory.boolValue else {
                if isExtraSource {
                    isComplete = false
                    unavailableSources.append(rootURL)
                }
                continue
            }
            var enumerationFailed = false
            guard let entries = FileManager.default.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .addedToDirectoryDateKey, .creationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    enumerationFailed = true
                    return true
                }
            ) else {
                isComplete = false
                unavailableSources.append(rootURL)
                continue
            }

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
                    added: dates?.addedToDirectoryDate ?? dates?.creationDate ?? .distantPast,
                    iconURL: bundleIcon(in: bundle),
                    category: AppCategory.classify(
                        bundleID: bundleID, filename: filename,
                        declared: bundle.infoDictionary?["LSApplicationCategoryType"] as? String
                    )
                )
            }
            if enumerationFailed {
                isComplete = false
                unavailableSources.append(rootURL)
            }
        }
        let sorted = apps.values.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
        return ScanOutcome(apps: sorted, isComplete: isComplete, unavailableSources: unavailableSources)
    }

    private static func bundleIcon(in bundle: Bundle) -> URL? {
        guard let name = bundle.infoDictionary?["CFBundleIconFile"] as? String,
              !name.isEmpty else { return nil }
        return bundle.url(forResource: (name as NSString).deletingPathExtension,
                          withExtension: (name as NSString).pathExtension.isEmpty ? "icns" : (name as NSString).pathExtension)
    }
}

enum AppIcons {
    // NSCache supports concurrent reads and writes. Only immutable CGImages
    // cross threads. Each decoding call owns its image and drawing contexts.
    private final class ImageCache: NSCache<NSString, CGImage>, @unchecked Sendable {}
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let cache: ImageCache = {
        let cache = ImageCache()
        cache.totalCostLimit = 18 * 1024 * 1024
        // Main icons plus folder miniatures for a full multi-page catalog fit
        // without evicting each other every time a folder thumbnail is shown.
        cache.countLimit = 300
        return cache
    }()

    private static func parameters(
        for app: InstalledApp, miniature: Bool, pixels: Int?
    ) -> (targetPixels: Int, decodePixels: Int, key: NSString) {
        // Render at backing resolution to avoid a second downscale by SwiftUI.
        let targetPixels = min(320, max(16, pixels ?? (miniature ? 64 : 158)))
        let decodePixels = miniature ? 128 : (targetPixels > 200 ? 512 : 256)
        return (targetPixels, decodePixels, "\(targetPixels):\(app.url.path)" as NSString)
    }

    /// Synchronous cache lookup for view bodies. A miss should be loaded via
    /// `imageAsync(for:miniature:pixels:)` rather than decoded on the main thread.
    static func cachedImage(for app: InstalledApp, miniature: Bool, pixels: Int? = nil) -> CGImage? {
        cache.object(forKey: parameters(for: app, miniature: miniature, pixels: pixels).key)
    }

    /// Decodes a missing icon off the main thread and returns an immutable
    /// image through a Sendable box. Cache hits return immediately.
    static func imageAsync(for app: InstalledApp, miniature: Bool, pixels: Int? = nil) async -> CGImage? {
        if let hit = cachedImage(for: app, miniature: miniature, pixels: pixels) { return hit }
        let box = await Task.detached(priority: .userInitiated) { () -> SendableImage in
            SendableImage(image: image(for: app, miniature: miniature, pixels: pixels))
        }.value
        return box.image
    }

    private struct SendableImage: @unchecked Sendable {
        let image: CGImage?
    }

    static func image(for app: InstalledApp, miniature: Bool, pixels: Int? = nil) -> CGImage? {
        let parameters = parameters(for: app, miniature: miniature, pixels: pixels)
        let targetPixels = parameters.targetPixels
        let decodePixels = parameters.decodePixels
        let key = parameters.key
        if let image = cache.object(forKey: key) { return image }

        return autoreleasepool {
            guard let raw = loadHighResIcon(for: app, pixels: decodePixels),
                  let cropped = normalized(raw),
                  let finalImage = resample(cropped, maxPixels: targetPixels) else {
                return nil
            }
            cache.setObject(finalImage, forKey: key, cost: finalImage.bytesPerRow * finalImage.height)
            return finalImage
        }
    }

    private static func loadHighResIcon(for app: InstalledApp, pixels: Int) -> CGImage? {
        if let url = app.iconURL,
           let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) {
            let index = representation(in: source, pixels: pixels)
            if let direct = CGImageSourceCreateImageAtIndex(source, index, [
                kCGImageSourceShouldCache: false
            ] as CFDictionary), normalized(direct) != nil {
                return direct
            }
        }
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        var proposed = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        let hints: [NSImageRep.HintKey: Any] = [
            .ctm: NSAffineTransform()
        ]
        if let cg = icon.cgImage(forProposedRect: &proposed, context: nil, hints: hints) {
            return cg
        }
        return nil
    }

    private static func resample(_ image: CGImage, maxPixels: Int) -> CGImage? {
        let maxDim = max(image.width, image.height)
        guard maxDim > 0 else { return nil }
        let scale = CGFloat(maxPixels) / CGFloat(maxDim)
        // Avoid pointless upscaling if a legacy app only ships a smaller bitmap.
        let width = scale < 1 ? max(1, Int((CGFloat(image.width) * scale).rounded())) : image.width
        let height = scale < 1 ? max(1, Int((CGFloat(image.height) * scale).rounded())) : image.height
        if width == image.width && height == image.height { return image }
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage() ?? image
    }

    static func normalized(_ image: CGImage) -> CGImage? {
        let side = 64
        guard let sample = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = sample.data else { return image }
        sample.interpolationQuality = .medium
        sample.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let rgba = data.assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { rgba[(y * side + x) * 4 + 3] }
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
            for x in 0..<side where alpha(x, y) > 40 {
                minX = min(minX, x)
                minY = min(minY, y)
                maxX = max(maxX, x)
                maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        let corner = side - 1
        let hasOpaqueCorners = [alpha(0, 0), alpha(corner, 0), alpha(0, corner), alpha(corner, corner)]
            .allSatisfy { $0 > 200 }
        if hasOpaqueCorners && abs(image.width - image.height) <= 2 {
            let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return image }
            context.interpolationQuality = .high
            let radius = bounds.width * 0.225
            context.addPath(Path(roundedRect: bounds, cornerRadius: radius, style: .continuous).cgPath)
            context.clip()
            context.draw(image, in: bounds)
            return context.makeImage() ?? image
        }
        let leftInset = image.width * minX / side
        let rightInset = image.width * (corner - maxX) / side
        let topInset = image.height * minY / side
        let bottomInset = image.height * (corner - maxY) / side
        let inset = min(min(leftInset, rightInset), min(topInset, bottomInset))
        guard inset > 2 else { return image }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height).insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
        return image.cropping(to: bounds) ?? image
    }

    private static func representation(in source: CGImageSource, pixels: Int) -> Int {
        var index = 0
        var smallestAdequate = Int.max
        var largestInadequate = 0
        for candidate in 0..<CGImageSourceGetCount(source) {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, candidate, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int else { continue }
            if width >= pixels {
                if width < smallestAdequate {
                    smallestAdequate = width
                    index = candidate
                }
            } else if smallestAdequate == Int.max && width > largestInadequate {
                largestInadequate = width
                index = candidate
            }
        }
        return index
    }
}
