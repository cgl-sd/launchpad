import AppKit
import ImageIO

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
                    added: dates?.addedToDirectoryDate ?? dates?.creationDate ?? .distantPast,
                    iconURL: bundleIcon(in: bundle)
                )
            }
        }
        return apps.values.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }

    private static func bundleIcon(in bundle: Bundle) -> URL? {
        guard let name = bundle.infoDictionary?["CFBundleIconFile"] as? String,
              !name.isEmpty else { return nil }
        return bundle.url(forResource: (name as NSString).deletingPathExtension,
                          withExtension: (name as NSString).pathExtension.isEmpty ? "icns" : (name as NSString).pathExtension)
    }
}

@MainActor
enum AppIcons {
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 4 * 1024 * 1024
        cache.countLimit = 120
        return cache
    }()

    static func image(for app: InstalledApp, miniature: Bool) -> CGImage? {
        let pixels = miniature ? 48 : 160
        let key = "\(pixels):\(app.url.path)" as NSString
        if let image = cache.object(forKey: key) { return image }

        return autoreleasepool {
            if let url = app.iconURL,
               let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
               let image = CGImageSourceCreateThumbnailAtIndex(source, representation(in: source, pixels: pixels), [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceShouldCacheImmediately: true,
                   kCGImageSourceThumbnailMaxPixelSize: pixels
               ] as CFDictionary), let image = normalized(image) {
                cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
                return image
            }
            let source = NSWorkspace.shared.icon(forFile: app.url.path)
            var bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
            guard let original = source.cgImage(forProposedRect: &bounds, context: nil, hints: nil),
                  let context = CGContext(data: nil, width: pixels, height: pixels,
                                          bitsPerComponent: 8, bytesPerRow: pixels * 4,
                                          space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return nil
            }
            context.interpolationQuality = .high
            context.draw(original, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
            guard let raw = context.makeImage(), let bitmap = normalized(raw) else { return nil }
            cache.setObject(bitmap, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
            return bitmap
        }
    }

    static func normalized(_ image: CGImage) -> CGImage? {
        let side = 32
        guard let sample = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                     space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = sample.data else { return image }
        sample.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let rgba = data.assumingMemoryBound(to: UInt8.self)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { rgba[(y * side + x) * 4 + 3] }
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
            for x in 0..<side where alpha(x, y) > 50 {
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
            let radius = bounds.width * 0.23
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.clip()
            context.draw(image, in: bounds)
            return context.makeImage() ?? image
        }
        let x = image.width * min(minX, corner - maxX) / side
        let y = image.height * min(minY, corner - maxY) / side
        let inset = min(x, y)
        guard inset > 1 else { return image }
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
