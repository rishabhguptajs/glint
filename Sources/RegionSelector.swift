import AppKit

private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private final class SelectionView: NSView {
    var startPoint: NSPoint?
    var rect: NSRect?
    var onDone: ((NSRect?) -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()

        if let r = rect {
            NSColor.clear.setFill()
            r.fill(using: .copy)
            let path = NSBezierPath(rect: r.insetBy(dx: -1, dy: -1))
            path.lineWidth = 2
            Theme.accentNS.setStroke()
            path.stroke()
            drawLabel("\(Int(r.width)) × \(Int(r.height))",
                      at: NSPoint(x: r.midX, y: r.minY - 22))
        }
        if rect == nil {
            drawLabel("Drag to select an area  ·  Esc to cancel",
                      at: NSPoint(x: bounds.midX, y: bounds.maxY - 120))
        }
    }

    private func drawLabel(_ s: String, at p: NSPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ]
        let str = NSAttributedString(string: s, attributes: attrs)
        let size = str.size()
        var box = NSRect(x: p.x - size.width / 2 - 10, y: p.y - 4, width: size.width + 20, height: size.height + 8)
        box.origin.y = max(8, box.origin.y)
        let bg = NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2)
        NSColor(white: 0.08, alpha: 0.9).setFill()
        bg.fill()
        NSColor.white.withAlphaComponent(0.12).setStroke()
        bg.stroke()
        str.draw(at: NSPoint(x: box.minX + 10, y: box.minY + 4))
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = convert(event.locationInWindow, from: nil)
        rect = nil
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        guard let s = startPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        rect = NSRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if let r = rect, r.width > 24, r.height > 24 {
            onDone?(r.integral)
        } else {
            rect = nil; startPoint = nil; needsDisplay = true
        }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onDone?(nil) } else { super.keyDown(with: event) }
    }
}

/// Full-screen overlay on every display to drag out a capture area.
final class RegionSelector {
    static let shared = RegionSelector()
    private var windows: [NSWindow] = []
    private var completion: ((NSScreen, NSRect)?) -> Void = { _ in }

    /// Completion gets the screen and the selected rect in global AppKit screen coordinates.
    func begin(_ completion: @escaping ((NSScreen, NSRect)?) -> Void) {
        self.completion = completion
        NSApp.activate(ignoringOtherApps: true)
        for screen in NSScreen.screens {
            let w = KeyWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let v = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.onDone = { [weak self, weak w] r in
                guard let self else { return }
                if let r, let w {
                    self.finish((screen, w.convertToScreen(r)))
                } else {
                    self.finish(nil)
                }
            }
            w.contentView = v
            w.makeKeyAndOrderFront(nil)
            if NSMouseInRect(NSEvent.mouseLocation, screen.frame, false) {
                w.makeKey()
                w.makeFirstResponder(v)
            }
            windows.append(w)
        }
    }

    func cancel() {
        guard !windows.isEmpty else { return }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
    }

    private func finish(_ result: (NSScreen, NSRect)?) {
        guard !windows.isEmpty else { return }
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        completion(result)
    }
}

/// Dashed outline shown around the area while it is being recorded (excluded from capture).
final class RegionOutline {
    private final class OutlineView: NSView {
        override func draw(_ dirtyRect: NSRect) {
            let p = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
            p.lineWidth = 2
            p.setLineDash([8, 5], count: 2, phase: 0)
            Theme.accentNS.withAlphaComponent(0.9).setStroke()
            p.stroke()
        }
    }
    private var window: NSWindow?

    func show(around rect: NSRect) {
        let f = rect.insetBy(dx: -4, dy: -4)
        let w = NSWindow(contentRect: f, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.hasShadow = false
        w.sharingType = .none
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.contentView = OutlineView(frame: NSRect(origin: .zero, size: f.size))
        w.orderFrontRegardless()
        window = w
    }

    func hide() { window?.orderOut(nil); window = nil }
}
