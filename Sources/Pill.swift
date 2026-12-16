import SwiftUI
import AppKit
import AVFoundation

final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

final class PillWindow: ObservableObject {
    static let shared = PillWindow()
    private var panel: PillPanel?
    private var cameraWasOn = false
    @Published private(set) var visible = false

    var isVisible: Bool { visible }

    func show() {
        if panel == nil { build() }
        panel?.orderFrontRegardless()
        visible = true
        if cameraWasOn { cameraWasOn = false; AppState.shared.camera = true }
    }

    /// Hiding the bar also puts the camera away (and brings it back on show) — unless we're recording.
    func hide() {
        panel?.orderOut(nil)
        visible = false
        let s = AppState.shared
        if s.camera && s.phase == .idle {
            cameraWasOn = true
            s.camera = false
        }
    }
    func toggle() { visible ? hide() : show() }

    private func build() {
        let size = NSSize(width: 900, height: 110)
        let vf = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let origin = NSPoint(x: vf.midX - size.width / 2, y: vf.maxY - size.height - 6)
        let p = PillPanel(contentRect: NSRect(origin: origin, size: size),
                          styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                          backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false
        let host = NSHostingView(rootView: PillView().environmentObject(AppState.shared))
        host.frame = NSRect(origin: .zero, size: size)
        p.contentView = host
        panel = p
    }
}

// MARK: - Pieces

struct PillIconButton: View {
    let symbol: String
    var active: Bool = false
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(hover ? 0.75 : 0.45))
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(active ? 0.13 : (hover ? 0.06 : 0)))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .animation(.easeOut(duration: 0.12), value: hover)
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

/// Small chevron that opens a menu, attached to the button before it.
struct PillMenu<Content: View>: View {
    let help: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        Menu(content: content) {
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.45))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 14, height: 32)
        .help(help)
    }
}

struct PillDivider: View {
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 22).padding(.horizontal, 4)
    }
}

struct MicMeterView: View {
    let level: Float
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                let on = level > Float(i) * 0.22 + 0.04
                Capsule()
                    .fill(on ? (i == 3 ? Theme.accent : Color.green.opacity(0.9)) : Color.white.opacity(0.15))
                    .frame(width: 2.5, height: CGFloat(5 + i * 3))
            }
        }
        .frame(width: 18, height: 16)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

struct PulsingDot: View {
    var paused = false
    @State private var on = false
    var body: some View {
        ZStack {
            if !paused {
                Circle().fill(Color.red.opacity(0.35)).frame(width: 18, height: 18)
                    .scaleEffect(on ? 1.0 : 0.4).opacity(on ? 0 : 1)
            }
            Circle().fill(paused ? Color.yellow : Color(red: 1, green: 0.27, blue: 0.23)).frame(width: 9, height: 9)
        }
        .frame(width: 18, height: 18)
        .onAppear { withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { on = true } }
    }
}

// MARK: - Bar

struct PillView: View {
    @EnvironmentObject var s: AppState

