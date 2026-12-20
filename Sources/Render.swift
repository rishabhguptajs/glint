import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: - Style

struct Backdrop: Identifiable, Equatable {
    let id: String
    let hex: [UInt32]

    var nsColors: [NSColor] {
        hex.map { NSColor(srgbRed: CGFloat(($0 >> 16) & 0xFF) / 255, green: CGFloat(($0 >> 8) & 0xFF) / 255, blue: CGFloat($0 & 0xFF) / 255, alpha: 1) }
    }
    var colors: [Color] { nsColors.map { Color(nsColor: $0) } }

    static let all: [Backdrop] = [
        Backdrop(id: "Ember", hex: [0xFF5A36, 0xFF2D87, 0x7B2BFF]),
        Backdrop(id: "Dusk", hex: [0x1E1B4B, 0x7C3AED, 0xF472B6]),
        Backdrop(id: "Ocean", hex: [0x38BDF8, 0x2563EB, 0x1E1B4B]),
        Backdrop(id: "Mint", hex: [0x6EE7B7, 0x10B981, 0x0E7490]),
        Backdrop(id: "Peach", hex: [0xFED7AA, 0xFB923C, 0xF43F5E]),
        Backdrop(id: "Aurora", hex: [0x22D3EE, 0x818CF8, 0xC084FC]),
        Backdrop(id: "Graphite", hex: [0x3F3F46, 0x18181B, 0x09090B]),
        Backdrop(id: "Paper", hex: [0xFAFAF9, 0xE7E5E4, 0xD6D3D1]),
    ]
    static func named(_ id: String) -> Backdrop { all.first { $0.id == id } ?? all[0] }
}

enum CanvasAspect: String, CaseIterable, Identifiable {
    case auto = "Auto", wide = "16:9", square = "1:1", portrait = "4:5", tall = "9:16"
    var id: String { rawValue }
    var ratio: CGFloat? {
        switch self {
        case .auto: return nil
        case .wide: return 16.0 / 9.0
        case .square: return 1
        case .portrait: return 4.0 / 5.0
        case .tall: return 9.0 / 16.0
        }
    }
}

enum Resolution: String, CaseIterable, Identifiable {
    case p1080 = "1080p", p4k = "4K"
    var id: String { rawValue }
    var short: CGFloat { self == .p4k ? 2160 : 1080 }
}

enum Quality: String, CaseIterable, Identifiable {
    case high = "High", small = "Small file"
    var id: String { rawValue }
}

enum ZoomLevel: String, CaseIterable, Identifiable {
    case off = "Off", subtle = "Subtle", medium = "Medium", strong = "Strong"
    var id: String { rawValue }
    var factor: CGFloat {
        switch self {
        case .off: return 1
        case .subtle: return 1.4
        case .medium: return 1.8
        case .strong: return 2.3
        }
    }
}

enum CamBorder: String, CaseIterable, Identifiable {
    case none = "None", white = "White", accent = "Red"
    var id: String { rawValue }
}

enum Platform: String, CaseIterable, Identifiable {
    case x = "X", youtube = "YouTube", linkedin = "LinkedIn", reels = "Reels/TikTok"
    var id: String { rawValue }
    func apply(_ s: inout ExportStyle) {
        switch self {
        case .x: s.aspect = .wide; s.resolution = .p1080; s.quality = .high
        case .youtube: s.aspect = .wide; s.resolution = .p4k; s.quality = .high
        case .linkedin: s.aspect = .square; s.resolution = .p1080; s.quality = .high
        case .reels: s.aspect = .tall; s.resolution = .p1080; s.quality = .high
        }
    }
    func matches(_ s: ExportStyle) -> Bool {
        var c = s
        apply(&c)
        return c == s
    }
}

struct ExportStyle: Equatable {
    var backdrop = "Ember"
    var padding: Double = 0.08          // fraction of the canvas' short side
    var corner: Double = 0.016          // fraction of the content width
    var shadow = true
    var aspect: CanvasAspect = .auto
    var resolution: Resolution = .p1080
    var quality: Quality = .high
    var zoom: ZoomLevel = .medium
    var cursorScale: Double = 1.5
    var showClicks = true
    var showKeys = true
    var camShape: CameraShape = .circle
    var camSize: Double = 0.3           // fraction of the content's short side
    var camCorner: CameraCorner = .bottomLeft
    var camBorder: CamBorder = .white
}

