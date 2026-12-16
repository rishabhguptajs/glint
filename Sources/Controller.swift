import AppKit
import ScreenCaptureKit
import AVFoundation

/// Orchestrates the record flow: pick source → countdown → capture (+ camera + events) → finish → library.
final class Controller: NSObject, SCContentSharingPickerObserver {
    static let shared = Controller()
    private let state = AppState.shared
    private let recorder = Recorder()
    private let outline = RegionOutline()
    private var countdownTask: Task<Void, Never>?
    private var pickerActive = false
    private var tracker: EventTracker?
    private var cameraRecording = false
    private var session: (name: String, dir: URL)?
    private static var askedThisLaunch = false

    /// Name of the recording being written (hidden from the library until done).
    var activeName: String? { session?.name }

    override init() {
        super.init()
        recorder.onExternalStop = { [weak self] in self?.stop() }
    }

    // MARK: Public actions (main thread)

    func toggle() {
        switch state.phase {
        case .idle: begin()
        case .recording, .paused: stop()
        case .countdown, .selecting: cancel()
        case .finishing: break
        }
    }

    func togglePause() {
        switch state.phase {
        case .recording: pause()
        case .paused: resume()
        default: break
        }
    }

    func begin() {
        guard state.phase == .idle else { return }
        Task { @MainActor in
            guard await self.ensureScreenAccess() else { return }
            if self.state.mic {
                let ok = await AVCaptureDevice.requestAccess(for: .audio)
                if !ok { self.state.mic = false }
            }
            switch self.state.source {
            case .display:
                await self.startDisplay(screen: NSScreen.withMouse, globalRect: nil)
            case .area:
                self.state.phase = .selecting
                RegionSelector.shared.begin { result in
                    guard let (screen, rect) = result else { self.state.phase = .idle; return }
                    Task { @MainActor in await self.startDisplay(screen: screen, globalRect: rect) }
                }
            case .window:
                self.state.phase = .selecting
                self.presentPicker()
            }
        }
    }

    func cancel() {
        countdownTask?.cancel()
        countdownTask = nil
        endPicker()
        RegionSelector.shared.cancel()
        outline.hide()
        state.phase = .idle
    }

    private func pause() {
        guard state.phase == .recording else { return }
        state.accumulated = state.elapsed(at: Date())
        state.startedAt = nil
        state.phase = .paused
        Task { await self.recorder.pause() }
    }

    private func resume() {
        guard state.phase == .paused else { return }
        do {
            try recorder.resume()
            state.startedAt = Date()
            state.phase = .recording
        } catch {
            Alerts.show("Couldn't resume", error.localizedDescription)
        }
    }

    func stop(discard: Bool = false, openLibrary: Bool = true) {
        guard state.phase == .recording || state.phase == .paused else { return }
        state.phase = .finishing
        state.startedAt = nil
        Task { @MainActor in
            let segs = await self.recorder.stop()
            let hadCamera = self.cameraRecording
            self.cameraRecording = false
            let cameraOK = hadCamera ? await CameraBubble.shared.stopRecording() : false
            var meta = self.tracker?.stop()
            self.tracker = nil
            self.outline.hide()
            guard let (name, dir) = self.session else { self.state.phase = .idle; return }
            self.session = nil

            if discard || segs.isEmpty {
                try? FileManager.default.removeItem(at: dir)
                self.state.phase = .idle
                return
            }
            let out = Paths.recordings.appendingPathComponent("\(name).mov")
            do {
                try await Recorder.merge(segs, to: out)
                for s in segs { try? FileManager.default.removeItem(at: s) }
                meta?.hasCamera = cameraOK
                if let meta { try JSONEncoder().encode(meta).write(to: dir.appendingPathComponent("events.json")) }
            } catch {
                Alerts.show("Couldn't save the recording", error.localizedDescription)
            }
            self.state.phase = .idle
            if openLibrary, FileManager.default.fileExists(atPath: out.path) {
                LibraryWindow.shared.show(select: out)
            }
        }
    }

    // MARK: Sources

