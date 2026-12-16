import Accelerate
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// A small, top-down brightness map of the already blurred wallpaper.
struct WallpaperBrightness {
    private static let side = 64
    private let pixels: [UInt8]
    private let size: CGSize

    init?(image: CGImage) {
        let side = Self.side
        var bytes = [UInt8](repeating: 0, count: side * side)
        let rendered = bytes.withUnsafeMutableBytes { buffer in
            guard let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
                  let context = CGContext(data: buffer.baseAddress, width: side, height: side,
                                          bitsPerComponent: 8, bytesPerRow: side, space: gray,
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return nil }
        pixels = bytes
        size = CGSize(width: image.width, height: image.height)
    }

    func sample(_ rect: CGRect, in frame: CGRect) -> (mean: Double, spread: Double) {
        // Undo DeckBackdrop's centered scaledToFill, including the Dock offset.
        let scale = max(frame.width / size.width, frame.height / size.height)
        guard scale > 0, scale.isFinite else { return (0, 0) }
        func index(_ distance: CGFloat, length: CGFloat) -> Int {
            let fraction = min(1, max(0, 0.5 + distance / (length * scale)))
            return min(Self.side - 1, Int(fraction * CGFloat(Self.side)))
        }
        var total = 0, low = 255, high = 0
        for y in [rect.minY, rect.midY, rect.maxY] {
            let row = index(y - frame.midY, length: size.height) * Self.side
            for x in [rect.minX, rect.midX, rect.maxX] {
                let value = Int(pixels[row + index(x - frame.midX, length: size.width)])
                total += value
                low = min(low, value)
                high = max(high, value)
            }
        }
        return (Double(total) / (9 * 255), Double(high - low) / 255)
    }
}

enum DesktopBackdrop {
    static func blurredWallpaper(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
        ) else { return nil }
        return blurredImage(from: source, index: CGImageSourceGetPrimaryImageIndex(source))
    }

    fileprivate static func blurredImage(from source: CGImageSource, index: Int) -> CGImage? {
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 320
        ] as CFDictionary) else { return nil }
        return blur(thumbnail)
    }

    fileprivate static func blur(_ thumbnail: CGImage) -> CGImage {
        let width = thumbnail.width
        let height = thumbnail.height
        let format = CGImageAlphaInfo.premultipliedLast.rawValue
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let work = CGContext(data: nil, width: width, height: height,
                                   bitsPerComponent: 8, bytesPerRow: width * 4,
                                   space: colorSpace, bitmapInfo: format),
              let result = CGContext(data: nil, width: width, height: height,
                                     bitsPerComponent: 8, bytesPerRow: width * 4,
                                     space: colorSpace, bitmapInfo: format),
              let workData = work.data, let resultData = result.data else { return thumbnail }

        work.draw(thumbnail, in: CGRect(x: 0, y: 0, width: width, height: height))
        var input = vImage_Buffer(data: workData, height: vImagePixelCount(height),
                                  width: vImagePixelCount(width), rowBytes: work.bytesPerRow)
        var output = vImage_Buffer(data: resultData, height: vImagePixelCount(height),
                                   width: vImagePixelCount(width), rowBytes: result.bytesPerRow)
        let kernel = UInt32(max(1, Int(Double(min(width, height)) * 0.105)) | 1)
        for _ in 0..<3 {
            let status = vImageBoxConvolve_ARGB8888(
                &input, &output, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend)
            )
            guard status == kvImageNoError else { return thumbnail }
            swap(&input, &output)
        }
        // Restore saturation lost to the blur at thumbnail resolution. The three passes
        // leave the blurred RGBA image in result and the spare buffer in work.
        let saturation: [Int16] = [
            313, -15, -15,   0,
            -52, 276, -52,   0,
             -5,  -5, 323,   0,
              0,   0,   0, 256
        ]
        let status = vImageMatrixMultiply_ARGB8888(
            &input, &output, saturation, 256, nil, nil, vImage_Flags(kvImageNoFlags)
        )
        return (status == kvImageNoError ? work : result).makeImage() ?? thumbnail
    }
}