// MARK: - Layout

struct ExportLayout {
    let canvas: CGSize
    let content: CGRect   // top-left origin, canvas units
    let radius: CGFloat

    static func even(_ s: CGSize) -> CGSize {
        CGSize(width: CGFloat(max(2, Int(s.width.rounded()) & ~1)), height: CGFloat(max(2, Int(s.height.rounded()) & ~1)))
    }

    static func canvasSize(natural n: CGSize, style: ExportStyle) -> CGSize {
        let n = CGSize(width: max(n.width, 2), height: max(n.height, 2))
        let a: CGFloat
        if let r = style.aspect.ratio {
            a = r
        } else {
            let pad = CGFloat(style.padding) * min(n.width, n.height)
            a = (n.width + 2 * pad) / (n.height + 2 * pad)
        }
        let short = style.resolution.short
        return even(a >= 1 ? CGSize(width: short * a, height: short) : CGSize(width: short, height: short / a))
    }

    static func fit(_ s: CGSize, in box: CGSize) -> CGSize {
        let k = min(1, box.width / s.width, box.height / s.height)
        return even(CGSize(width: s.width * k, height: s.height * k))
    }

    static func make(canvas: CGSize, natural n: CGSize, style: ExportStyle) -> ExportLayout {
        let n = CGSize(width: max(n.width, 2), height: max(n.height, 2))
        let pad = CGFloat(style.padding) * min(canvas.width, canvas.height)
        let availW = canvas.width - 2 * pad, availH = canvas.height - 2 * pad
        let s = min(availW / n.width, availH / n.height)
        let size = CGSize(width: (n.width * s).rounded(), height: (n.height * s).rounded())
        let origin = CGPoint(x: ((canvas.width - size.width) / 2).rounded(), y: ((canvas.height - size.height) / 2).rounded())
        return ExportLayout(canvas: canvas, content: CGRect(origin: origin, size: size), radius: CGFloat(style.corner) * size.width)
    }
}

// MARK: - Motion (precomputed cursor path, zoom camera, overlays)

final class Motion {
    static let fps: Double = 60
    let cursor: [CGPoint]   // normalized, top-left origin, spring-smoothed
    let zoom: [CGFloat]     // 0…1 zoom amount
    let clicks: [Sample]
    let keys: [KeyEvent]
    let hasMouse: Bool
    var hasClicks: Bool { !clicks.isEmpty }
    let selections: [Selection]
    var hasSelections: Bool { !selections.isEmpty }
    private let segs: [(Double, Double)]
    private var focusCache: [CGFloat: [CGPoint]] = [:]
    private let cacheLock = NSLock()

