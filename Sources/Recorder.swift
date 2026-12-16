import Foundation
import ScreenCaptureKit
import AVFoundation

/// SCStream + SCRecordingOutput. Pausing ends the current file segment; resuming starts a new one.
/// Segments are joined after stop.
final class Recorder: NSObject, SCStreamDelegate, SCStreamOutput, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private var current: SCRecordingOutput?
    private(set) var segments: [URL] = []
    private var dir: URL?
    private let lock = NSLock()
    private var finished = Set<ObjectIdentifier>()
    private var outputs: [SCRecordingOutput] = []   // keep alive so identifiers can't be reused
    private var generation = 0
    private var streamDead = false
    private var anchorPending = false
    private var waiters: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    private let queue = DispatchQueue(label: "glint.capture", qos: .userInitiated)
    let timeline = Timeline()

    /// Called on the main queue when the system stops the stream (e.g. from the menu bar indicator).
    var onExternalStop: (() -> Void)?

    func start(filter: SCContentFilter, config: SCStreamConfiguration, segmentsDir: URL) async throws {
        timeline.reset()
        segments = []
        lock.lock()
        generation += 1
        finished.removeAll()
        waiters.removeAll()
        outputs.removeAll()
        streamDead = false
        lock.unlock()
        dir = segmentsDir
        let s = SCStream(filter: filter, configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if config.capturesAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if config.captureMicrophone { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        stream = s
        do {
            try addSegment()
            try await s.startCapture()
        } catch {
            stream = nil; current = nil
            throw error
        }
    }

    private func addSegment() throws {
        guard let s = stream, let dir else { return }
        let url = dir.appendingPathComponent("segment-\(segments.count).mov")
        let rc = SCRecordingOutputConfiguration()
        rc.outputURL = url
        rc.outputFileType = .mov
        rc.videoCodecType = .h264
        let ro = SCRecordingOutput(configuration: rc, delegate: self)
        try s.addRecordingOutput(ro)
        lock.lock(); outputs.append(ro); lock.unlock()
        current = ro
        segments.append(url)
    }

    func pause() async {
        guard let s = stream, let ro = current else { return }
        current = nil
        timeline.pause()
        do { try s.removeRecordingOutput(ro) } catch { NSLog("Glint pause: \(error)") }
        await waitFinish(ro)
    }

    func resume() throws {
        guard stream != nil, current == nil else { return }
        try addSegment()
    }

    /// Stops capture, waits for the last segment to be written, returns the non-empty segments.
    func stop() async -> [URL] {
        guard let s = stream else { return [] }
        let ro = current
        current = nil
        timeline.pause()
        lock.lock(); let dead = streamDead; lock.unlock()
        if !dead {
            do { try await s.stopCapture() } catch { NSLog("Glint stopCapture: \(error)") }
        }
        if let ro { await waitFinish(ro, timeout: dead ? 1.5 : 5) }
        stream = nil
        return segments.filter {
            let size = (try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size > 0
        }
    }

    private func waitFinish(_ ro: SCRecordingOutput, timeout: Double = 5) async {
        let id = ObjectIdentifier(ro)
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if finished.contains(id) { lock.unlock(); c.resume(); return }
            waiters[id] = c
            let gen = generation
            lock.unlock()
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { self.markFinished(id, generation: gen) }
        }
    }

    private func markFinished(_ id: ObjectIdentifier, generation gen: Int? = nil) {
        lock.lock()
        if let gen, gen != generation { lock.unlock(); return }
        finished.insert(id)
        let c = waiters.removeValue(forKey: id)
        lock.unlock()
        c?.resume()
    }

    // MARK: SCStreamOutput
    /// Anchor recording time to the first real frame of each segment, so the cursor/clicks line up exactly.
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        lock.lock()
        guard anchorPending else { lock.unlock(); return }
        anchorPending = false
        lock.unlock()
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let now = Timeline.hostNow
        let h = pts.isValid && abs(pts.seconds - now) < 1 ? pts.seconds : now
        timeline.startOrResume(at: h)
    }

    // MARK: SCRecordingOutputDelegate
    func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        lock.lock(); anchorPending = true; let gen = generation; lock.unlock()
        // Fallback if no frame arrives promptly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            self.lock.lock()
            let still = self.anchorPending && gen == self.generation
            if still { self.anchorPending = false }
            self.lock.unlock()
            if still { self.timeline.startOrResume() }
        }
    }
    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        markFinished(ObjectIdentifier(recordingOutput))
    }
    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        NSLog("Glint recording failed: \(error)")
        markFinished(ObjectIdentifier(recordingOutput))
    }

    // MARK: SCStreamDelegate
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("Glint stream stopped: \(error)")
        lock.lock(); streamDead = true; lock.unlock()
        DispatchQueue.main.async { self.onExternalStop?() }
    }

    /// Joins segments into one movie (or just moves a single segment into place).
    static func merge(_ segs: [URL], to out: URL) async throws {
        if segs.count == 1 {
            try FileManager.default.moveItem(at: segs[0], to: out)
            return
        }
        let comp = AVMutableComposition()
        var cursor = CMTime.zero
        for u in segs {
            let a = AVURLAsset(url: u)
            let d = try await a.load(.duration)
            try await comp.insertTimeRange(CMTimeRange(start: .zero, duration: d), of: a, at: cursor)
            cursor = cursor + d
        }
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            throw NSError(domain: "Glint", code: 10, userInfo: [NSLocalizedDescriptionKey: "Could not join recording segments."])
        }
        try await ex.export(to: out, as: .mov)
    }
}