actor DesktopWallpaperPlayback {
    struct Update: Sendable {
        let image: CGImage?
        let delay: Duration?
    }

    private let source: CGImageSource?
    private let primary: Int
    private let frameDelays: [Double]
    private let hourlyFrames: [(time: Double, index: Int)]
    private let solarFrames: [(position: WallpaperSunPosition, index: Int)]
    private let appearanceFrames: (light: Int?, dark: Int?)
    private let videoAsset: AVURLAsset?
    private let videoFrames: AVAssetImageGenerator?
    private let start = ProcessInfo.processInfo.systemUptime
    private var videoDuration: Double?
    private var lastIndex: Int?

    init(url: URL) {
        if ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased()) {
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 320)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.10, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.10, preferredTimescale: 600)
            videoAsset = asset
            videoFrames = generator
        } else {
            videoAsset = nil
            videoFrames = nil
        }
        let imageSource = videoAsset == nil
            ? CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) : nil
        source = imageSource
        if let imageSource {
            primary = CGImageSourceGetPrimaryImageIndex(imageSource)
            frameDelays = Self.delays(in: imageSource)
            let tags = Self.desktopTags(in: imageSource)
            hourlyFrames = (tags["h24"]?["ti"] as? [[String: NSNumber]] ?? []).compactMap { entry in
                guard let time = entry["t"]?.doubleValue, (0..<1).contains(time), let index = entry["i"]?.intValue else { return nil }
                return (time, index)
            }.sorted { $0.time < $1.time }
            solarFrames = (tags["solar"]?["si"] as? [[String: NSNumber]] ?? []).compactMap { entry in
                guard let altitude = entry["a"]?.doubleValue, let azimuth = entry["z"]?.doubleValue,
                      let index = entry["i"]?.intValue else { return nil }
                return (WallpaperSunPosition(altitude: altitude, azimuth: azimuth), index)
            }
            let variants = (tags["apr"] ?? tags["h24"] ?? tags["solar"])?["ap"] as? [String: NSNumber]
            appearanceFrames = (variants?["l"]?.intValue, variants?["d"]?.intValue)
        } else {
            primary = 0
            frameDelays = []
            hourlyFrames = []
            solarFrames = []
            appearanceFrames = (nil, nil)
        }
    }

    func update(dark: Bool, now: Date = .now) async -> Update {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        if let videoAsset, let videoFrames {
            if videoDuration == nil { videoDuration = try? await videoAsset.load(.duration).seconds }
            guard let videoDuration, videoDuration.isFinite, videoDuration > 0 else {
                return Update(image: nil, delay: .seconds(4))
            }
            let time = CMTime(seconds: elapsed.truncatingRemainder(dividingBy: videoDuration), preferredTimescale: 600)
            let frame = try? videoFrames.copyCGImage(at: time, actualTime: nil)
            return Update(image: frame.map(DesktopBackdrop.blur), delay: .milliseconds(200))
        }
        guard let source else { return Update(image: nil, delay: nil) }

        let selected: Int
        let delay: Duration?
        if !frameDelays.isEmpty {
            let loop = frameDelays.reduce(0, +)
            var remaining = elapsed.truncatingRemainder(dividingBy: loop)
            var frame = 0
            while frame < frameDelays.count - 1 && remaining >= frameDelays[frame] {
                remaining -= frameDelays[frame]
                frame += 1
            }
            selected = frame
            delay = .seconds(max(0.16, frameDelays[frame] - remaining))
        } else if !hourlyFrames.isEmpty {
            let time = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: now)
            let minutes = (time.hour ?? 0) * 60 + (time.minute ?? 0)
            let seconds = Double(minutes * 60 + (time.second ?? 0)) + Double(time.nanosecond ?? 0) / 1e9
            let fraction = seconds / 86400
            selected = hourlyFrames.last { $0.time <= fraction }?.index ?? hourlyFrames.last?.index ?? primary
            let next = hourlyFrames.first { $0.time > fraction }?.time ?? 1
            delay = .seconds(max(0.1, next * 86400 - seconds))
        } else if let index = solarIndex(at: now) {
            selected = index
            delay = nextSolarUpdate(after: now, current: index)
        } else {
            selected = (dark ? appearanceFrames.dark : appearanceFrames.light) ?? primary
            delay = nil
        }
        let index = (0..<CGImageSourceGetCount(source)).contains(selected) ? selected : primary
        guard lastIndex != index else { return Update(image: nil, delay: delay) }
        let image = DesktopBackdrop.blurredImage(from: source, index: index)
        if image != nil { lastIndex = index }
        return Update(image: image, delay: delay)
    }

    private func solarIndex(at date: Date) -> Int? {
        guard !solarFrames.isEmpty, let sun = WallpaperSunPosition.position(at: date) else { return nil }
        return solarFrames.min { $0.position.matchRank(for: sun) < $1.position.matchRank(for: sun) }?.index
    }

    // Predict from metadata only. Probe the next hour in five-minute steps,
    // then narrow the first change to one second without decoding any images.
    private func nextSolarUpdate(after now: Date, current: Int) -> Duration {
        var lower = 0
        for end in stride(from: 300, through: 3600, by: 300) {
            var upper = end
            if solarIndex(at: now.addingTimeInterval(Double(upper))) != current {
                while upper - lower > 1 {
                    let mid = (lower + upper) / 2
                    if solarIndex(at: now.addingTimeInterval(Double(mid))) == current {
                        lower = mid
                    } else {
                        upper = mid
                    }
                }
                return .seconds(upper)
            }
            lower = end
        }
        return .seconds(3600)
    }

    private static func delays(in source: CGImageSource) -> [Double] {
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return [] }
        let keys: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime)
        ]
        var delays: [Double] = []
        for index in 0..<count {
            guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else { return [] }
            var delay: Double?
            for (container, unclamped, clamped) in keys {
                guard let values = props[container] as? [CFString: NSNumber] else { continue }
                if let duration = (values[unclamped] ?? values[clamped])?.doubleValue, duration.isFinite, duration > 0 {
                    delay = max(0.16, duration)
                    break
                }
            }
            guard let delay else { return [] }
            delays.append(delay)
        }
        return delays
    }

    private static func desktopTags(in source: CGImageSource) -> [String: [String: Any]] {
        guard CGImageSourceGetCount(source) > 1,
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] else { return [:] }
        var result: [String: [String: Any]] = [:]
        for tag in tags {
            let key = CGImageMetadataTagCopyName(tag) as String? ?? ""
            guard ["h24", "apr", "solar"].contains(key),
                  let encoded = CGImageMetadataTagCopyValue(tag) as? String,
                  let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
                  let values = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any]
            else { continue }
            result[key] = values
        }
        return result
    }
}