    init(meta: RecordingMeta, duration: Double) {
        let n = max(2, Int(duration * Self.fps) + 2)
        clicks = meta.clicks.sorted { $0.t < $1.t }
        keys = meta.keys.sorted { $0.t < $1.t }
        let mouse = meta.mouse.sorted { $0.t < $1.t }
        hasMouse = !mouse.isEmpty

        var cur = [CGPoint](repeating: CGPoint(x: 0.5, y: 0.5), count: n)
        if let first = mouse.first {
            var idx = 0
            func raw(_ t: Double) -> CGPoint {
                while idx + 1 < mouse.count && mouse[idx + 1].t <= t { idx += 1 }
                let a = mouse[idx]
                if t <= a.t || idx + 1 >= mouse.count { return CGPoint(x: a.x, y: a.y) }
                let b = mouse[idx + 1]
                let f = (t - a.t) / max(b.t - a.t, 1e-6)
                return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
            }
            var p = CGPoint(x: first.x, y: first.y), v = CGPoint.zero
            let sub = 4
            let dt = 1.0 / (Self.fps * Double(sub))
            for i in 0..<n {
                for s in 0..<sub {
                    Motion.spring(&p, &v, raw((Double(i) + Double(s) / Double(sub)) / Self.fps), omega: 32, dt: dt)
                }
                cur[i] = p
            }
        }
        cursor = cur

        // Zoom: in when you select text, held while it stays selected, out at the next plain click
        // (which deselects). Back-to-back selections stay zoomed.
        let sels = (meta.selections ?? []).sorted { $0.t0 < $1.t0 }
        let plain = (meta.plainClicks ?? []).sorted()
        selections = sels
        var sg: [(Double, Double)] = []
        for s in sels {
            let end = (plain.first { $0 > s.t1 } ?? duration + 1) + 0.75 // zoom-out starts at the deselecting click
            let start = max(0, s.t0 - 0.1)
            // Same zoom only if it began before the deselecting click; otherwise zoom fully out first.
            if let last = sg.last, start < last.1 - 0.75 {
                sg[sg.count - 1].1 = max(last.1, end)
            } else {
                sg.append((start, end))
            }
        }
        segs = sg
        let up = 0.5, down = 0.65
        var z = [CGFloat](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / Self.fps
            var a = 0.0
            for s in sg where t > s.0 && t < s.1 {
                a = max(a, Motion.ease(min(1, (t - s.0) / up, (s.1 - t) / down)))
            }
            z[i] = CGFloat(a)
        }
        zoom = z
    }

    /// Where the zoomed view looks, for a zoom factor. Snaps onto the selection as a zoom begins,
    /// holds still while the cursor stays in the middle of the view, re-aims on each finished selection,
    /// and pans quickly (but smoothly) only when the cursor nears an edge.
    func focus(factor f: CGFloat) -> [CGPoint] {
        cacheLock.lock(); defer { cacheLock.unlock() }
        if let c = focusCache[f] { return c }
        let n = cursor.count
        var out = [CGPoint](repeating: CGPoint(x: 0.5, y: 0.5), count: n)
        let half = 0.5 / max(f, 1)
        let lim = half * 0.7 // cursor may roam the inner 70% of the view before it pans
        func clampT(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(p.x, half), 1 - half), y: min(max(p.y, half), 1 - half))
        }
        var target = CGPoint(x: 0.5, y: 0.5), pos = target, vel = CGPoint.zero
        var segIdx = -1, clickIdx = 0
        let sub = 4
        let dt = 1.0 / (Self.fps * Double(sub))
        for i in 0..<n {
            let t = Double(i) / Self.fps
            func center(_ s: Selection) -> CGPoint { CGPoint(x: (s.x0 + s.x1) / 2, y: (s.y0 + s.y1) / 2) }
            var newSel: Selection?
            while clickIdx < selections.count && selections[clickIdx].t1 <= t { newSel = selections[clickIdx]; clickIdx += 1 }
            if let si = segs.firstIndex(where: { t >= $0.0 && t <= $0.1 }) {
                if si != segIdx {
                    segIdx = si
                    // Start on where the selection begins; it re-aims onto the whole selection when it's done.
                    let first = selections.first { $0.t0 >= segs[si].0 - 0.01 }
                    target = clampT(first.map { CGPoint(x: $0.x0, y: $0.y0) } ?? cursor[i])
                    pos = target; vel = .zero // invisible jump: zoom is ~1× at this moment
                } else if let s = newSel {
                    target = clampT(center(s))
                }
                let c = cursor[i]
                var tx = target
                if c.x > tx.x + lim { tx.x = c.x - lim } else if c.x < tx.x - lim { tx.x = c.x + lim }
                if c.y > tx.y + lim { tx.y = c.y - lim } else if c.y < tx.y - lim { tx.y = c.y + lim }
                target = clampT(tx)
                // Calm drift for small re-aims, quicker when the cursor is running away.
                let far = max(abs(c.x - pos.x), abs(c.y - pos.y)) > lim
                for _ in 0..<sub { Motion.spring(&pos, &vel, target, omega: far ? 16 : 10, dt: dt) }
                // Hard rule: the cursor never leaves the zoomed view.
                let keep = half * 0.9
                if c.x > pos.x + keep { pos.x = c.x - keep; vel.x = max(vel.x, 0) }
                if c.x < pos.x - keep { pos.x = c.x + keep; vel.x = min(vel.x, 0) }
                if c.y > pos.y + keep { pos.y = c.y - keep; vel.y = max(vel.y, 0) }
                if c.y < pos.y - keep { pos.y = c.y + keep; vel.y = min(vel.y, 0) }
                pos = clampT(pos)
            } else {
                segIdx = -1
            }
            out[i] = pos
        }
        focusCache[f] = out
        return out
    }

    private static func spring(_ x: inout CGPoint, _ v: inout CGPoint, _ target: CGPoint, omega: Double, dt: Double) {
        let ax = omega * omega * (target.x - x.x) - 2 * omega * v.x
        let ay = omega * omega * (target.y - x.y) - 2 * omega * v.y
        v.x += ax * dt; v.y += ay * dt
        x.x += v.x * dt; x.y += v.y * dt
    }

    private static func ease(_ x: Double) -> Double {
        let t = max(0, min(1, x))
        return t * t * t * (t * (t * 6 - 15) + 10) // smootherstep
    }

    func index(_ t: Double) -> Int { max(0, min(cursor.count - 1, Int((t * Self.fps).rounded()))) }

    /// The shortcut to show at time t, with its fade alpha.
    func key(at t: Double) -> (String, CGFloat)? {
        var lo = 0, hi = keys.count
        while lo < hi { let mid = (lo + hi) / 2; if keys[mid].t <= t { lo = mid + 1 } else { hi = mid } }
        guard lo > 0 else { return nil }
        let k = keys[lo - 1]
        let age = t - k.t, dur = 1.4
        guard age < dur else { return nil }
        let a = min(1, age / 0.08) * min(1, (dur - age) / 0.3)
        return (k.label, CGFloat(a))
    }
}

