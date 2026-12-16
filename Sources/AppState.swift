import SwiftUI
import ApplicationServices

enum SourceMode: String, CaseIterable, Identifiable {
    case display, window, area
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .display: return "display"
        case .window: return "macwindow"
        case .area: return "rectangle.dashed"
        }
    }
    var label: String {
        switch self {
        case .display: return "Full screen"
        case .window: return "Window"
        case .area: return "Area"
        }
    }
}

enum Phase: Equatable {
    case idle
    case selecting
    case countdown(Int)
    case recording
    case paused
    case finishing
}

enum CameraShape: String, CaseIterable, Identifiable, Codable {
    case circle, rounded
    var id: String { rawValue }
    var label: String { self == .circle ? "Circle" : "Rounded" }
}

enum CameraBackground: String, CaseIterable, Identifiable {
    case none, blur, studio
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: return "Off"
        case .blur: return "Blur"
        case .studio: return "Studio"
        }
    }
}

enum CameraCorner: String, CaseIterable, Identifiable, Codable {
    case topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
}

final class AppState: ObservableObject {
    static let shared = AppState()
    private let d = UserDefaults.standard

    @Published var source: SourceMode { didSet { d.set(source.rawValue, forKey: "source") } }
    @Published var mic: Bool { didSet { d.set(mic, forKey: "mic") } }
    @Published var micDeviceID: String? { didSet { d.set(micDeviceID, forKey: "micDeviceID") } }
    @Published var systemAudio: Bool { didSet { d.set(systemAudio, forKey: "systemAudio") } }
    @Published var camera: Bool = false {
        didSet { if camera != oldValue { CameraBubble.shared.setVisible(camera) } }
    }
    @Published var cameraShape: CameraShape {
        didSet { d.set(cameraShape.rawValue, forKey: "cameraShape"); CameraBubble.shared.applyShape() }
    }
    @Published var cameraBackground: CameraBackground {
        didSet { d.set(cameraBackground.rawValue, forKey: "cameraBackground"); CameraBubble.shared.setBackground(cameraBackground) }
    }
    /// Effects (defaults for the editor; smooth cursor and keystrokes also change what gets recorded).
    @Published var autoZoom: Bool { didSet { d.set(autoZoom, forKey: "autoZoom") } }
    @Published var smoothCursor: Bool { didSet { d.set(smoothCursor, forKey: "smoothCursor") } }
    @Published var showClicks: Bool { didSet { d.set(showClicks, forKey: "showClicks") } }
    @Published var showKeys: Bool {
        didSet {
            d.set(showKeys, forKey: "showKeys")
            if showKeys && !oldValue && !Permissions.accessibilityTrusted { Permissions.requestAccessibility() }
        }
    }

    @Published var micLevel: Float = 0
    @Published var pillHovered = false
    @Published var phase: Phase = .idle
    /// Start of the current un-paused stretch, plus time already recorded before it.
    @Published var startedAt: Date?
    @Published var accumulated: TimeInterval = 0

    func elapsed(at date: Date) -> TimeInterval {
        accumulated + (startedAt.map { date.timeIntervalSince($0) } ?? 0)
    }

    private init() {
        let d = UserDefaults.standard
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) as? Bool ?? def }
        source = SourceMode(rawValue: d.string(forKey: "source") ?? "") ?? .display
        mic = b("mic", true)
        micDeviceID = d.string(forKey: "micDeviceID")
        systemAudio = b("systemAudio", true)
        cameraShape = CameraShape(rawValue: d.string(forKey: "cameraShape") ?? "") ?? .circle
        cameraBackground = CameraBackground(rawValue: d.string(forKey: "cameraBackground") ?? "") ?? .none
        autoZoom = b("autoZoom", true)
        smoothCursor = b("smoothCursor", true)
        showClicks = b("showClicks", true)
        showKeys = b("showKeys", false)
    }
}

enum Permissions {
    static var accessibilityTrusted: Bool { AXIsProcessTrusted() }
    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}
