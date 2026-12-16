import AppKit
import AVFoundation
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins

private final class BubbleView: NSView {
    var onResize: ((CGFloat) -> Void)?
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    override func rightMouseDown(with event: NSEvent) {
        let m = NSMenu()
        for (title, size) in [("Small", 150.0), ("Medium", 220.0), ("Large", 320.0)] {
            let item = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = size
            m.addItem(item)
        }
        m.addItem(.separator())
        let hide = NSMenuItem(title: "Hide Camera", action: #selector(hideCam), keyEquivalent: "")
        hide.target = self
        m.addItem(hide)
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }
    @objc private func pick(_ sender: NSMenuItem) {
        if let s = sender.representedObject as? Double { onResize?(CGFloat(s)) }
    }
    @objc private func hideCam() { AppState.shared.camera = false }
}

/// On-screen webcam bubble (for framing yourself) that also records the camera to its own file.
/// The bubble is excluded from the screen capture; the editor composites the camera track instead,
/// so its shape, size and position can be changed after recording.
final class CameraBubble: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let shared = CameraBubble()
    static let recordSize = CGSize(width: 1280, height: 720)

    private var panel: NSPanel?
    private var view: BubbleView?
    private let imageLayer = CALayer()
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "glint.camera")
    private let frameQueue = DispatchQueue(label: "glint.camera.frames", qos: .userInitiated)
    private var configured = false
    private let ci = CIContext(options: [.cacheIntermediates: false])
    private let segmentation: VNGeneratePersonSegmentationRequest = {
        let r = VNGeneratePersonSegmentationRequest()
        r.qualityLevel = .balanced
        r.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return r
    }()
    private let sequence = VNSequenceRequestHandler()
    private var background: CameraBackground = .none // frameQueue only
    private var displayPx: CGFloat = 440               // frameQueue only

    private let recLock = NSLock()
    private var writer: AVAssetWriter?
    private var writerInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var timeline: Timeline?
    private var lastT: Double = -1

    var windowID: CGWindowID { panel.map { CGWindowID($0.windowNumber) } ?? 0 }
    var isVisible: Bool { panel?.isVisible ?? false }

    func setVisible(_ visible: Bool) { visible ? show() : hide() }
    func setBackground(_ b: CameraBackground) { frameQueue.async { self.background = b } }
    func applyShape() { if let p = panel { resize(to: p.frame.width) } }

    // MARK: Recording

    func startRecording(to url: URL, timeline: Timeline) -> Bool {
        guard isVisible else { return false }
        do {
            let w = try AVAssetWriter(outputURL: url, fileType: .mov)
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(Self.recordSize.width),
                AVVideoHeightKey: Int(Self.recordSize.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
            ]
            let inp = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            inp.expectsMediaDataInRealTime = true
            let ad = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: inp, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(Self.recordSize.width),
                kCVPixelBufferHeightKey as String: Int(Self.recordSize.height),
            ])
            guard w.canAdd(inp) else { return false }
            w.add(inp)
            guard w.startWriting() else { return false }
            w.startSession(atSourceTime: .zero)
            recLock.lock()
            writer = w; writerInput = inp; adaptor = ad; self.timeline = timeline; lastT = -1
            recLock.unlock()
            return true
        } catch {
            NSLog("Glint camera writer: \(error)")
            return false
        }
    }

    /// Finishes the camera file. Returns false if no frames were written.
    func stopRecording() async -> Bool {
        recLock.lock()
        let w = writer, inp = writerInput, wrote = lastT >= 0
        writer = nil; writerInput = nil; adaptor = nil; timeline = nil
        recLock.unlock()
        guard let w, let inp else { return false }
        if !wrote { w.cancelWriting(); return false }
        inp.markAsFinished()
        await w.finishWriting()
        return w.status == .completed
    }

    /// Which corner of the captured area the bubble is closest to (CG global coords).
    func nearestCorner(in rect: CGRect) -> CameraCorner {
        guard let f = panel?.frame else { return .bottomLeft }
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let c = CGPoint(x: f.midX, y: primaryH - f.midY)
        let left = c.x < rect.midX, top = c.y < rect.midY
        return top ? (left ? .topLeft : .topRight) : (left ? .bottomLeft : .bottomRight)
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        var img = CIImage(cvPixelBuffer: pb)
        if background != .none { img = applyBackground(img, pb) }

        // Aspect-fill into 1280×720.
        let T = Self.recordSize
        let e = img.extent
        let sc = max(T.width / e.width, T.height / e.height)
        img = img.transformed(by: CGAffineTransform(scaleX: sc, y: sc))
        let e2 = img.extent
        img = img.transformed(by: CGAffineTransform(translationX: -(e2.minX + (e2.width - T.width) / 2),
                                                    y: -(e2.minY + (e2.height - T.height) / 2)))
            .cropped(to: CGRect(origin: .zero, size: T))

        // Square preview for the bubble.
        let side = T.height
        let k = displayPx / side
        let disp = img.cropped(to: CGRect(x: (T.width - side) / 2, y: 0, width: side, height: side))
            .transformed(by: CGAffineTransform(translationX: -(T.width - side) / 2, y: 0).concatenating(CGAffineTransform(scaleX: k, y: k)))
        if let cg = ci.createCGImage(disp, from: CGRect(x: 0, y: 0, width: displayPx, height: displayPx)) {
            DispatchQueue.main.async {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                self.imageLayer.contents = cg
                CATransaction.commit()
            }
        }
        write(img, sb)
    }

    private func applyBackground(_ img: CIImage, _ pb: CVPixelBuffer) -> CIImage {
        do { try sequence.perform([segmentation], on: pb) } catch { return img }
        guard let m = segmentation.results?.first?.pixelBuffer else { return img }
        var mask = CIImage(cvPixelBuffer: m)
        mask = mask.transformed(by: CGAffineTransform(scaleX: img.extent.width / mask.extent.width,
                                                      y: img.extent.height / mask.extent.height))
        let bg: CIImage
        switch background {
        case .none: return img
        case .blur:
            bg = img.clampedToExtent().applyingGaussianBlur(sigma: 22).cropped(to: img.extent)
        case .studio:
            let g = CIFilter.linearGradient()
            g.point0 = CGPoint(x: 0, y: img.extent.maxY)
            g.point1 = CGPoint(x: 0, y: img.extent.minY)
            g.color0 = CIColor(red: 0.20, green: 0.20, blue: 0.26)
            g.color1 = CIColor(red: 0.05, green: 0.05, blue: 0.07)
            bg = (g.outputImage ?? CIImage(color: .black)).cropped(to: img.extent)
        }
        return img.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: bg,
            kCIInputMaskImageKey: mask,
        ])
    }

    private func write(_ img: CIImage, _ sb: CMSampleBuffer) {
        recLock.lock(); defer { recLock.unlock() }
        guard let ad = adaptor, let inp = writerInput, let tl = timeline,
              inp.isReadyForMoreMediaData, let pool = ad.pixelBufferPool else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sb)
        let clock = session.synchronizationClock ?? CMClockGetHostTimeClock()
        let host = CMSyncConvertTime(pts, from: clock, to: CMClockGetHostTimeClock()).seconds
        guard let t = tl.time(atHost: host), t > lastT + 0.001 else { return }
        var buf: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf)
        guard let buf else { return }
        ci.render(img, to: buf, bounds: CGRect(origin: .zero, size: Self.recordSize), colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        if ad.append(buf, withPresentationTime: CMTime(seconds: t, preferredTimescale: 6000)) { lastT = t }
    }

    // MARK: Window

    private func show() {
        AVCaptureDevice.requestAccess(for: .video) { ok in
            DispatchQueue.main.async {
                guard ok else {
                    AppState.shared.camera = false
                    Alerts.show("Camera access is off",
                                "Turn on Glint in System Settings → Privacy & Security → Camera.",
                                settingsURL: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
                    return
                }
                self.present()
            }
        }
    }

    private func hide() {
        panel?.orderOut(nil)
        sessionQueue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func present() {
        if panel == nil { build() }
        panel?.orderFrontRegardless()
        sessionQueue.async {
            if !self.configured { self.configure() }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
        if let dev = AVCaptureDevice.default(for: .video),
           let input = try? AVCaptureDeviceInput(device: dev),
           session.canAddInput(input) {
            session.addInput(input)
        }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        configured = true
    }

    private func build() {
        let size: CGFloat = 220
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let p = NSPanel(contentRect: NSRect(x: vf.minX + 40, y: vf.minY + 40, width: size, height: size),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .floating
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false

        let v = BubbleView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        v.wantsLayer = true
        v.layer?.backgroundColor = NSColor(white: 0.08, alpha: 1).cgColor
        v.layer?.masksToBounds = true
        v.layer?.cornerCurve = .continuous
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.setAffineTransform(CGAffineTransform(scaleX: -1, y: 1)) // mirror, like a mirror
        v.layer?.addSublayer(imageLayer)
        v.onResize = { [weak self] s in self?.resize(to: s) }

        p.contentView = v
        panel = p
        view = v
        resize(to: size)
    }

    /// Moves the bubble into the bottom-left of `rect` (AppKit global coords) unless it's already inside.
    @discardableResult
    func moveInside(_ rect: NSRect) -> Bool {
        guard let p = panel, p.isVisible, !rect.contains(p.frame) else { return false }
        p.setFrameOrigin(NSPoint(x: rect.minX + 24, y: rect.minY + 24))
        return true
    }

    func resize(to size: CGFloat) {
        guard let p = panel, let v = view else { return }
        var f = p.frame
        let cx = f.midX, cy = f.midY
        f.size = NSSize(width: size, height: size)
        f.origin = NSPoint(x: cx - size / 2, y: cy - size / 2)
        p.setFrame(f, display: true, animate: true)
        v.frame = NSRect(x: 0, y: 0, width: size, height: size)
        v.layer?.cornerRadius = AppState.shared.cameraShape == .circle ? size / 2 : size * 0.22
        v.layer?.borderWidth = max(2, size / 70)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        imageLayer.bounds = v.bounds
        imageLayer.position = CGPoint(x: size / 2, y: size / 2)
        CATransaction.commit()
        p.invalidateShadow()
        let px = size * (p.screen?.backingScaleFactor ?? 2)
        frameQueue.async { self.displayPx = px }
    }
}

enum Alerts {
    static func show(_ title: String, _ body: String, settingsURL: String? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = body
        a.alertStyle = .informational
        if settingsURL != nil {
            a.addButton(withTitle: "Open System Settings")
            a.addButton(withTitle: "Not Now")
        } else {
            a.addButton(withTitle: "OK")
        }
        if a.runModal() == .alertFirstButtonReturn, let s = settingsURL, let u = URL(string: s) {
            NSWorkspace.shared.open(u)
        }
    }
}