// MARK: - Frame renderer

final class FrameRenderer {
    let canvas: CGSize
    let natural: CGSize
    let style: ExportStyle
    let meta: RecordingMeta?
    let motion: Motion?
    private let canvasRect: CGRect
    private let rCI: CGRect
    private let base: CIImage
    private let mask: CIImage
    private let ppp: CGFloat
    private let camRect: CGRect?
    private let camMask: CIImage?
    private let camDecor: CIImage?
    private var keyCache: [String: CIImage] = [:]
    private let focusPath: [CGPoint]?
    private let keyLock = NSLock()

    init(canvas: CGSize, natural: CGSize, style: ExportStyle, meta: RecordingMeta?, motion: Motion?, hasCamera: Bool) {
        self.canvas = canvas
        self.natural = natural
        self.style = style
        self.meta = meta
        self.motion = motion
        focusPath = style.zoom == .off ? nil : motion?.focus(factor: style.zoom.factor)
        canvasRect = CGRect(origin: .zero, size: canvas)
        let L = ExportLayout.make(canvas: canvas, natural: natural, style: style)
        let r = CGRect(x: L.content.minX, y: canvas.height - L.content.maxY, width: L.content.width, height: L.content.height)
        rCI = r
        ppp = meta.map { natural.width / max($0.captureRect.width, 1) } ?? 2

        var b = CIImage(cgImage: Exporter.renderBackground(size: canvas, backdrop: Backdrop.named(style.backdrop)))
        if style.shadow {
            let sh = Self.roundedRect(r.offsetBy(dx: 0, dy: -r.width * 0.012), radius: L.radius, color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.55))
                .applyingGaussianBlur(sigma: Double(r.width * 0.022))
            b = sh.composited(over: b)
        }
        b = b.cropped(to: canvasRect)
        if let cg = GlintCompositor.ci.createCGImage(b, from: canvasRect) { b = CIImage(cgImage: cg) }
        base = b
        mask = Self.roundedRect(r, radius: L.radius, color: CIColor(red: 1, green: 1, blue: 1, alpha: 1))

