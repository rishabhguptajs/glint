import SwiftUI
import AppKit
import AVKit
import AVFoundation

struct Recording: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let name: String
    let date: Date
    let size: Int64
}

final class LibraryModel: ObservableObject {
    @Published var items: [Recording] = []
    @Published var selection: URL? { didSet { if selection != oldValue { loadSelected() } } }
    @Published var thumbs: [URL: NSImage] = [:]
    @Published var durations: [URL: Double] = [:]
    @Published var project: Project?
    @Published var style = ExportStyle() { didSet { if style != oldValue { schedulePreview() } } }
    @Published var exportProgress: Double?
    @Published var exportLabel = "Exporting…"
    @Published var exported: URL?
    @Published var notice: String?
    let player = AVPlayer()
    private var previewWork: DispatchWorkItem?
    private var loadToken = 0

    var selected: Recording? { items.first { $0.url == selection } }
    var natural: CGSize { project?.natural ?? CGSize(width: 1600, height: 1000) }
    var canvas: CGSize { project?.canvas(for: style) ?? CGSize(width: 1920, height: 1080) }

    func reload(select: URL? = nil) {
        Paths.ensure()
        let keys: [URLResourceKey] = [.creationDateKey, .fileSizeKey]
        let active = Controller.shared.activeName
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.recordings, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        items = files
            .filter { ["mov", "mp4"].contains($0.pathExtension.lowercased()) && $0.deletingPathExtension().lastPathComponent != active }
            .map { u in
                let v = try? u.resourceValues(forKeys: Set(keys))
                return Recording(url: u, name: u.deletingPathExtension().lastPathComponent,
                                 date: v?.creationDate ?? .distantPast, size: Int64(v?.fileSize ?? 0))
            }
            .sorted { $0.date > $1.date }
        if let select, items.contains(where: { $0.url == select }) {
            selection = select
        } else if selection == nil || !items.contains(where: { $0.url == selection }) {
            selection = items.first?.url
        }
        for r in items where thumbs[r.url] == nil { loadMeta(r.url) }
    }

