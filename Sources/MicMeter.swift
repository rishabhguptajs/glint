import AVFoundation
import QuartzCore

/// Live input level for the selected microphone, published to AppState.micLevel.
final class MicMeter: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    static let shared = MicMeter()
    private var session: AVCaptureSession?
    private var deviceID: String?
    private let q = DispatchQueue(label: "glint.meter")
    private var lastPublish = 0.0
    private var smoothed: Float = 0

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    func update(running: Bool, deviceID: String?) {
        q.async {
            guard running, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                self.session?.stopRunning(); self.session = nil; self.deviceID = nil
                DispatchQueue.main.async { AppState.shared.micLevel = 0 }
                return
            }
            if self.session != nil && self.deviceID == deviceID { return }
            self.session?.stopRunning()
            let dev = deviceID.flatMap { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
            guard let dev, let input = try? AVCaptureDeviceInput(device: dev) else { self.session = nil; return }
            let s = AVCaptureSession()
            s.beginConfiguration()
            if s.canAddInput(input) { s.addInput(input) }
            let out = AVCaptureAudioDataOutput()
            out.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false,
            ]
            out.setSampleBufferDelegate(self, queue: self.q)
            if s.canAddOutput(out) { s.addOutput(out) }
            s.commitConfiguration()
            s.startRunning()
            self.session = s
            self.deviceID = deviceID
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let bb = CMSampleBufferGetDataBuffer(sb) else { return }
        var len = 0
        var ptr: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(bb, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &len, dataPointerOut: &ptr) == kCMBlockBufferNoErr,
              let p = ptr, len >= 4 else { return }
        let n = len / 4
        let f = UnsafeRawPointer(p).assumingMemoryBound(to: Float.self)
        var sum: Float = 0
        for i in 0..<n { sum += f[i] * f[i] }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 1e-6))
        let level = max(0, min(1, (db + 55) / 50))
        smoothed = max(level, smoothed * 0.82)
        let now = CACurrentMediaTime()
        guard now - lastPublish > 0.05 else { return }
        lastPublish = now
        let v = smoothed
        DispatchQueue.main.async { AppState.shared.micLevel = v }
    }
}