        if hasCamera {
            let d = (CGFloat(style.camSize) * min(r.width, r.height)).rounded()
            let m = (0.035 * min(r.width, r.height)).rounded()
            let o: CGPoint
            switch style.camCorner {
            case .bottomLeft: o = CGPoint(x: r.minX + m, y: r.minY + m)
            case .bottomRight: o = CGPoint(x: r.maxX - m - d, y: r.minY + m)
            case .topLeft: o = CGPoint(x: r.minX + m, y: r.maxY - m - d)
            case .topRight: o = CGPoint(x: r.maxX - m - d, y: r.maxY - m - d)
            }
            let cr = CGRect(origin: o, size: CGSize(width: d, height: d))
            let rad = style.camShape == .circle ? d / 2 : d * 0.22
            camRect = cr
            camMask = Self.roundedRect(cr, radius: rad, color: CIColor(red: 1, green: 1, blue: 1, alpha: 1))
            let bw = style.camBorder == .none ? 0 : max(2, d * 0.03)
            var decor = Self.roundedRect(cr.insetBy(dx: -bw, dy: -bw).offsetBy(dx: 0, dy: -d * 0.03), radius: rad + bw,
                                         color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.45))
                .applyingGaussianBlur(sigma: Double(d * 0.05))
            if bw > 0 {
                let c = style.camBorder == .white ? CIColor(red: 1, green: 1, blue: 1, alpha: 0.95) : (CIColor(color: Theme.accentNS) ?? CIColor(red: 0.94, green: 0.16, blue: 0.12))
                decor = Self.roundedRect(cr.insetBy(dx: -bw, dy: -bw), radius: rad + bw, color: c).composited(over: decor)
            }
            camDecor = decor
        } else {
            camRect = nil; camMask = nil; camDecor = nil
        }
    }

    func render(screen: CIImage, camera: CIImage?, t: Double) -> CIImage {
        let W = natural.width, H = natural.height
        let i = motion?.index(t) ?? 0

        // Zoom camera
        var z: CGFloat = 1
        var c = CGPoint(x: 0.5, y: 0.5)
        if let m = motion, m.hasMouse, style.zoom != .off {
            z = 1 + (style.zoom.factor - 1) * m.zoom[i]
            c = focusPath?[i] ?? c
        }
        let half = 0.5 / z
        let cx = min(max(c.x, half), 1 - half), cy = min(max(c.y, half), 1 - half)
        let vw = W / z, vh = H / z
        let vx = cx * W - vw / 2, vy = (1 - cy) * H - vh / 2
        let s = rCI.width / W
        let M = CGAffineTransform(translationX: -vx, y: -vy)
            .concatenating(CGAffineTransform(scaleX: z * s, y: z * s))
            .concatenating(CGAffineTransform(translationX: rCI.minX, y: rCI.minY))
        func place(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: CGFloat(x) * W, y: (1 - CGFloat(y)) * H).applying(M) }

        var content = screen.transformed(by: M)

        // Click ripples
        if style.showClicks, let m = motion {
            for click in m.clicks where t >= click.t && t < click.t + 0.5 {
                let k = CGFloat((t - click.t) / 0.5)
                let r = (10 + 28 * k) * ppp * z * s
                let p = place(click.x, click.y)
                let ring = Self.ringImage
                let sc = 2 * r / ring.extent.width
                let img = ring.transformed(by: CGAffineTransform(scaleX: sc, y: sc).concatenating(CGAffineTransform(translationX: p.x - r, y: p.y - r)))
                content = Self.withAlpha(img, 1 - k).composited(over: content)
            }
        }

        // Smooth cursor (drawn by us when the system cursor was hidden during recording)
        if let m = motion, m.hasMouse, meta?.cursorHidden == true {
            let p0 = m.cursor[i]
            let p = place(p0.x, p0.y)
            let img = Self.cursorImage
            let k = (ppp * CGFloat(style.cursorScale) * z * s) / Self.cursorR
            let hot = CGPoint(x: Self.cursorPad * Self.cursorR, y: img.extent.height - Self.cursorPad * Self.cursorR)
            content = img.transformed(by: CGAffineTransform(scaleX: k, y: k)
                .concatenating(CGAffineTransform(translationX: p.x - hot.x * k, y: p.y - hot.y * k)))
                .composited(over: content)
        }

        content = content.cropped(to: rCI).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask,
        ])
        var out = content.composited(over: base)

        // Keyboard shortcuts
        if style.showKeys, let m = motion, let (label, alpha) = m.key(at: t) {
            let img = keyImage(label)
            let p = CGPoint(x: rCI.midX - img.extent.width / 2, y: rCI.minY + rCI.height * 0.06)
            out = Self.withAlpha(img.transformed(by: CGAffineTransform(translationX: p.x.rounded(), y: p.y.rounded())), alpha).composited(over: out)
        }

        // Camera bubble
        if let cam = camera, let cr = camRect, let cm = camMask, let decor = camDecor {
            let e = cam.extent
            let mirrored = cam.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: e.minX + e.maxX, ty: 0))
            let side = min(e.width, e.height)
            let sq = CGRect(x: e.midX - side / 2, y: e.midY - side / 2, width: side, height: side)
            let k = cr.width / side
            let face = mirrored.cropped(to: sq).transformed(by: CGAffineTransform(translationX: -sq.minX, y: -sq.minY)
                .concatenating(CGAffineTransform(scaleX: k, y: k))
                .concatenating(CGAffineTransform(translationX: cr.minX, y: cr.minY)))
                .applyingFilter("CIBlendWithAlphaMask", parameters: [
                    kCIInputBackgroundImageKey: CIImage.empty(),
                    kCIInputMaskImageKey: cm,
                ])
            out = face.composited(over: decor.composited(over: out))
        }
        return out.cropped(to: canvasRect)
    }

    // MARK: Assets

    static func roundedRect(_ r: CGRect, radius: CGFloat, color: CIColor) -> CIImage {
        let f = CIFilter.roundedRectangleGenerator()
        f.extent = r
        f.radius = Float(radius)
        f.color = color
        return f.outputImage ?? CIImage.empty()
    }

    static func withAlpha(_ img: CIImage, _ a: CGFloat) -> CIImage {
        img.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)])
    }

    private static func bitmap(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
    }

    static let cursorR: CGFloat = 4   // pixels per point in the cursor bitmap
    static let cursorPad: CGFloat = 4 // points of padding around the arrow

    /// macOS-style arrow: black with a white outline and a soft shadow. Tip is the hotspot.
    static let cursorImage: CIImage = {
        let R = cursorR, pad = cursorPad
        let w = Int((13 + 2 * pad) * R), h = Int((21 + 2 * pad) * R)
        let ctx = bitmap(w, h)
        let pts: [CGPoint] = [CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 17.5), CGPoint(x: 4.2, y: 13.6), CGPoint(x: 7.0, y: 20.2),
                              CGPoint(x: 10.0, y: 19.0), CGPoint(x: 7.3, y: 12.5), CGPoint(x: 12.9, y: 12.5)]
        let path = CGMutablePath()
        // flip to top-left coords
        let tf = CGAffineTransform(translationX: pad * R, y: CGFloat(h) - pad * R).scaledBy(x: R, y: -R)
        path.addLines(between: pts, transform: tf)
        path.closeSubpath()
        ctx.setLineJoin(.round)
        ctx.setShadow(offset: CGSize(width: 0, height: -1.2 * R), blur: 3 * R, color: CGColor(gray: 0, alpha: 0.45))
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 1))
        ctx.setLineWidth(3.2 * R / 2)
        ctx.addPath(path); ctx.strokePath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.addPath(path); ctx.fillPath()
        return CIImage(cgImage: ctx.makeImage()!)
    }()

    static let ringImage: CIImage = {
        let n = 128
        let ctx = bitmap(n, n)
        let r = CGRect(x: 0, y: 0, width: n, height: n)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        ctx.fillEllipse(in: r.insetBy(dx: 8, dy: 8))
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
        ctx.setLineWidth(6)
        ctx.strokeEllipse(in: r.insetBy(dx: 10, dy: 10))
        return CIImage(cgImage: ctx.makeImage()!)
    }()

    private func keyImage(_ label: String) -> CIImage {
        keyLock.lock(); defer { keyLock.unlock() }
        if let c = keyCache[label] { return c }
        let fontSize = max(12, (0.03 * min(canvas.width, canvas.height)).rounded())
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .kern: fontSize * 0.04,
        ]
        let str = NSAttributedString(string: label, attributes: attrs)
        let ts = str.size()
        let h = Int(ceil(fontSize * 2.1)), w = Int(ceil(ts.width + fontSize * 1.9))
        let ctx = Self.bitmap(w, h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let rect = NSRect(x: 0, y: 0, width: w, height: h).insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height * 0.32, yRadius: rect.height * 0.32)
        NSColor(srgbRed: 0.06, green: 0.06, blue: 0.08, alpha: 0.88).setFill(); path.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke(); path.lineWidth = 1; path.stroke()
        str.draw(at: NSPoint(x: (CGFloat(w) - ts.width) / 2, y: (CGFloat(h) - ts.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        let img = CIImage(cgImage: ctx.makeImage()!)
        keyCache[label] = img
        return img
    }
}

// MARK: - Custom compositor (screen track + camera track → styled frame)

final class GlintInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let screenID: CMPersistentTrackID
    let cameraID: CMPersistentTrackID?
    let renderer: FrameRenderer

    init(timeRange: CMTimeRange, screenID: CMPersistentTrackID, cameraID: CMPersistentTrackID?, renderer: FrameRenderer) {
        self.timeRange = timeRange
        self.screenID = screenID
        self.cameraID = cameraID
        self.renderer = renderer
        requiredSourceTrackIDs = ([screenID] + (cameraID.map { [$0] } ?? [])).map { NSNumber(value: $0) }
    }
}

