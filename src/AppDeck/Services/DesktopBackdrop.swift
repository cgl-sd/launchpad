import Accelerate
import CoreGraphics
import Foundation
import ImageIO

enum DesktopBackdrop {
    static func blurredWallpaper(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(
            url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary
        ),
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 320
        ] as CFDictionary) else { return nil }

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
        let kernel = UInt32(max(1, Int(Double(min(width, height)) * 0.15)) | 1)
        for _ in 0..<3 {
            let status = vImageBoxConvolve_ARGB8888(
                &input, &output, nil, 0, 0, kernel, kernel, nil, vImage_Flags(kvImageEdgeExtend)
            )
            guard status == kvImageNoError else { return thumbnail }
            swap(&input, &output)
        }
        return result.makeImage() ?? thumbnail
    }
}