    private func loadMeta(_ u: URL) {
        Task { @MainActor in
            let asset = AVURLAsset(url: u)
            if let d = try? await asset.load(.duration) { self.durations[u] = d.seconds }
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 560, height: 560)
            if let (cg, _) = try? await gen.image(at: CMTime(seconds: 0.4, preferredTimescale: 600)) {
                self.thumbs[u] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }
        }
    }

    private func loadSelected() {
        exported = nil
        exportProgress = nil
        notice = nil
        project = nil
        player.replaceCurrentItem(with: nil)
        loadToken += 1
        let token = loadToken
        guard let u = selection else { return }
        Task { @MainActor in
            do {
                let p = try await Project.load(u)
                guard token == self.loadToken else { return }
                self.project = p
                var s = p.defaultStyle()
                s.backdrop = self.style.backdrop
                s.padding = self.style.padding
                s.corner = self.style.corner
                s.shadow = self.style.shadow
                s.aspect = self.style.aspect
                s.resolution = self.style.resolution
                s.quality = self.style.quality
                self.style = s
                let item = AVPlayerItem(asset: p.composition)
                item.videoComposition = self.previewComposition(p)
                self.player.replaceCurrentItem(with: item)
            } catch {
                self.notice = "Couldn't open this recording: \(error.localizedDescription)"
            }
        }
    }

    private func previewComposition(_ p: Project) -> AVVideoComposition {
        let c = p.canvas(for: style)
        // Preview renders lighter than export (≤1280 px, 30 fps) so playback stays smooth.
        let k = min(1, 1280 / max(c.width, c.height))
        return p.videoComposition(style: style, canvas: ExportLayout.even(CGSize(width: c.width * k, height: c.height * k)), fps: 30)
    }

    private func schedulePreview() {
        previewWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, let p = self.project, let item = self.player.currentItem else { return }
            item.videoComposition = self.previewComposition(p)
            if self.player.rate == 0 {
                self.player.seek(to: self.player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        previewWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: w)
    }

    func export() {
        guard let p = project, exportProgress == nil else { return }
        run(label: "Exporting…") { progress in
            try await Exporter.export(project: p, style: self.style, progress: progress)
        } done: { out in
            self.exported = out
        }
    }

    /// Exports within X's limits (H.264, ≤1920×1200 landscape / ≤1200×1900 portrait), copies the file,
    /// and opens the X composer so you can paste or drop it in.
    func shareToX() {
        guard let p = project, exportProgress == nil else { return }
        var s = style
        s.quality = .high
        s.resolution = .p1080
        let c = p.canvas(for: s)
        let box = c.width >= c.height ? CGSize(width: 1920, height: 1200) : CGSize(width: 1200, height: 1900)
        run(label: "Preparing for X…") { progress in
            try await Exporter.export(project: p, style: s, maxBox: box, suffix: " (X)", progress: progress)
        } done: { out in
            self.exported = out
            self.copyToPasteboard(out)
            NSWorkspace.shared.activateFileViewerSelecting([out])
            NSWorkspace.shared.open(URL(string: "https://x.com/compose/post")!)
            var msg = "Copied. In the X post, paste (⌘V) or drag the video in from Finder."
            if p.duration > 140 { msg += " Heads-up: it's over 2:20, which X only allows for Premium accounts." }
            self.notice = msg
        }
    }

    private func run(label: String, _ work: @escaping (@escaping (Double) -> Void) async throws -> URL, done: @escaping (URL) -> Void) {
        exported = nil
        notice = nil
        exportLabel = label
        exportProgress = 0
        Task { @MainActor in
            do {
                let out = try await work { p in
                    DispatchQueue.main.async { if self.exportProgress != nil { self.exportProgress = p } }
                }
                self.exportProgress = nil
                done(out)
            } catch {
                self.exportProgress = nil
                Alerts.show("Export failed", error.localizedDescription)
            }
        }
    }

    func trash(_ r: Recording) {
        if selection == r.url { player.replaceCurrentItem(with: nil); selection = nil }
        try? FileManager.default.trashItem(at: r.url, resultingItemURL: nil)
        let meta = Paths.metaDir(for: r.url)
        if FileManager.default.fileExists(atPath: meta.path) { try? FileManager.default.trashItem(at: meta, resultingItemURL: nil) }
        thumbs[r.url] = nil
        reload()
    }

    func copyToPasteboard(_ u: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([u as NSURL])
    }
}

final class LibraryWindow: NSObject, NSWindowDelegate {
    static let shared = LibraryWindow()
    private var window: NSWindow?
    let model = LibraryModel()

    func show(select: URL? = nil) {
        if window == nil { build() }
        model.reload(select: select)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1320, height: 840),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Glint"
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Theme.bgNS
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: 1080, height: 680)
        w.contentView = NSHostingView(rootView: LibraryView(m: model))
        w.center()
        w.setFrameAutosaveName("GlintLibrary")
        w.delegate = self
        window = w
    }

    func windowWillClose(_ notification: Notification) {
        model.player.pause()
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - Views

struct LibraryView: View {
    @ObservedObject var m: LibraryModel

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(m: m).frame(width: 290)
            Rectangle().fill(Theme.stroke).frame(width: 1)
            if let r = m.selected {
                Editor(m: m, r: r)
            } else {
                EmptyState()
            }
        }
        .background(Theme.bg)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }
}

struct Sidebar: View {
    @ObservedObject var m: LibraryModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                GlintMark(size: 24)
                Text("Glint").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Text("\(m.items.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.dim)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
            }
            .padding(.horizontal, 18)
            .padding(.top, 44)
            .padding(.bottom, 14)