    @MainActor
    private func startDisplay(screen: NSScreen, globalRect: NSRect?) async {
        do {
            if let r = globalRect { outline.show(around: r) }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) ?? content.displays.first else {
                throw NSError(domain: "Glint", code: 1, userInfo: [NSLocalizedDescriptionKey: "No display found."])
            }
            let filter = SCContentFilter(display: display, excludingWindows: ownWindows(in: content))
            let cfg = baseConfig()
            let scale = screen.backingScaleFactor
            var rect = display.frame
            if let r = globalRect {
                // AppKit: bottom-left origin, global. sourceRect: top-left origin, display-local, points.
                let local = NSRect(x: r.minX - screen.frame.minX, y: r.minY - screen.frame.minY, width: r.width, height: r.height)
                let src = CGRect(x: local.minX, y: screen.frame.height - local.maxY, width: local.width, height: local.height)
                cfg.sourceRect = src
                cfg.width = even(local.width * scale)
                cfg.height = even(local.height * scale)
                rect = src.offsetBy(dx: display.frame.minX, dy: display.frame.minY)
            } else {
                cfg.width = even(CGFloat(display.width) * scale)
                cfg.height = even(CGFloat(display.height) * scale)
            }
            await countdownThenStart(filter: filter, config: cfg, captureRect: rect)
        } catch {
            fail(error)
        }
    }

    private func presentPicker() {
        let picker = SCContentSharingPicker.shared
        var cfg = SCContentSharingPickerConfiguration()
        cfg.allowedPickerModes = [.singleWindow]
        if let id = Bundle.main.bundleIdentifier { cfg.excludedBundleIDs = [id] }
        picker.defaultConfiguration = cfg
        picker.add(self)
        picker.isActive = true
        pickerActive = true
        picker.present(using: .window)
    }

    private func endPicker() {
        guard pickerActive else { return }
        pickerActive = false
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor in
            guard self.state.phase == .selecting else { return }
            self.endPicker()
            let cfg = self.baseConfig()
            let scale = CGFloat(filter.pointPixelScale)
            cfg.width = self.even(filter.contentRect.width * scale)
            cfg.height = self.even(filter.contentRect.height * scale)
            let rect = filter.includedWindows.first?.frame ?? CGRect(origin: .zero, size: filter.contentRect.size)
            await self.countdownThenStart(filter: filter, config: cfg, captureRect: rect)
        }
    }

    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in
            self.endPicker()
            if self.state.phase == .selecting { self.state.phase = .idle }
        }
    }

    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in
            self.endPicker()
            self.fail(error)
        }
    }

    // MARK: Helpers

    @MainActor
    private func countdownThenStart(filter: SCContentFilter, config: SCStreamConfiguration, captureRect: CGRect) async {
        let task = Task { @MainActor in
            for n in stride(from: 3, through: 1, by: -1) {
                self.state.phase = .countdown(n)
                try? await Task.sleep(nanoseconds: 850_000_000)
                if Task.isCancelled { return }
            }
            let name = Paths.newName()
            let dir = Paths.metaDir(name: name)
            do {
                Paths.ensure()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                config.showsCursor = !self.state.smoothCursor
                try await self.recorder.start(filter: filter, config: config, segmentsDir: dir)
            } catch {
                try? FileManager.default.removeItem(at: dir)
                self.fail(error)
                return
            }
            self.session = (name, dir)
            self.cameraRecording = self.state.camera &&
                CameraBubble.shared.startRecording(to: dir.appendingPathComponent("camera.mov"), timeline: self.recorder.timeline)
            let meta = RecordingMeta(
                captureRect: captureRect,
                cursorHidden: self.state.smoothCursor,
                keysCaptured: self.state.showKeys && Permissions.accessibilityTrusted,
                hasCamera: self.cameraRecording,
                cameraCorner: CameraBubble.shared.nearestCorner(in: captureRect))
            let t = EventTracker(meta: meta, timeline: self.recorder.timeline)
            t.start()
            self.tracker = t
            self.state.accumulated = 0
            self.state.startedAt = Date()
            self.state.phase = .recording
        }
        countdownTask = task
        await task.value
    }

    private func baseConfig() -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        c.showsCursor = true
        c.queueDepth = 6
        c.capturesAudio = state.systemAudio
        c.excludesCurrentProcessAudio = true
        c.sampleRate = 48_000
        c.channelCount = 2
        if state.mic {
            c.captureMicrophone = true
            let dev = state.micDeviceID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
            if let dev { c.microphoneCaptureDeviceID = dev.uniqueID }
        }
        return c
    }

    /// All of Glint's own windows (bar, outline, library, camera bubble) are kept out of the screen video.
    private func ownWindows(in content: SCShareableContent) -> [SCWindow] {
        let pid = ProcessInfo.processInfo.processIdentifier
        return content.windows.filter { $0.owningApplication?.processID == pid }
    }

    private func even(_ v: CGFloat) -> Int { max(2, Int(v.rounded()) & ~1) }

    @MainActor
    private func ensureScreenAccess() async -> Bool {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            return true
        } catch {
            // macOS already shows its own prompt here; only add ours if it didn't.
            if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() && !Self.askedThisLaunch {
                Self.askedThisLaunch = true
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
            }
            return false
        }
    }

    @MainActor
    private func fail(_ error: Error) {
        outline.hide()
        state.phase = .idle
        Alerts.show("Couldn't start recording", error.localizedDescription)
    }
}
