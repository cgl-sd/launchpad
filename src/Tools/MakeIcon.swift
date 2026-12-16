import AppKit
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

// Draw the macOS 15 Sequoia Launchpad icon at 1024x1024 using continuous
// squircle contours and the official nine-swatch color layout.
let side = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let canvas = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8,
    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

func color(_ rgb: Int, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255,
        alpha: alpha
    )
}

/// Build Apple's exact continuous curvature squircle path inside `rect`.
func squirclePath(in rect: CGRect, radius r: CGFloat) -> CGPath {
    Path(roundedRect: rect, cornerRadius: r, style: .continuous).cgPath
}

func drawPlate(_ bounds: CGRect, radius: CGFloat) {
    let path = squirclePath(in: bounds, radius: radius)
    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -14), blur: 28, color: color(0x000000, alpha: 0.24))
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

func drawSwatch(_ bounds: CGRect, radius: CGFloat, colors: [Int], shadowColor: Int) {
    let path = squirclePath(in: bounds, radius: radius)
    // Soft colored ambient drop shadow beneath each tile.
    canvas.saveGState()
    canvas.setShadow(offset: CGSize(width: 0, height: -5), blur: 10, color: color(shadowColor, alpha: 0.30))
    canvas.setFillColor(color(colors[1]))
    canvas.addPath(path)
    canvas.fillPath()
    canvas.restoreGState()

    // Main vertical gradient fill.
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
    // Subtle glossy top highlight fade.
    let gloss = CGGradient(
        colorsSpace: space,
        colors: [color(0xffffff, alpha: 0.28), color(0xffffff, alpha: 0.0)] as CFArray,
        locations: [0, 1]
    )!
    canvas.drawLinearGradient(
        gloss,
        start: CGPoint(x: bounds.midX, y: bounds.maxY),
        end: CGPoint(x: bounds.midX, y: bounds.midY),
        options: []
    )
    // Inner top/perimeter rim.
    canvas.setStrokeColor(color(0xffffff, alpha: 0.24))
    canvas.setLineWidth(4)
    canvas.addPath(path)
    canvas.strokePath()
    canvas.restoreGState()
}

drawPlate(CGRect(x: 100, y: 100, width: 824, height: 824), radius: 185)

let swatches: [(colors: [Int], shadow: Int)] = [
    ([0x7ef969, 0x45e641, 0x00c205], 0x007a03),
    ([0xffde2b, 0xffbe0f, 0xff9400], 0xb86200),
    ([0xffa60a, 0xf77e0d, 0xef4c00], 0xa63000),
    ([0xff3b30, 0xda1e17, 0xa20000], 0x700000),
    ([0xd7e4ea, 0xa1abae, 0x545759], 0x2c2e30),
    ([0xff285c, 0xff4562, 0xeb2840], 0x9c1024),
    ([0xc855f2, 0x9b3fd1, 0x5c089e], 0x3b0469),
    ([0x12dcff, 0x168ff5, 0x0439d6], 0x02218a),
    ([0x54e8d8, 0x22caa0, 0x009c5c], 0x00663b)
]

let tileSide: CGFloat = 152
let pitch: CGFloat = 198
let centerOrigin = (CGFloat(side) - tileSide) / 2
for (index, swatch) in swatches.enumerated() {
    let col = CGFloat(index % 3 - 1)
    let row = CGFloat(1 - index / 3)
    let rect = CGRect(
        x: centerOrigin + col * pitch,
        y: centerOrigin + row * pitch,
        width: tileSide,
        height: tileSide
    )
    drawSwatch(rect, radius: 37, colors: swatch.colors, shadowColor: swatch.shadow)
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, canvas.makeImage()!, nil)
CGImageDestinationFinalize(destination)
