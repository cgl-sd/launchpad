import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let side = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let canvas = CGContext(
    data: nil, width: side, height: side, bitsPerComponent: 8,
    bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

let base = CGRect(x: 92, y: 94, width: 840, height: 840)
let outline = CGPath(roundedRect: base, cornerWidth: 184, cornerHeight: 184, transform: nil)

canvas.saveGState()
canvas.setShadow(offset: CGSize(width: 0, height: -12), blur: 34, color: color(0.02, 0.04, 0.08, 0.50))
canvas.setFillColor(color(0.07, 0.11, 0.18))
canvas.addPath(outline)
canvas.fillPath()
canvas.restoreGState()

canvas.saveGState()
canvas.addPath(outline)
canvas.clip()
let background = CGGradient(
    colorsSpace: space,
    colors: [color(0.07, 0.11, 0.19), color(0.14, 0.39, 0.41)] as CFArray,
    locations: [0, 1]
)!
canvas.drawLinearGradient(background, start: CGPoint(x: 100, y: 106), end: CGPoint(x: 882, y: 1010), options: [.drawsAfterEndLocation])
canvas.restoreGState()
canvas.setLineWidth(6)
canvas.setStrokeColor(color(0.64, 0.91, 0.87, 0.34))
canvas.addPath(outline)
canvas.strokePath()

let offsets: [CGFloat] = [303, 457, 611]
for (row, y) in offsets.enumerated() {
    for (column, x) in offsets.enumerated() {
        let tile = CGRect(x: x, y: y, width: 110, height: 110)
        let isCenter = row == 1 && column == 1
        let distance = abs(row - 1) + abs(column - 1)
        canvas.setFillColor(isCenter ? color(0.87, 1, 0.97) : color(0.42, 0.93, 0.82, distance == 1 ? 0.90 : 0.66))
        canvas.addPath(CGPath(roundedRect: tile, cornerWidth: 27, cornerHeight: 27, transform: nil))
        canvas.fillPath()
    }
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, canvas.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination))