    var body: some View {
        HStack(spacing: 4) {
            GlintMark(size: 26)
                .overlay(WindowDragHandle())
                .padding(.leading, 4)
                .help("Drag to move")
            PillDivider()
            content
        }
        .padding(.horizontal, 8)
        .frame(height: 50)
        .background(VisualEffect().clipShape(Capsule()))
        .background(Capsule().fill(Color.black.opacity(0.35)))
        .overlay(Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.18), .white.opacity(0.04)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: s.phase)
        .onHover { s.pillHovered = $0 }
    }

    @ViewBuilder private var content: some View {
        switch s.phase {
        case .idle: idle
        case .selecting: selecting
        case .countdown(let n): countdown(n)
        case .recording, .paused: recording
        case .finishing:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Saving…").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
            }.padding(.horizontal, 10)
        }
    }

    private var micDevices: [AVCaptureDevice] { MicMeter.devices() }

    private var idle: some View {
        HStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(SourceMode.allCases) { m in
                    PillIconButton(symbol: m.icon, active: s.source == m, help: m.label) { s.source = m }
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.04)))
            PillDivider()

            // Microphone + level + device picker
            HStack(spacing: 0) {
                PillIconButton(symbol: s.mic ? "mic.fill" : "mic.slash", active: s.mic,
                               help: s.mic ? "Microphone on" : "Microphone off") { s.mic.toggle() }
                if s.mic { MicMeterView(level: s.micLevel).padding(.leading, 2) }
                PillMenu(help: "Choose microphone") {
                    Picker("Microphone", selection: $s.micDeviceID) {
                        Text("System default").tag(String?.none)
                        ForEach(micDevices, id: \.uniqueID) { d in
                            Text(d.localizedName).tag(Optional(d.uniqueID))
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
            PillIconButton(symbol: s.systemAudio ? "speaker.wave.2.fill" : "speaker.slash", active: s.systemAudio,
                           help: s.systemAudio ? "System audio on" : "System audio off") { s.systemAudio.toggle() }

            // Camera + options
            HStack(spacing: 0) {
                PillIconButton(symbol: s.camera ? "video.fill" : "video.slash", active: s.camera,
                               help: s.camera ? "Camera on" : "Camera off") { s.camera.toggle() }
                PillMenu(help: "Camera options") {
                    Picker("Shape", selection: $s.cameraShape) {
                        ForEach(CameraShape.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Background", selection: $s.cameraBackground) {
                        ForEach(CameraBackground.allCases) { Text($0.label).tag($0) }
                    }
                    Menu("Bubble size") {
                        Button("Small") { CameraBubble.shared.resize(to: 150) }
                        Button("Medium") { CameraBubble.shared.resize(to: 220) }
                        Button("Large") { CameraBubble.shared.resize(to: 320) }
                    }
                }
            }

            // Effects
            Menu {
                    Toggle("Auto-zoom on text selection", isOn: $s.autoZoom)
                    Toggle("Smooth cursor", isOn: $s.smoothCursor)
                    Toggle("Highlight clicks", isOn: $s.showClicks)
                    Toggle("Show keyboard shortcuts", isOn: $s.showKeys)
                    if s.showKeys && !Permissions.accessibilityTrusted {
                        Divider()
                        Button("Allow Glint to see shortcuts…") {
                            Permissions.requestAccessibility()
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                        }
                    }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "wand.and.stars").font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
                }
                .foregroundStyle(Color.white.opacity(0.75))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(height: 32)
            .padding(.horizontal, 6)
            .help("Effects: auto-zoom on text selection, smooth cursor, click highlights, shortcuts")
            PillDivider()
            Button { Controller.shared.toggle() } label: {
                HStack(spacing: 7) {
                    Circle().fill(.white).frame(width: 8, height: 8)
                    Text("Record").font(.system(size: 13, weight: .semibold))
                    Text("⌥⇧R").font(.system(size: 10, weight: .medium, design: .monospaced)).opacity(0.7)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Capsule().fill(Theme.accentGradient))
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
                .shadow(color: Theme.accent.opacity(0.45), radius: 10, y: 2)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Start recording (⌥⇧R)")
            PillDivider()
            PillIconButton(symbol: "square.grid.2x2", help: "Library") { LibraryWindow.shared.show() }
            PillIconButton(symbol: "xmark", help: "Hide (bring back from the menu bar)") { PillWindow.shared.hide() }
        }
    }

    private var selecting: some View {
        HStack(spacing: 10) {
            Image(systemName: s.source.icon).foregroundStyle(Theme.accent)
            Text(s.source == .window ? "Pick a window to record" : "Drag to select an area")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
            cancelButton
        }
        .padding(.horizontal, 8)
    }

    private func countdown(_ n: Int) -> some View {
        HStack(spacing: 10) {
            Text("Recording in").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.dim)
            Text("\(n)")
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.accentGradient)
                .contentTransition(.numericText(countsDown: true))
                .frame(width: 22)
            cancelButton
        }
        .padding(.horizontal, 8)
    }

    private var cancelButton: some View {
        Button("Cancel") { Controller.shared.cancel() }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.dim)
            .padding(.horizontal, 10).frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(0.07)))
    }

    private var recording: some View {
        let paused = s.phase == .paused
        return HStack(spacing: 8) {
            PulsingDot(paused: paused).id(paused)
            TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                Text(formatDuration(s.elapsed(at: ctx.date)))
                    .font(.system(size: 14, weight: .medium, design: .monospaced))
                    .foregroundStyle(paused ? Theme.dim : .white)
                    .frame(minWidth: 50, alignment: .leading)
            }
            if s.mic && !paused {
                MicMeterView(level: s.micLevel)
            } else {
                Image(systemName: s.mic ? "mic.fill" : "mic.slash").font(.system(size: 11)).foregroundStyle(Theme.faint)
            }
            PillDivider()
            PillIconButton(symbol: paused ? "play.fill" : "pause.fill", help: paused ? "Resume" : "Pause") {
                Controller.shared.togglePause()
            }
            PillIconButton(symbol: "trash", help: "Stop and discard") { Controller.shared.stop(discard: true) }
            Button { Controller.shared.stop() } label: {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.black).frame(width: 9, height: 9)
                    Text("Stop").font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
                }
                .padding(.horizontal, 14).frame(height: 34)
                .background(Capsule().fill(Color.white))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Stop recording (⌥⇧R)")
        }
        .padding(.horizontal, 4)
    }
}
