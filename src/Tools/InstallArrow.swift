import AppKit

// Finder draws the two real, draggable icons on top of this transparent canvas.
let size = NSSize(width: 520, height: 260)
let canvas = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1040, pixelsHigh: 520, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
)!
canvas.size = size
let context = NSGraphicsContext(bitmapImageRep: canvas)!.cgContext
context.clear(CGRect(origin: .zero, size: size))
context.setStrokeColor(NSColor(srgbRed: 0.08, green: 0.48, blue: 0.98, alpha: 1).cgColor)
context.setLineCap(.round)
context.setLineJoin(.round)
context.setLineWidth(6)
let y = size.height - 116
context.move(to: CGPoint(x: 230, y: y))
context.addLine(to: CGPoint(x: 289, y: y))
context.move(to: CGPoint(x: 272, y: y + 17))
context.addLine(to: CGPoint(x: 289, y: y))
context.addLine(to: CGPoint(x: 272, y: y - 17))
context.strokePath()
try canvas.tiffRepresentation(using: .lzw, factor: 1)!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