final class GlintCompositor: NSObject, AVVideoCompositing {
    static let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    private let q = DispatchQueue(label: "glint.compositor", qos: .userInitiated)
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ req: AVAsynchronousVideoCompositionRequest) {
        q.async {
            guard let ins = req.videoCompositionInstruction as? GlintInstruction,
                  let out = req.renderContext.newPixelBuffer() else {
                req.finish(with: NSError(domain: "Glint", code: 20))
                return
            }
            let r = ins.renderer
            let screen = req.sourceFrame(byTrackID: ins.screenID).map { CIImage(cvPixelBuffer: $0) }
                ?? CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: r.natural))
            let cam = ins.cameraID.flatMap { req.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
            let img = r.render(screen: screen, camera: cam, t: req.compositionTime.seconds)
            Self.ci.render(img, to: out, bounds: CGRect(origin: .zero, size: req.renderContext.size), colorSpace: Self.sRGB)
            req.finish(withComposedVideoFrame: out)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}

// MARK: - Project (a recording + its sidecar data, ready to preview/export)

final class Project {
    let url: URL
    let composition: AVMutableComposition
    let screenID: CMPersistentTrackID
    let cameraID: CMPersistentTrackID?
    let natural: CGSize
    let duration: Double
    let meta: RecordingMeta?
    let motion: Motion?

