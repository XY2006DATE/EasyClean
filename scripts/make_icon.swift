// Generates the EasyClean app icon.
// Usage: swift scripts/make_icon.swift <output-directory>
//
// Draws a 1024×1024 master following the macOS icon grid (824pt rounded
// square with transparent margin), then writes every size the asset catalog needs.

import AppKit
import CoreGraphics

let canvas: CGFloat = 1024

func sparkle(center: CGPoint, radius: CGFloat, pinch: CGFloat = 0.14) -> CGPath {
    // Four-point star with concave sides.
    let path = CGMutablePath()
    let k = radius * pinch
    let top = CGPoint(x: center.x, y: center.y + radius)
    let right = CGPoint(x: center.x + radius, y: center.y)
    let bottom = CGPoint(x: center.x, y: center.y - radius)
    let left = CGPoint(x: center.x - radius, y: center.y)
    path.move(to: top)
    path.addQuadCurve(to: right, control: CGPoint(x: center.x + k, y: center.y + k))
    path.addQuadCurve(to: bottom, control: CGPoint(x: center.x + k, y: center.y - k))
    path.addQuadCurve(to: left, control: CGPoint(x: center.x - k, y: center.y - k))
    path.addQuadCurve(to: top, control: CGPoint(x: center.x - k, y: center.y + k))
    path.closeSubpath()
    return path
}

func drawMaster() -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: Int(canvas), height: Int(canvas), bitsPerComponent: 8,
                        bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

    // Soft drop shadow under the tile.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28,
                  color: CGColor(gray: 0, alpha: 0.28))
    ctx.addPath(shape)
    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Teal → blue diagonal gradient.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [
        CGColor(srgbRed: 0.20, green: 0.86, blue: 0.76, alpha: 1),
        CGColor(srgbRed: 0.15, green: 0.45, blue: 0.95, alpha: 1),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: tile.minX, y: tile.maxY),
                           end: CGPoint(x: tile.maxX, y: tile.minY), options: [])

    // Subtle top highlight for depth.
    let gloss = CGGradient(colorsSpace: space, colors: [
        CGColor(gray: 1, alpha: 0.18), CGColor(gray: 1, alpha: 0),
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: tile.maxY),
                           end: CGPoint(x: 0, y: tile.midY), options: [])

    // Sparkles.
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18,
                  color: CGColor(srgbRed: 0.05, green: 0.2, blue: 0.5, alpha: 0.35))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(sparkle(center: CGPoint(x: 480, y: 470), radius: 250))
    ctx.fillPath()
    ctx.setFillColor(CGColor(gray: 1, alpha: 0.92))
    ctx.addPath(sparkle(center: CGPoint(x: 715, y: 705), radius: 95))
    ctx.fillPath()
    ctx.setFillColor(CGColor(gray: 1, alpha: 0.8))
    ctx.addPath(sparkle(center: CGPoint(x: 735, y: 300), radius: 55))
    ctx.fillPath()
    ctx.restoreGState()

    return ctx.makeImage()!
}

func write(_ image: CGImage, size: Int, to url: URL) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: url)
}

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".", isDirectory: true)
let master = drawMaster()
for size in [16, 32, 64, 128, 256, 512, 1024] {
    write(master, size: size, to: output.appendingPathComponent("icon_\(size).png"))
}
print("Wrote icons to \(output.path)")
