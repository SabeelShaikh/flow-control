import AppKit

/// The main colour of an app's icon, made bright enough to show on the mouse's LED.
/// Used by App colours → "Other apps: use their icon's colour".
enum IconColour {
    private static var cache: [String: String] = [:]

    static func colour(for bundle: String) -> String {
        if let c = cache[bundle] { return c }
        let c = compute(AppInfo.icon(for: bundle))
        cache[bundle] = c
        return c
    }

    /// Picks the hue that covers the most of the icon (weighted by how colourful each pixel is),
    /// averages the pixels of that hue, then raises brightness for the LED. Icons that are mostly
    /// grey, black or white give white.
    static func compute(_ image: NSImage) -> String {
        let size = 48
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return "#ffffff" }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let buckets = 24
        var weight = [Double](repeating: 0, count: buckets)
        var sumR = [Double](repeating: 0, count: buckets), sumG = sumR, sumB = sumR
        var opaque = 0.0, colourful = 0.0
        for y in 0..<size {
            for x in 0..<size {
                guard let c = rep.colorAt(x: x, y: y), c.alphaComponent > 0.5 else { continue }
                opaque += 1
                var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
                c.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
                guard s > 0.3, v > 0.25 else { continue }
                let w = Double(s * v)
                colourful += 1
                let i = min(Int(h * CGFloat(buckets)), buckets - 1)
                weight[i] += w
                sumR[i] += Double(c.redComponent) * w; sumG[i] += Double(c.greenComponent) * w; sumB[i] += Double(c.blueComponent) * w
            }
        }
        guard opaque > 0, colourful / opaque > 0.08 else { return "#ffffff" }
        // Neighbouring hues count together, so a gradient doesn't split its vote.
        let best = (0..<buckets).max { a, b in
            weight[(a + buckets - 1) % buckets] + weight[a] * 2 + weight[(a + 1) % buckets]
                < weight[(b + buckets - 1) % buckets] + weight[b] * 2 + weight[(b + 1) % buckets]
        }!
        var r = 0.0, g = 0.0, b = 0.0, w = 0.0
        for i in [(best + buckets - 1) % buckets, best, (best + 1) % buckets] {
            r += sumR[i]; g += sumG[i]; b += sumB[i]; w += weight[i]
        }
        guard w > 0 else { return "#ffffff" }
        let avg = NSColor(deviceRed: r / w, green: g / w, blue: b / w, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        avg.getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        // An LED shows dark colours as dim smudges: full brightness, and enough saturation to read as the hue.
        let led = NSColor(deviceHue: h, saturation: max(s, 0.65), brightness: 1, alpha: 1)
        return RGB(r: UInt8((led.redComponent * 255).rounded()), g: UInt8((led.greenComponent * 255).rounded()),
                   b: UInt8((led.blueComponent * 255).rounded())).hex
    }
}
