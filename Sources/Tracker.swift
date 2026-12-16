import AppKit
import CoreMedia

/// Maps host-clock time to "recording time": starts when the first segment starts, freezes while paused.
final class Timeline {
    private let lock = NSLock()
    private var startHost: Double?
    private var pausedAccum = 0.0
    private var pausedAt: Double?

    static var hostNow: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    func reset() {
        lock.lock(); startHost = nil; pausedAccum = 0; pausedAt = nil; lock.unlock()
    }
    func startOrResume(at h: Double = Timeline.hostNow) {
        lock.lock()
        if startHost == nil { startHost = h }
        else if let p = pausedAt { pausedAccum += h - p; pausedAt = nil }
        lock.unlock()
    }
    func pause(at h: Double = Timeline.hostNow) {
        lock.lock()
        if startHost != nil && pausedAt == nil { pausedAt = h }
        lock.unlock()
    }
    func time(atHost h: Double) -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard let s = startHost, pausedAt == nil else { return nil }
        let t = h - s - pausedAccum
        return t >= 0 ? t : nil
    }
}

struct Sample: Codable { var t: Double; var x: Double; var y: Double }
struct KeyEvent: Codable { var t: Double; var label: String }
/// A text-selection gesture: a drag (x0,y0 → x1,y1) or a double/triple click (both points equal).
struct Selection: Codable { var t0: Double; var t1: Double; var x0: Double; var y0: Double; var x1: Double; var y1: Double }

/// Sidecar data saved next to every recording. Positions are normalized (0…1, top-left origin)
/// within the captured area.
struct RecordingMeta: Codable {
    var version = 1
    var captureRect: CGRect          // global CG coords (points, top-left origin)
    var cursorHidden: Bool           // true → system cursor not in video; we draw our own
    var keysCaptured: Bool
    var hasCamera: Bool
    var cameraCorner: CameraCorner
    var mouse: [Sample] = []
    var clicks: [Sample] = []
    var keys: [KeyEvent] = []
    var selections: [Selection]? = []   // optional: older recordings don't have these
    var plainClicks: [Double]? = []     // single clicks without a drag (they clear a selection)
}

/// Logs mouse position (60 Hz), clicks and keyboard shortcuts while recording.
final class EventTracker {
    private(set) var meta: RecordingMeta
    private let timeline: Timeline
    private var timer: Timer?
    private var monitors: [Any] = []
    private var last: NSPoint?
    private var pendingDown: (t: Double, x: Double, y: Double, count: Int)?

    init(meta: RecordingMeta, timeline: Timeline) {
        self.meta = meta
        self.timeline = timeline
    }

    func start() {
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.sampleMouse() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: clickMask, handler: { [weak self] _ in self?.click() }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: clickMask, handler: { [weak self] e in self?.click(); return e }) { monitors.append(m) }
        let selMask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: selMask, handler: { [weak self] e in self?.selectionEvent(e) }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: selMask, handler: { [weak self] e in self?.selectionEvent(e); return e }) { monitors.append(m) }
        if meta.keysCaptured {
            if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in self?.key(e) }) { monitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in self?.key(e); return e }) { monitors.append(m) }
        }
    }

    func stop() -> RecordingMeta {
        timer?.invalidate(); timer = nil
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
        return meta
    }

    private func now() -> Double? { timeline.time(atHost: Timeline.hostNow) }

    private func norm(_ p: NSPoint) -> (Double, Double) {
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let r = meta.captureRect
        let x = (p.x - r.minX) / max(r.width, 1)
        let y = ((primaryH - p.y) - r.minY) / max(r.height, 1)
        return (Double(x), Double(y))
    }

    private func sampleMouse() {
        guard let t = now() else { return }
        let p = NSEvent.mouseLocation
        if p != last || meta.mouse.isEmpty {
            last = p
            let (x, y) = norm(p)
            meta.mouse.append(Sample(t: t, x: x, y: y))
        }
    }

    private func click() {
        guard let t = now() else { return }
        let (x, y) = norm(NSEvent.mouseLocation)
        meta.clicks.append(Sample(t: t, x: x, y: y))
    }

    private func selectionEvent(_ e: NSEvent) {
        guard let t = now() else { pendingDown = nil; return }
        let (x, y) = norm(NSEvent.mouseLocation)
        if e.type == .leftMouseDown {
            pendingDown = (t, x, y, e.clickCount)
            return
        }
        guard let d = pendingDown else { return }
        pendingDown = nil
        let r = meta.captureRect
        let dist = hypot((x - d.x) * r.width, (y - d.y) * r.height) // points
        if dist > 8 || d.count >= 2 {
            meta.selections?.append(Selection(t0: d.t, t1: t, x0: d.x, y0: d.y, x1: x, y1: y))
        } else {
            meta.plainClicks?.append(d.t)
        }
    }

    private func key(_ e: NSEvent) {
        guard let t = now(), let label = KeyLabel.make(e) else { return }
        meta.keys.append(KeyEvent(t: t, label: label))
    }
}

/// Only shortcuts (⌘/⌃/⌥ combos) and navigation keys are recorded — never plain typing.
enum KeyLabel {
    private static let special: [UInt16: String] = [
        36: "↩", 76: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "esc", 117: "⌦",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "PgUp", 121: "PgDn",
    ]
    static func make(_ e: NSEvent) -> String? {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods = ""
        if f.contains(.control) { mods += "⌃" }
        if f.contains(.option) { mods += "⌥" }
        if f.contains(.shift) { mods += "⇧" }
        if f.contains(.command) { mods += "⌘" }
        let hasMod = f.contains(.command) || f.contains(.control) || f.contains(.option)
        if let s = special[e.keyCode] {
            if s == "Space" && !hasMod { return nil }
            return mods + s
        }
        guard hasMod else { return nil }
        let ch = (e.charactersIgnoringModifiers ?? "").uppercased()
        guard !ch.isEmpty, ch.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return nil }
        return mods + ch
    }
}