            Button {
                PillWindow.shared.show()
                Controller.shared.begin()
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(.white).frame(width: 7, height: 7)
                    Text("New recording").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("⌥⇧R").font(.system(size: 11, design: .monospaced)).opacity(0.7)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.accentGradient))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.bottom, 16)

            Text("RECORDINGS")
                .font(.system(size: 10, weight: .semibold)).tracking(1.2)
                .foregroundStyle(Theme.faint)
                .padding(.horizontal, 18).padding(.bottom, 8)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(m.items) { r in
                        RecordingCard(r: r, thumb: m.thumbs[r.url], duration: m.durations[r.url], selected: m.selection == r.url)
                            .onTapGesture { m.selection = r.url }
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([r.url]) }
                                Button("Copy File") { m.copyToPasteboard(r.url) }
                                Divider()
                                Button("Move to Trash") { m.trash(r) }
                            }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
        }
        .background(Color.white.opacity(0.015))
    }
}

struct RecordingCard: View {
    let r: Recording
    let thumb: NSImage?
    let duration: Double?
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let thumb {
                        Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.02)], startPoint: .top, endPoint: .bottom)
                    }
                }
                .frame(width: 88, height: 56)
                .clipped()
                if let duration {
                    Text(formatDuration(duration))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.black.opacity(0.65)))
                        .padding(4)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))

            VStack(alignment: .leading, spacing: 3) {
                Text(r.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                Text(ByteCountFormatter.string(fromByteCount: r.size, countStyle: .file))
                    .font(.system(size: 11)).foregroundStyle(Theme.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(selected ? 0.07 : (hover ? 0.035 : 0))))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.accent.opacity(0.55) : .clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
    }
}

struct EmptyState: View {
    var body: some View {
        VStack(spacing: 14) {
            GlintMark(size: 54)
            Text("No recordings yet").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Press ⌥⇧R anywhere, or hit Record in the floating bar.")
                .font(.system(size: 13)).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    var radius: CGFloat
    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.player = player
        v.controlsStyle = .floating
        v.videoGravity = .resizeAspect
        v.wantsLayer = true
        v.layer?.masksToBounds = true
        v.layer?.cornerCurve = .continuous
        return v
    }
    func updateNSView(_ v: AVPlayerView, context: Context) {
        if v.player !== player { v.player = player }
        v.layer?.cornerRadius = radius
    }
}

struct Editor: View {
    @ObservedObject var m: LibraryModel
    let r: Recording

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                stage
            }
            Rectangle().fill(Theme.stroke).frame(width: 1)
            Inspector(m: m).frame(width: 310)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                HStack(spacing: 6) {
                    Text(r.date.formatted(date: .abbreviated, time: .shortened))
                    if let d = m.durations[r.url] { Text("·"); Text(formatDuration(d)) }
                    Text("·")
                    Text("\(Int(m.canvas.width))×\(Int(m.canvas.height)) out")
                }
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.dim)
            }
            Spacer()
            ToolbarButton(symbol: "folder", label: "Reveal") { NSWorkspace.shared.activateFileViewerSelecting([m.exported ?? r.url]) }
                .help(m.exported == nil ? "Raw recording: no camera, zoom or cursor effects. Export first for the polished video." : "Show the polished export")
            ToolbarButton(symbol: "doc.on.doc", label: m.exported == nil ? "Copy raw" : "Copy export") { m.copyToPasteboard(m.exported ?? r.url) }
                .help(m.exported == nil ? "Raw recording: no camera, zoom or cursor effects. Export first for the polished video." : "Copy the polished export")
            ToolbarButton(symbol: "trash", label: "Trash") { m.trash(r) }
        }
        .padding(.horizontal, 22)
        .padding(.top, 34)
        .padding(.bottom, 14)
    }

    private var stage: some View {
        GeometryReader { geo in
            let c = m.canvas
            let k = max(0.01, min((geo.size.width - 56) / c.width, (geo.size.height - 56) / c.height))
            ZStack {
                if m.project == nil {
                    ProgressView().controlSize(.small)
                } else {
                    PlayerView(player: m.player, radius: 10)
                        .frame(width: c.width * k, height: c.height * k)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.stroke))
                        .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.spring(response: 0.35, dampingFraction: 0.9), value: c)
        }
        .background(
            Canvas { ctx, size in
                let step: CGFloat = 18
                var y: CGFloat = 0
                while y < size.height {
                    var x: CGFloat = 0
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)), with: .color(.white.opacity(0.06)))
                        x += step
                    }
                    y += step
                }
            }
        )
    }
}

