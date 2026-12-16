import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Draw a macOS 15-style grid directly at each iconset resolution.
let side = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!


func color(_ rgb: Int, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255,
        alpha: alpha
    )
}

func squirclePath(in rect: CGRect, radius r: CGFloat) -> CGPath {
    Path(roundedRect: rect, cornerRadius: r, style: .continuous).cgPath
}

func drawPlate(_ canvas: CGContext, _ bounds: CGRect, radius: CGFloat, scale: CGFloat) {
    let path = squirclePath(in: bounds, radius: radius)
    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 28 * scale, color: color(0x000000, alpha: 0.24))
    canvas.setFillColor(color(0xffffff))
    canvas.addPath(path)
    canvas.fillPath()
    canvas.restoreGState()

    canvas.saveGState()
    canvas.addPath(path)
    canvas.clip()
    let gradient = CGGradient(
        colorsSpace: space,
        colors: [color(0xffffff), color(0xf7f8fa), color(0xe6e7ea)] as CFArray,
        locations: [0, 0.56, 1]
    )!
    canvas.drawLinearGradient(
        gradient,
        start: CGPoint(x: bounds.midX, y: bounds.maxY),
        end: CGPoint(x: bounds.midX, y: bounds.minY),
        options: []
    )
    // Crisp top bevel rim.
    canvas.setStrokeColor(color(0xffffff, alpha: 0.96))
    canvas.setLineWidth(8)
    canvas.addPath(path)
    canvas.strokePath()
    canvas.restoreGState()

    canvas.saveGState()
    canvas.setStrokeColor(color(0x000000, alpha: 0.06))
    canvas.setLineWidth(2)
    canvas.addPath(path)
    canvas.strokePath()
    canvas.restoreGState()
}

func drawSwatch(_ canvas: CGContext, _ bounds: CGRect, radius: CGFloat, colors: [Int]) {
    let path = squirclePath(in: bounds, radius: radius)
    canvas.saveGState()
    canvas.addPath(path)
    canvas.clip()
    let gradient = CGGradient(
        colorsSpace: space,
        colors: colors.map { color($0) } as CFArray,
        locations: [0, 0.48, 1]
    )!
    canvas.drawLinearGradient(
        gradient,
        start: CGPoint(x: bounds.midX, y: bounds.maxY),
        end: CGPoint(x: bounds.midX, y: bounds.minY),
        options: []
    )
    canvas.setStrokeColor(color(0xffffff, alpha: 0.13))
    canvas.setLineWidth(2)
    canvas.addPath(path)
    canvas.strokePath()
    canvas.restoreGState()
}

let swatches = [
    [0x7ef969, 0x49e745, 0x00c205], [0xffda1e, 0xffbf12, 0xff9400], [0xffa600, 0xf78710, 0xf45000],
    [0xff342b, 0xda2119, 0xa20000], [0xd5e4ea, 0xa6aeb0, 0x545759], [0xff2057, 0xff4962, 0xeb2840],
    [0xc351f0, 0x9d42d0, 0x5c089e], [0x0ad8ff, 0x1a92f5, 0x0439d6], [0x4ce8d8, 0x29cca4, 0x009c5c]
]

func render(pixels: Int, to output: URL) {
    let canvas = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                       space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / CGFloat(side)
    canvas.scaleBy(x: scale, y: scale)
    let inset = (100 * scale).rounded() / scale
    let plate = CGRect(x: 0, y: 0, width: side, height: side).insetBy(dx: inset, dy: inset)
    drawPlate(canvas, plate, radius: plate.width * 0.225, scale: scale)
    let tile = (144 * scale).rounded()
    let pitch = (200 * scale).rounded()
    let origin = ((CGFloat(pixels) - tile) / 2).rounded()
    for (index, colors) in swatches.enumerated() {
        let x = origin + CGFloat(index % 3 - 1) * pitch
        let y = origin + CGFloat(1 - index / 3) * pitch
        let rect = CGRect(x: x / scale, y: y / scale, width: tile / scale, height: tile / scale)
        drawSwatch(canvas, rect, radius: rect.width * 0.24, colors: colors)
    }
    let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, canvas.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(destination))
}

let iconset = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 128, 256, 512] {
    render(pixels: size, to: iconset.appending(path: "icon_\(size)x\(size).png"))
    render(pixels: size * 2, to: iconset.appending(path: "icon_\(size)x\(size)@2x.png"))
}
