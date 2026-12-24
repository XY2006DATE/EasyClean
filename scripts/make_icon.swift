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

    // Flat, solid tile on the macOS icon grid: no gradient, no shadow.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
    ctx.setFillColor(CGColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1))
    ctx.fillPath()

    // One white broom, tilted, centred on the tile.
    let blue = CGColor(srgbRed: 0.04, green: 0.52, blue: 1.0, alpha: 1)
    ctx.saveGState()
    // The broom's own centre is about 20pt below its origin; shift so it sits in the middle.
    ctx.translateBy(x: tile.midX + 18, y: tile.midY + 12)
    ctx.rotate(by: -.pi / 5.5)
    ctx.scaleBy(x: 0.86, y: 0.86)
    ctx.translateBy(x: 0, y: 20)
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))

    // Handle.
    ctx.addPath(CGPath(roundedRect: CGRect(x: -30, y: 40, width: 60, height: 330),
                       cornerWidth: 30, cornerHeight: 30, transform: nil))
    ctx.fillPath()

    // Ferrule (band joining handle and bristles).
    ctx.addPath(CGPath(roundedRect: CGRect(x: -95, y: -20, width: 190, height: 70),
                       cornerWidth: 22, cornerHeight: 22, transform: nil))
    ctx.fillPath()

    // Bristles: a fan that widens downwards, with a rounded bottom edge.
    let bristles = CGMutablePath()
    bristles.move(to: CGPoint(x: -105, y: -40))
    bristles.addLine(to: CGPoint(x: 105, y: -40))
    bristles.addLine(to: CGPoint(x: 185, y: -330))
    bristles.addQuadCurve(to: CGPoint(x: -185, y: -330), control: CGPoint(x: 0, y: -365))
    bristles.closeSubpath()
    ctx.addPath(bristles)
    ctx.fillPath()

    // Slits between bristle tufts, in the background colour.
    ctx.setStrokeColor(blue)
    ctx.setLineWidth(22)
    ctx.setLineCap(.round)
    for x in [-62.0, 0.0, 62.0] {
        ctx.move(to: CGPoint(x: x * 0.55, y: -150))
        ctx.addLine(to: CGPoint(x: x * 1.35, y: -380))
    }
    ctx.strokePath()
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
