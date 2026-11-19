// Draws the app icon and writes an .iconset folder (then: iconutil -c icns).
// Usage: swift scripts/make-icon.swift <out.iconset>
//
// Concept: the island itself. A black capsule with a live-activity glow
// (artwork + waveform), and a translucent banner sliding out beneath it,
// which is how the app talks: activity on top, events under it.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r / 255, green: g / 255, blue: b / 255, alpha: a)
}

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let u = s / 1024                                   // Apple's 1024 grid
    func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect { NSRect(x: x * u, y: y * u, width: w * u, height: h * u) }
    func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * u, y: y * u) }

    // Tile with the standard macOS drop shadow.
    let tile = R(100, 100, 824, 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185 * u, yRadius: 185 * u)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow(); sh.shadowColor = .black.withAlphaComponent(0.35)
    sh.shadowBlurRadius = 22 * u; sh.shadowOffset = NSSize(width: 0, height: -10 * u); sh.set()
    NSColor.black.setFill(); tilePath.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.saveGraphicsState()
    tilePath.addClip()
    // Night-sky base.
    NSGradient(colors: [rgb(8, 8, 14), rgb(22, 18, 44), rgb(46, 30, 92)])!.draw(in: tile, angle: 90)
    // Warm glow spilling from the island (the music's color).
    NSGradient(colors: [rgb(255, 120, 80, 0.55), rgb(220, 60, 150, 0.25), .clear])!
        .draw(fromCenter: P(512, 690), radius: 0, toCenter: P(512, 640), radius: 430 * u, options: [])
    // Cool rim light from the top edge, like a screen.
    NSGradient(colors: [rgb(255, 255, 255, 0.10), .clear])!.draw(in: R(100, 760, 824, 164), angle: -90)

    // Banner sliding out under the island (translucent glass).
    let banner = R(262, 404, 500, 150)
    let bannerPath = NSBezierPath(roundedRect: banner, xRadius: 52 * u, yRadius: 52 * u)
    rgb(255, 255, 255, 0.10).setFill(); bannerPath.fill()
    rgb(255, 255, 255, 0.18).setStroke(); bannerPath.lineWidth = 2 * u; bannerPath.stroke()
    // Its content: a level bar, the most common event (volume).
    let track = R(330, 466, 364, 22)
    rgb(255, 255, 255, 0.18).setFill()
    NSBezierPath(roundedRect: track, xRadius: 11 * u, yRadius: 11 * u).fill()
    rgb(255, 255, 255, 0.92).setFill()
    NSBezierPath(roundedRect: R(330, 466, 230, 22), xRadius: 11 * u, yRadius: 11 * u).fill()

    // The island.
    let pill = R(212, 590, 600, 196)
    let pillPath = NSBezierPath(roundedRect: pill, xRadius: 98 * u, yRadius: 98 * u)
    NSGraphicsContext.saveGraphicsState()
    let glow = NSShadow(); glow.shadowColor = rgb(255, 110, 90, 0.55)
    glow.shadowBlurRadius = 60 * u; glow.shadowOffset = .zero; glow.set()
    NSColor.black.setFill(); pillPath.fill()
    NSGraphicsContext.restoreGraphicsState()
    // Hairline rim with a warm-to-violet sweep (it's alive).
    let rim = NSBezierPath(roundedRect: pill.insetBy(dx: 1.5 * u, dy: 1.5 * u), xRadius: 96 * u, yRadius: 96 * u)
    NSGraphicsContext.saveGraphicsState()
    let stroked = rim.copy() as! NSBezierPath
    stroked.lineWidth = 4 * u
    // Paint the gradient through the stroke outline.
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.addPath(stroked.cgPath); ctx.setLineWidth(4 * u); ctx.replacePathWithStrokedPath(); ctx.clip()
    NSGradient(colors: [rgb(255, 160, 90, 0.9), rgb(255, 80, 150, 0.9), rgb(150, 120, 255, 0.9)])!.draw(in: pill, angle: 0)
    NSGraphicsContext.restoreGraphicsState()

    // Artwork (left).
    let art = R(262, 630, 116, 116)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: art, xRadius: 30 * u, yRadius: 30 * u).addClip()
    NSGradient(colors: [rgb(255, 170, 80), rgb(255, 80, 120), rgb(170, 70, 220)])!.draw(in: art, angle: -50)
    NSGraphicsContext.restoreGraphicsState()

    // Waveform (right).
    let bars: [CGFloat] = [50, 96, 70, 112, 60]
    for (i, h) in bars.enumerated() {
        let x = 600 + CGFloat(i) * 32
        let r = R(x, 688 - h / 2, 18, h)
        NSGradient(colors: [rgb(255, 175, 110), rgb(255, 95, 130)])!
            .draw(in: NSBezierPath(roundedRect: r, xRadius: 9 * u, yRadius: 9 * u), angle: 90)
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
