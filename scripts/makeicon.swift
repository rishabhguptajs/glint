import AppKit

// Draws the Glint app icon into an .iconset folder.
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let body = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)

    // base
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.10, blue: 0.13, alpha: 1),
                        NSColor(srgbRed: 0.03, green: 0.03, blue: 0.045, alpha: 1)])!.draw(in: body, angle: -90)
    // warm glow
    NSGraphicsContext.saveGraphicsState()
    body.addClip()
    let glow = NSGradient(colors: [NSColor(srgbRed: 1, green: 0.40, blue: 0.22, alpha: 0.55), NSColor(srgbRed: 1, green: 0.4, blue: 0.2, alpha: 0)])!
    glow.draw(fromCenter: NSPoint(x: r.midX, y: r.midY - r.height * 0.05), radius: 0,
              toCenter: NSPoint(x: r.midX, y: r.midY - r.height * 0.05), radius: r.width * 0.62, options: [])
    NSGraphicsContext.restoreGraphicsState()

    // ring
    let ringR = r.width * 0.27
    let ring = NSBezierPath(ovalIn: NSRect(x: r.midX - ringR, y: r.midY - ringR, width: ringR * 2, height: ringR * 2))
    ring.lineWidth = r.width * 0.045
    NSColor.white.withAlphaComponent(0.92).setStroke()
    ring.stroke()

    // record dot
    let dotR = r.width * 0.15
    let dot = NSBezierPath(ovalIn: NSRect(x: r.midX - dotR, y: r.midY - dotR, width: dotR * 2, height: dotR * 2))
    NSGradient(colors: [NSColor(srgbRed: 1, green: 0.62, blue: 0.28, alpha: 1), NSColor(srgbRed: 1, green: 0.32, blue: 0.22, alpha: 1)])!
        .draw(in: dot, angle: -60)

    // sparkle glint
    let c = NSPoint(x: r.midX + ringR * 0.95, y: r.midY + ringR * 0.95)
    let a = r.width * 0.11, b = r.width * 0.025
    let sp = NSBezierPath()
    sp.move(to: NSPoint(x: c.x, y: c.y + a))
    sp.curve(to: NSPoint(x: c.x + a, y: c.y), controlPoint1: NSPoint(x: c.x + b, y: c.y + b), controlPoint2: NSPoint(x: c.x + b, y: c.y + b))
    sp.curve(to: NSPoint(x: c.x, y: c.y - a), controlPoint1: NSPoint(x: c.x + b, y: c.y - b), controlPoint2: NSPoint(x: c.x + b, y: c.y - b))
    sp.curve(to: NSPoint(x: c.x - a, y: c.y), controlPoint1: NSPoint(x: c.x - b, y: c.y - b), controlPoint2: NSPoint(x: c.x - b, y: c.y - b))
    sp.curve(to: NSPoint(x: c.x, y: c.y + a), controlPoint1: NSPoint(x: c.x - b, y: c.y + b), controlPoint2: NSPoint(x: c.x - b, y: c.y + b))
    NSColor.white.setFill()
    sp.fill()

    // hairline edge
    NSColor.white.withAlphaComponent(0.10).setStroke()
    body.lineWidth = max(1, s / 512)
    body.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
