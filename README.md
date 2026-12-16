<p align="center">
  <img src="launch/icon.png" width="128" alt="Glint icon">
</p>

<h1 align="center">Glint</h1>

<p align="center"><em>Beautiful screen recordings for macOS.</em><br>
Free, open source, native, and entirely on your Mac.</p>

<p align="center"><a href="launch/glint-launch.mp4">▶︎ Watch the 19-second intro</a></p>

---

Glint is a menu bar screen recorder that makes your recordings look finished. Record your screen, a window, or an area. Glint zooms in when you select text, smooths your cursor, and frames the result on a gradient backdrop, ready to post.

## Features

**Recording**
- Record the full screen, a single window, or a dragged area
- Microphone and system audio, with a live level meter and a mic picker
- Webcam bubble (circle or rounded), with optional background blur or a "studio" background
- Pause and resume
- 3-2-1 countdown, global hotkey **⌥⇧R** to start and stop
- Glint's own windows never appear in your recording

**Polish (in the editor)**
- **Auto-zoom on text selection**: drag-select or double-click text and the view zooms in; click elsewhere and it zooms back out
- **Smooth cursor**, redrawn larger and steadier than the real one
- **Click highlights** and **keyboard shortcut badges** (only shortcuts like ⌘C, never ordinary typing)
- Gradient backdrops, padding, rounded corners, drop shadow
- Camera shape, size, corner and border, adjustable after recording
- Canvas presets for **X**, **YouTube**, **LinkedIn** and **Reels/TikTok** (16:9, 1:1, 4:5, 9:16)
- Export at 1080p or 4K, as H.264 at 60 fps or a smaller HEVC file
- **Share to 𝕏**: exports within X's limits, copies the file, and opens the composer

Everything happens locally. There are no accounts, uploads, watermarks or analytics.

## Requirements

- macOS 15.2 or later, on Apple Silicon
- Xcode or the Xcode Command Line Tools (Swift 6)

## Build and install

```bash
git clone https://github.com/rishabhguptajs/glint.git
cd glint
./scripts/make-signing-cert.sh   # once, optional but recommended (see below)
./build.sh --install             # builds Glint.app and copies it to /Applications
open /Applications/Glint.app
```

`./build.sh` on its own builds to `build/Glint.app` without installing.

### Why the signing certificate?

macOS ties privacy permissions (Screen Recording, Accessibility, Camera, Microphone) to an app's code signature. Without a real signing identity each build gets a throwaway signature, and macOS keeps asking for permission after every rebuild.

`scripts/make-signing-cert.sh` creates a self-signed certificate called **Glint Local Signing** in your login keychain. `build.sh` uses it automatically when it exists, so permissions stick across rebuilds. If macOS asks whether `codesign` may use the key, choose **Always Allow**. To remove it later, delete "Glint Local Signing" in Keychain Access.

## Permissions

On first launch Glint asks for everything it needs, once:

| Permission | Used for |
| --- | --- |
| Screen & System Audio Recording | Recording your screen and system sound |
| Microphone | Your voice |
| Camera | The webcam bubble |
| Accessibility (optional) | Keyboard shortcut badges |

## Using it

1. Click **◉** in the menu bar, or use the floating control bar.
2. Pick **Full screen**, **Window** or **Area**, and toggle the mic, system audio and camera.
3. Open the **wand** menu for auto-zoom, smooth cursor, click highlights and shortcut badges.
4. Press **Record** (or **⌥⇧R**). Press it again to stop.
5. The editor opens. Pick a backdrop and preset, then **Export MP4** or **𝕏 Share**.

Recordings are saved to `~/Movies/Glint/`, and exports to `~/Movies/Glint/Exports/`. Per-recording data (cursor path, selections, camera track) is kept in the hidden `~/Movies/Glint/.meta/` folder. The raw `.mov` has no camera or effects; those are added on export.

## How it works

- **Capture**: ScreenCaptureKit (`SCStream` + `SCRecordingOutput`). Pausing ends a segment; segments are joined on stop.
- **Camera**: recorded as its own track with `AVAssetWriter`, with Vision person segmentation for blur or studio backgrounds.
- **Events**: mouse position at 60 Hz, clicks, text selections and shortcuts, saved next to each recording.
- **Rendering**: a custom `AVVideoCompositing` compositor built on Core Image draws zoom, cursor, overlays, camera and backdrop. The editor preview and the export use the same renderer.

| File | What's in it |
| --- | --- |
| `Sources/Controller.swift` | Record flow: source picking, countdown, start/pause/stop |
| `Sources/Recorder.swift` | ScreenCaptureKit stream and segments |
| `Sources/Tracker.swift` | Timeline and event logging |
| `Sources/CameraBubble.swift` | Webcam bubble and camera track |
| `Sources/Render.swift` | Zoom/cursor motion, frame renderer, compositor, export |
| `Sources/Pill.swift` | Floating control bar |
| `Sources/Library.swift` | Library and editor window |
| `launch/` | The intro video (`video.html`, rendered with `node render.mjs`) |

## Known limitations

- In Window mode, the frame is fixed where the window was when recording started.
- "Selecting text" is detected from mouse gestures, so dragging a window or file also triggers auto-zoom.
- macOS may periodically re-confirm screen recording access; that prompt comes from the system.

## License

[MIT](LICENSE)
