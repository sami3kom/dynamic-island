// Draws the app icon and writes an .iconset folder (then: iconutil -c icns).
// Usage: swift scripts/make-icon.swift <out.iconset>
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = s / 1024   // design on Apple's 1024 grid

    // Tile: 824 pt rounded square with a soft drop shadow.
    let tile = NSRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * u, yRadius: 185 * u)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = .black.withAlphaComponent(0.35)
    shadow.shadowBlurRadius = 24 * u
    shadow.shadowOffset = NSSize(width: 0, height: -10 * u)
    shadow.set()
    NSColor.black.setFill()
    tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Background: deep indigo to graphite, like a lock screen at night.
    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.07, green: 0.07, blue: 0.10, alpha: 1),
                        NSColor(srgbRed: 0.20, green: 0.17, blue: 0.38, alpha: 1)])!
        .draw(in: tile, angle: 90)
    // Soft glow under the island.
    NSGradient(colors: [NSColor(srgbRed: 0.55, green: 0.45, blue: 1, alpha: 0.38), .clear])!
        .draw(fromCenter: NSPoint(x: 512 * u, y: 640 * u), radius: 0,
              toCenter: NSPoint(x: 512 * u, y: 640 * u), radius: 380 * u, options: [])

    // The island: black capsule near the top.
    let pill = NSRect(x: 222 * u, y: 560 * u, width: 580 * u, height: 170 * u)
    let pillPath = NSBezierPath(roundedRect: pill, xRadius: 85 * u, yRadius: 85 * u)
    NSColor.black.setFill()
    pillPath.fill()
    NSColor.white.withAlphaComponent(0.10).setStroke()
    pillPath.lineWidth = 3 * u
    pillPath.stroke()

    // Left: album art.
    let art = NSRect(x: 268 * u, y: 597 * u, width: 96 * u, height: 96 * u)
    let artPath = NSBezierPath(roundedRect: art, xRadius: 22 * u, yRadius: 22 * u)
    NSGraphicsContext.saveGraphicsState()
    artPath.addClip()
    NSGradient(colors: [NSColor(srgbRed: 1.0, green: 0.42, blue: 0.35, alpha: 1),
                        NSColor(srgbRed: 0.85, green: 0.25, blue: 0.75, alpha: 1)])!
        .draw(in: art, angle: -45)
    NSGraphicsContext.restoreGraphicsState()

    // Right: equalizer bars.
    let heights: [CGFloat] = [46, 82, 60, 92]
    for (i, h) in heights.enumerated() {
        let x = (640 + CGFloat(i) * 30) * u
        let bar = NSRect(x: x, y: (645 - h / 2) * u, width: 16 * u, height: h * u)
        NSColor(srgbRed: 1.0, green: 0.55, blue: 0.40, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 8 * u, yRadius: 8 * u).fill()
    }

    // Faint "content" lines under the island, so it reads as a screen.
    for (i, w) in [CGFloat(420), 320].enumerated() {
        let r = NSRect(x: 512 * u - w * u / 2, y: (400 - CGFloat(i) * 70) * u, width: w * u, height: 26 * u)
        NSColor.white.withAlphaComponent(0.13 - CGFloat(i) * 0.04).setFill()
        NSBezierPath(roundedRect: r, xRadius: 13 * u, yRadius: 13 * u).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
print("Wrote \(out.path)")