    private init(url: URL, composition: AVMutableComposition, screenID: CMPersistentTrackID, cameraID: CMPersistentTrackID?,
                 natural: CGSize, duration: Double, meta: RecordingMeta?, motion: Motion?) {
        self.url = url; self.composition = composition; self.screenID = screenID; self.cameraID = cameraID
        self.natural = natural; self.duration = duration; self.meta = meta; self.motion = motion
    }

    static func load(_ url: URL) async throws -> Project {
        let asset = AVURLAsset(url: url)
        guard let vt = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "Glint", code: 2, userInfo: [NSLocalizedDescriptionKey: "This file has no video track."])
        }
        let natural = try await vt.load(.naturalSize)
        let dur = try await asset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: dur)
        let comp = AVMutableComposition()
        guard let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw NSError(domain: "Glint", code: 3)
        }
        try cv.insertTimeRange(try await vt.load(.timeRange).intersection(range), of: vt, at: .zero)
        for a in try await asset.loadTracks(withMediaType: .audio) {
            let ar = try await a.load(.timeRange).intersection(range)
            guard !ar.isEmpty, let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            try ca.insertTimeRange(ar, of: a, at: ar.start)
        }

        let dir = Paths.metaDir(for: url)
        var meta: RecordingMeta?
        if let data = try? Data(contentsOf: dir.appendingPathComponent("events.json")) {
            meta = try? JSONDecoder().decode(RecordingMeta.self, from: data)
        }
        var camID: CMPersistentTrackID?
        let camURL = dir.appendingPathComponent("camera.mov")
        if meta?.hasCamera == true, FileManager.default.fileExists(atPath: camURL.path) {
            let ca = AVURLAsset(url: camURL)
            if let ct = try? await ca.loadTracks(withMediaType: .video).first,
               let ctr = try? await ct.load(.timeRange) {
                let r = ctr.intersection(range)
                if !r.isEmpty, let t = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try? t.insertTimeRange(r, of: ct, at: r.start)
                    camID = t.trackID
                }
            }
        }
        let motion = meta.map { Motion(meta: $0, duration: dur.seconds) }
        return Project(url: url, composition: comp, screenID: cv.trackID, cameraID: camID,
                       natural: natural, duration: dur.seconds, meta: meta, motion: motion)
    }

    func canvas(for style: ExportStyle) -> CGSize { ExportLayout.canvasSize(natural: natural, style: style) }

    func videoComposition(style: ExportStyle, canvas: CGSize, fps: Int32? = nil) -> AVMutableVideoComposition {
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = GlintCompositor.self
        vc.renderSize = canvas
        vc.frameDuration = CMTime(value: 1, timescale: fps ?? (style.quality == .small ? 30 : 60))
        let renderer = FrameRenderer(canvas: canvas, natural: natural, style: style, meta: meta, motion: motion, hasCamera: cameraID != nil)
        vc.instructions = [GlintInstruction(timeRange: CMTimeRange(start: .zero, duration: composition.duration),
                                            screenID: screenID, cameraID: cameraID, renderer: renderer)]
        return vc
    }

    /// Editor defaults that fit this recording.
    func defaultStyle() -> ExportStyle {
        var s = ExportStyle()
        let st = AppState.shared
        s.zoom = st.autoZoom ? .medium : .off
        s.showClicks = st.showClicks
        s.showKeys = true
        s.camShape = st.cameraShape
        if let c = meta?.cameraCorner { s.camCorner = c }
        return s
    }
}

