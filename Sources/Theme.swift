import SwiftUI
import AppKit

enum Theme {
    static let bg = Color(red: 0.043, green: 0.043, blue: 0.057)
    static let bgNS = NSColor(red: 0.043, green: 0.043, blue: 0.057, alpha: 1)
    static let panel = Color.white.opacity(0.035)
    static let stroke = Color.white.opacity(0.08)
    static let text = Color.white.opacity(0.94)
    static let dim = Color.white.opacity(0.5)
    static let faint = Color.white.opacity(0.28)
    static let accentNS = NSColor(srgbRed: 0xF0 / 255, green: 0x28 / 255, blue: 0x1E / 255, alpha: 1)  // #F0281E
    static let accent = Color(nsColor: accentNS)
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// An area that drags its window when you press and move on it.
struct WindowDragHandle: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// The logo: a 14×14 pixel ball. `#` is the ball, `o` is the glint.
enum PixelBall {
    static let side = 14
    static let rows = [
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

    static func path(_ mark: Character, cell: CGFloat) -> Path {
        var p = Path()
        for (y, row) in rows.enumerated() {
            for (x, c) in row.enumerated() where c == mark {
                p.addRect(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell))
            }
        }
        return p
    }

    /// Menu bar version: a template image, with the glint left transparent.
    static func menuBarImage(_ description: String) -> NSImage {
        let img = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setShouldAntialias(false)
            ctx.addPath(path("#", cell: 1).cgPath)
            ctx.setFillColor(.black)
            ctx.fillPath()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = description
        return img
    }
}

/// Use a multiple of 14 for `size`, so the pixels land on whole points.
struct GlintMark: View {
    var size: CGFloat = 28
    var body: some View {
        Canvas(opaque: false) { ctx, s in
            let cell = s.width / CGFloat(PixelBall.side)
            ctx.fill(PixelBall.path("#", cell: cell), with: .color(Theme.accent), style: FillStyle(antialiased: false))
            ctx.fill(PixelBall.path("o", cell: cell), with: .color(.white), style: FillStyle(antialiased: false))
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Glint")
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }
    static var withMouse: NSScreen {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main ?? screens[0]
    }
}

enum Paths {
    static let recordings: URL = FileManager.default
        .urls(for: .moviesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Glint", isDirectory: true)
    static let exports = recordings.appendingPathComponent("Exports", isDirectory: true)

    /// Hidden folder with per-recording sidecar data (events.json, camera.mov, temp segments).
    static let metaRoot = recordings.appendingPathComponent(".meta", isDirectory: true)

    static func ensure() {
        try? FileManager.default.createDirectory(at: exports, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: metaRoot, withIntermediateDirectories: true)
    }
    static func newName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Glint \(f.string(from: Date()))"
    }
    static func metaDir(name: String) -> URL { metaRoot.appendingPathComponent(name, isDirectory: true) }
    static func metaDir(for recording: URL) -> URL { metaDir(name: recording.deletingPathExtension().lastPathComponent) }
}

func formatDuration(_ t: Double) -> String {
    let s = max(0, Int(t.rounded(.down)))
    if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60) }
    return String(format: "%02d:%02d", s / 60, s % 60)
}
