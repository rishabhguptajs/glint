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
    static let accent = Color(red: 1.0, green: 0.36, blue: 0.24)
    static let accent2 = Color(red: 1.0, green: 0.58, blue: 0.26)
    static let accentNS = NSColor(red: 1.0, green: 0.36, blue: 0.24, alpha: 1)
    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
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

struct GlintMark: View {
    var size: CGFloat = 26
    var body: some View {
        ZStack {
            Circle().fill(Theme.accentGradient)
            Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1)
            Image(systemName: "sparkle")
                .font(.system(size: size * 0.5, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.accent.opacity(0.55), radius: 8, y: 1)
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
