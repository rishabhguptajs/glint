<p align="center">
  <img src="launch/icon.png" width="128" alt="Glint icon">
</p>

<h1 align="center">Glint</h1>

<p align="center"><em>Beautiful screen recordings for macOS.</em><br>
A free, open source, local-first alternative to Loom.</p>

<p align="center">
  <a href="https://github.com/rishabhguptajs/glint/actions/workflows/build.yml"><img src="https://github.com/rishabhguptajs/glint/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-15.2%2B-black.svg" alt="macOS 15.2 or later">
</p>

<p align="center">
  <img src="launch/demo.gif" width="800" alt="Glint launch film in red, black and white pixel art: hit record, select text and it zooms in, smooth the cursor, add your face, then frame it for every feed">
</p>

<p align="center"><a href="#build-and-install">Install</a> · <a href="#glint-or-loom">Glint or Loom?</a> · <a href="CONTRIBUTING.md">Contribute</a> · <a href="launch/glint-launch-30s.mp4">Watch the 32-second film with sound</a></p>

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

## Glint or Loom?

Glint replaces the recording half of Loom: your screen, voice and camera in one video. It doesn't replace the hosting half. You get an MP4 to post or send wherever you like, not a link.

| | Glint | Loom |
| --- | --- | --- |
| Price | Free, MIT licensed | Free plan, plus paid plans |
| Recording limits | None set by the app | [5 minutes and 25 videos](https://www.loom.com/pricing) on the free plan |
| Account | Not needed | Needed |
| Where videos live | On your Mac | Loom's cloud |
| Screen, mic and webcam bubble | Yes | Yes |
| Share links, comments, viewer insights | No | Yes |
| Trimming | Not yet | Paid plans |
| Platforms | macOS on Apple Silicon | Mac, Windows, iOS and Android |

**Pick Glint** for demos, launch posts and tutorials that you want to look good and keep on your own machine. **Pick Loom** if your team needs links and comments. If you want those and open source, look at [Cap](https://github.com/CapSoftware/Cap).

Loom details checked December 2026. Glint is not affiliated with Loom or Atlassian.

## Requirements

- macOS 15.2 or later, on Apple Silicon
- Xcode or the Xcode Command Line Tools (Swift 6)

## Build and install

There's no prebuilt download yet, so you build Glint from source. It's one script and has no dependencies to install.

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

1. Click the pixel ball in the menu bar, or use the floating control bar.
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
| `launch/` | The launch film (`launch-30s.html`, with sound from `audio.mjs`; render commands are at the top of the page) and the earlier intro (`video.html`) |

## Known limitations

- There is no trimming, captions or share links.
- In Window mode, the frame is fixed where the window was when recording started.
- "Selecting text" is detected from mouse gestures, so dragging a window or file also triggers auto-zoom.
- macOS may periodically re-confirm screen recording access; that prompt comes from the system.

## Contributing

Bug reports, ideas and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building, testing and where things live.

## License

[MIT](LICENSE)