struct ToolbarButton: View {
    let symbol: String
    let label: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(label).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Theme.text.opacity(hover ? 1 : 0.8))
            .padding(.horizontal, 11).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(hover ? 0.09 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct SectionLabel: View {
    let text: String
    var value: String? = nil
    var body: some View {
        HStack {
            Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.2).foregroundStyle(Theme.faint)
            Spacer()
            if let value { Text(value).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.dim) }
        }
    }
}

/// Compact segmented control in the app's style.
struct Segmented<T: Hashable>: View {
    let options: [T]
    @Binding var selection: T
    let label: (T) -> String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { o in
                Button { selection = o } label: {
                    Text(label(o))
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selection == o ? Theme.text : Theme.dim)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(selection == o ? 0.12 : 0)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Theme.stroke))
    }
}

struct ToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var body: some View {
        HStack {
            Text(title).font(.system(size: 12.5)).foregroundStyle(Theme.text.opacity(0.85))
            Spacer()
            Toggle("", isOn: $isOn).toggleStyle(.switch).tint(Theme.accent).controlSize(.mini).labelsHidden()
        }
    }
}

struct Inspector: View {
    @ObservedObject var m: LibraryModel

    private var motion: Motion? { m.project?.motion }
    private var meta: RecordingMeta? { m.project?.meta }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Polish").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                        Text("Everything here updates the preview live.").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    }
                    .padding(.top, 34)

