import AppKit
import Carbon
import Combine
import AVFoundation

extension Notification.Name {
    static let glintToggle = Notification.Name("GlintToggleRecording")
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: EventHotKeyRef?
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        Paths.ensure()
        buildMainMenu()
        setupStatusItem()
        registerHotKey()
        let state = AppState.shared
        CameraBubble.shared.setBackground(state.cameraBackground)
        NotificationCenter.default.addObserver(forName: .glintToggle, object: nil, queue: .main) { _ in
            Controller.shared.toggle()
        }
        state.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] p in self?.updateIcon(p) }
            .store(in: &bag)
        // Mic level meter runs only while the bar is visible and the mic is on.
        // (Not while idle in the background, so the mic indicator doesn't stay on.)
        Publishers.CombineLatest4(state.$mic, state.$micDeviceID, state.$pillHovered, state.$phase)
            .receive(on: RunLoop.main)
            .sink { mic, dev, hovered, phase in
                var active = false
                switch phase {
                case .recording: active = true
                case .countdown: active = true
                case .idle: active = hovered && PillWindow.shared.isVisible
                default: active = false
                }
                MicMeter.shared.update(running: mic && active, deviceID: dev)
            }
            .store(in: &bag)
        PillWindow.shared.show()
        requestPermissionsOnce()
    }

    /// Ask for every permission up front, one time, so recording never stops to ask later.
    private func requestPermissionsOnce() {
        guard !UserDefaults.standard.bool(forKey: "askedPermissions") else { return }
        UserDefaults.standard.set(true, forKey: "askedPermissions")
        AVCaptureDevice.requestAccess(for: .audio) { _ in
            AVCaptureDevice.requestAccess(for: .video) { _ in
                DispatchQueue.main.async {
                    if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        PillWindow.shared.show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Quitting mid-recording would leave a broken file: finish it first, then quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let phase = AppState.shared.phase
        if phase == .recording || phase == .paused || phase == .finishing {
            if phase != .finishing { Controller.shared.stop(openLibrary: false) }
            waitForIdleThenQuit()
            return .terminateLater
        }
        if phase != .idle { Controller.shared.cancel() }
        return .terminateNow
    }

    private func waitForIdleThenQuit() {
        if AppState.shared.phase == .idle {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.waitForIdleThenQuit() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppState.shared.camera = false
    }

    // MARK: Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Glint")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func updateIcon(_ p: Phase) {
        guard let b = statusItem?.button else { return }
        switch p {
        case .recording:
            b.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording")
            b.contentTintColor = .systemRed
        case .paused:
            b.image = NSImage(systemSymbolName: "pause.circle.fill", accessibilityDescription: "Paused")
            b.contentTintColor = .systemYellow
        default:
            b.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: "Glint")
            b.contentTintColor = nil
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let phase = AppState.shared.phase
        let active = phase == .recording || phase == .paused
        let rec = NSMenuItem(title: active ? "Stop Recording" : "Start Recording", action: #selector(toggleRecording), keyEquivalent: "r")
        rec.keyEquivalentModifierMask = [.option, .shift]
        rec.target = self
        menu.addItem(rec)
        if active {
            menu.addItem(item(phase == .paused ? "Resume" : "Pause", #selector(togglePause)))
        }
        menu.addItem(item(PillWindow.shared.isVisible ? "Hide Control Bar" : "Show Control Bar", #selector(togglePill)))
        menu.addItem(.separator())
        menu.addItem(item("Library…", #selector(openLibrary)))
        menu.addItem(item("Open Recordings Folder", #selector(openFolder)))
        menu.addItem(.separator())
        menu.addItem(item("Quit Glint", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        i.target = self
        return i
    }

    @objc private func toggleRecording() { Controller.shared.toggle() }
    @objc private func togglePause() { Controller.shared.togglePause() }
    @objc private func togglePill() { PillWindow.shared.toggle() }
    @objc private func openLibrary() { LibraryWindow.shared.show() }
    @objc private func openFolder() { Paths.ensure(); NSWorkspace.shared.open(Paths.recordings) }
    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Main menu (used while the library window makes us a regular app)

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Glint", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Glint", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        let winItem = NSMenuItem()
        main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        NSApp.mainMenu = main
    }

    // MARK: Global hotkey ⌥⇧R

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            NotificationCenter.default.post(name: .glintToggle, object: nil)
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x474C4E54), id: 1) // 'GLNT'
        RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(optionKey | shiftKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }
}
