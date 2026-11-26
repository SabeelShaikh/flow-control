// Builds AppIcon.icns from Mouse.png (the cut-out product photo) on a macOS-style tile.
// Usage: swiftc make-icon-photo.swift -o build/make-icon-photo && build/make-icon-photo
import AppKit

guard let photo = NSImage(contentsOfFile: "Mouse.png") else { print("Mouse.png missing"); exit(1) }

func drawIcon(_ size: CGFloat) -> NSImage {
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()
    let s = size / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    let tile = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * s, yRadius: 185 * s)

    // Tile with a soft drop shadow and a subtle light-grey gradient.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 30 * s, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    NSColor.white.setFill(); tilePath.fill()
    ctx.restoreGState()
    NSGradient(colors: [NSColor(calibratedWhite: 1.0, alpha: 1), NSColor(calibratedRed: 0.88, green: 0.89, blue: 0.92, alpha: 1)])!
        .draw(in: tilePath, angle: -90)

    // Mouse photo, centred, with its own shadow so it sits on the tile.
    let h = 700 * s
    let w = h * photo.size.width / photo.size.height
    let r = NSRect(x: (size - w) / 2 + 8 * s, y: (size - h) / 2 - 4 * s, width: w, height: h)
    ctx.saveGState()
    tilePath.addClip()
    ctx.setShadow(offset: CGSize(width: 0, height: -16 * s), blur: 34 * s, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    photo.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
    ctx.restoreGState()

    img.unlockFocus()
    return img
}

func png(_ img: NSImage, px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = URL(fileURLWithPath: "AppIcon.iconset")
try? fm.removeItem(at: set)
try! fm.createDirectory(at: set, withIntermediateDirectories: true)
let master = drawIcon(1024)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! png(master, px: px).write(to: set.appendingPathComponent("icon_\(name).png"))
}
try! png(master, px: 1024).write(to: URL(fileURLWithPath: "AppIcon-preview.png"))
print("wrote AppIcon.iconset")