                    presets
                    backdrop
                    layout
                    motionSection
                    if m.project?.cameraID != nil { cameraSection }
                    output
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            Rectangle().fill(Theme.stroke).frame(height: 1)
            footer.padding(20)
        }
        .background(Color.white.opacity(0.015))
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Made for")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Platform.allCases) { p in
                    let on = p.matches(m.style)
                    Button { p.apply(&m.style) } label: {
                        Text(p.rawValue)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(on ? Theme.text : Theme.dim)
                            .frame(maxWidth: .infinity).frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(on ? 0.1 : 0.03)))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(on ? Theme.accent.opacity(0.7) : Theme.stroke))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var backdrop: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Backdrop", value: m.style.backdrop)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(Backdrop.all) { b in
                    Button { m.style.backdrop = b.id } label: {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LinearGradient(colors: b.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(height: 40)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(m.style.backdrop == b.id ? Color.white : Theme.stroke, lineWidth: m.style.backdrop == b.id ? 2 : 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(b.id)
                }
            }
        }
    }

    private var layout: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Canvas")
            Segmented(options: CanvasAspect.allCases, selection: $m.style.aspect) { $0.rawValue }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: "Padding", value: "\(Int(m.style.padding * 100))%")
                Slider(value: $m.style.padding, in: 0...0.2).tint(Theme.accent).controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: "Roundness", value: "\(Int(m.style.corner * 1000))")
                Slider(value: $m.style.corner, in: 0...0.05).tint(Theme.accent).controlSize(.small)
            }
            ToggleRow(title: "Drop shadow", isOn: $m.style.shadow)
        }
    }

    private var motionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Motion")
            if let mo = motion, mo.hasSelections {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Auto-zoom on text selection").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    Segmented(options: ZoomLevel.allCases, selection: $m.style.zoom) { $0.rawValue }
                }
            }
            if let mo = motion, mo.hasClicks {
                ToggleRow(title: "Highlight clicks", isOn: $m.style.showClicks)
            }
            if meta?.cursorHidden == true, motion?.hasMouse == true {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Cursor size", value: String(format: "%.1f×", m.style.cursorScale))
                    Slider(value: $m.style.cursorScale, in: 1...3).tint(Theme.accent).controlSize(.small)
                }
            }
            if meta?.keysCaptured == true {
                ToggleRow(title: "Show keyboard shortcuts", isOn: $m.style.showKeys)
            }
            if meta == nil {
                Text("Zoom, smooth cursor and overlays work on recordings made with this version of Glint.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            } else if motion?.hasClicks != true && meta?.cursorHidden != true && meta?.keysCaptured != true {
                Text("No selections, clicks or shortcuts were recorded, so there's nothing to animate.")
                    .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
            }
        }
    }

    private var cameraSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Camera")
            Segmented(options: CameraShape.allCases, selection: $m.style.camShape) { $0.label }
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(text: "Size", value: "\(Int(m.style.camSize * 100))%")
                Slider(value: $m.style.camSize, in: 0.15...0.5).tint(Theme.accent).controlSize(.small)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Corner").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    cornerPicker
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Border").font(.system(size: 12)).foregroundStyle(Theme.dim)
                    Segmented(options: CamBorder.allCases, selection: $m.style.camBorder) { $0.rawValue }
                }
            }
        }
    }

    private var cornerPicker: some View {
        let grid: [[CameraCorner]] = [[.topLeft, .topRight], [.bottomLeft, .bottomRight]]
        return VStack(spacing: 3) {
            ForEach(0..<2, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(grid[row]) { c in
                        Button { m.style.camCorner = c } label: {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(m.style.camCorner == c ? Theme.accent : Color.white.opacity(0.08))
                                .frame(width: 22, height: 15)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.stroke))
    }

    private var output: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Output", value: "\(Int(m.canvas.width))×\(Int(m.canvas.height))")
            Segmented(options: Resolution.allCases, selection: $m.style.resolution) { $0.rawValue }
            Segmented(options: Quality.allCases, selection: $m.style.quality) { $0.rawValue }
            Text(m.style.quality == .high ? "H.264 at 60 fps. Plays everywhere." : "HEVC at 30 fps. About half the size.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.faint)
        }
    }

    private var footer: some View {
        VStack(spacing: 10) {
            if let p = m.exportProgress {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(m.exportLabel).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                        Spacer()
                        Text("\(Int(p * 100))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.dim)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.08))
                            Capsule().fill(Theme.accentGradient).frame(width: max(6, g.size.width * p))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
            } else if let out = m.exported {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                        Text("Exported").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text)
                        Spacer()
                        Button("Show") { NSWorkspace.shared.activateFileViewerSelecting([out]) }
                            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                        Button("Copy") { m.copyToPasteboard(out) }
                            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                    }
                    if let n = m.notice {
                        Text(n).font(.system(size: 11.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.04)))
            } else if let n = m.notice {
                Text(n).font(.system(size: 11.5)).foregroundStyle(Theme.dim)
            }

            HStack(spacing: 8) {
                Button { m.shareToX() } label: {
                    HStack(spacing: 6) {
                        Text("𝕏").font(.system(size: 14, weight: .bold))
                        Text("Share").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Theme.text)
                    .frame(width: 96, height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Theme.stroke))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Export for X, copy it, and open the X composer")

                Button { m.export() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles")
                        Text("Export MP4").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 40)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Theme.accentGradient))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.2)))
                    .shadow(color: Theme.accent.opacity(0.35), radius: 12, y: 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .opacity(m.exportProgress == nil && m.project != nil ? 1 : 0.5)
            .disabled(m.exportProgress != nil || m.project == nil)
        }
    }
}