// MARK: - Export

enum Exporter {
    static func renderBackground(size: CGSize, backdrop: Backdrop) -> CGImage {
        let w = Int(size.width), h = Int(size.height)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let g = CGGradient(colorsSpace: cs, colors: backdrop.nsColors.map { $0.cgColor } as CFArray, locations: nil)!
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        let glow = CGGradient(colorsSpace: cs, colors: [CGColor(gray: 1, alpha: 0.22), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1])!
        let r = CGFloat(max(w, h)) * 0.7
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 0, y: h), startRadius: 0, endCenter: CGPoint(x: 0, y: h), endRadius: r, options: [])
        return ctx.makeImage()!
    }

    /// Renders the project with `style`. `maxBox` caps the output size (e.g. X's limits).
    static func export(project: Project, style: ExportStyle, maxBox: CGSize? = nil, suffix: String = "",
                       progress: @escaping (Double) -> Void) async throws -> URL {
        var canvas = project.canvas(for: style)
        if let b = maxBox { canvas = ExportLayout.fit(canvas, in: b) }
        let vc = project.videoComposition(style: style, canvas: canvas)
        let asset = project.composition.copy() as! AVComposition
        let preset = style.quality == .small ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw NSError(domain: "Glint", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not create an export session."])
        }
        session.videoComposition = vc
        session.shouldOptimizeForNetworkUse = true

        Paths.ensure()
        let name = project.url.deletingPathExtension().lastPathComponent + suffix
        var out = Paths.exports.appendingPathComponent("\(name).mp4")
        var i = 2
        while FileManager.default.fileExists(atPath: out.path) {
            out = Paths.exports.appendingPathComponent("\(name) \(i).mp4"); i += 1
        }
        let poll = Task {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
        defer { poll.cancel() }
        try await session.export(to: out, as: .mp4)
        progress(1)
        return out
    }
}
