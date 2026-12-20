import AppKit

// Draws the Glint app icon into an .iconset folder.
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

// The logo, a 14×14 pixel ball (same grid as PixelBall in Sources/Theme.swift): # is the ball, o is the glint.
let ball = [
    "....######....",
    "..##########..",
    ".############.",
    ".##oo########.",
    "##oo##########",
    "##o###########",
    "##############",
    "##############",
    "##############",
    "##############",
    ".############.",
    ".############.",
    "..##########..",
    "....######....",
]

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.1
    let r = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let body = NSBezierPath(roundedRect: r, xRadius: r.width * 0.225, yRadius: r.width * 0.225)

    // Flat off-white tile with a hairline edge, so it still has a shape on white
    NSColor(srgbRed: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF2 / 255, alpha: 1).setFill()
    body.fill()
    NSColor.black.withAlphaComponent(0.14).setStroke()
    body.lineWidth = max(1, s / 256)
    body.stroke()

    // Whole-pixel cells keep the ball crisp; only the 16px icon is too small for that
    let cell = px < 32 ? s * 0.8 * 0.72 / 14 : max(1, (s * 0.04).rounded())
    let o = px < 32 ? (s - cell * 14) / 2 : ((s - cell * 14) / 2).rounded()
    for (mark, color) in [("#" as Character, NSColor(srgbRed: 0xF0 / 255, green: 0x28 / 255, blue: 0x1E / 255, alpha: 1)), ("o", .white)] {
        let path = NSBezierPath()
        for (y, row) in ball.enumerated() {
            for (x, c) in row.enumerated() where c == mark {
                path.appendRect(NSRect(x: o + CGFloat(x) * cell, y: o + CGFloat(13 - y) * cell, width: cell, height: cell))
            }
        }
        color.setFill()
        path.fill()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
