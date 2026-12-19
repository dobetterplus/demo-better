import AVFoundation
import AppKit
import ScreenCaptureKit

/// Runs the whole flow: hot key, setup mode, countdown, recording, saving.
@MainActor
final class Coordinator {
    enum State { case idle, setup, countdown, recording, paused, finishing }

    /// Where this take is pointed: resolved once at the countdown from the saved choices.
    struct Plan {
        var displayID: CGDirectDisplayID
        var screen: NSScreen
        var crop: CGRect?              // display-local points, top-left origin; nil = whole display
        var windowID: CGWindowID?      // One window mode: crop follows this window
        var outW: Int
        var outH: Int
        /// The recorded rectangle in screen (NS) coordinates; nil for whole screen.
        var areaNS: NSRect? {
            guard let crop else { return nil }
            return Geometry.nsRect(fromCG: Geometry.cgRect(fromLocal: crop, displayBounds: CGDisplayBounds(displayID)),
                                   primaryHeight: Geometry.primaryHeight)
        }
    }

    static let recordingsFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Demo Better")

    private(set) var state: State = .idle
    private let camera = CameraPreview()
    private let bubble: BubbleWindow
    private let strip = StripWindow()
    private let countdown = CountdownWindow()
    private let outline = OutlineWindow()
    private let recorder = Recorder()
    let model: AppModel
    private var picker: AreaPickerWindow?
    private var plan: Plan?
    private var prepTask: Task<Void, Error>?
    private var lastWindowBounds: CGRect?
    private var following = false
    private var tickCount = 0
    /// Called when a take has finished saving (used to finish quitting).
    var onSaved: (() -> Void)?

    private var countdownTask: Task<Void, Never>?
    private var takeStart = Date()
    private var takeURL: URL?
    private var pausedTotal: TimeInterval = 0
    private var pauseBegan: Date?
    private var ticker: Timer?

    init(model: AppModel) {
        self.model = model
        bubble = BubbleWindow(session: camera.session)
        bubble.apply(shape: Prefs.shape, size: Prefs.size)
        bubble.bubbleView.menuProvider = { [unowned self] in self.buildMenu() }
        bubble.onMoved = { [unowned self] in self.strip.place(under: self.bubble.frame) }
        bubble.onUserMoved = { [unowned self] in self.saveBubblePosition() }
        recorder.onFailure = { [weak self] error in
            Task { @MainActor in self?.streamFailed(error) }
        }
        strip.model.onPause = { [unowned self] in self.togglePause() }
        strip.model.onStop = { [unowned self] in self.stopRecording() }
        strip.model.onStartOver = { [unowned self] in self.startOver() }
        HotKeys.register(id: 1, keyCode: 15 /* R */, modifiers: 0x1000 | 0x0800 /* control + option */) { [unowned self] in
            self.hotKeyPressed()
        }
        model.onRecord = { [unowned self] in self.recordFromWindow() }
        model.onDrawArea = { [unowned self] in self.drawArea() }
        model.onBubbleChanged = { [unowned self] in self.bubble.apply(shape: Prefs.shape, size: Prefs.size) }
        model.onCameraChanged = { [unowned self] in
            if self.camera.isRunning, let d = Devices.preferredCamera() {
                self.camera.start(device: d) { self.bubble.bubbleView.applyMirror() }
            }
        }
    }

    // MARK: Entry points

    func hotKeyPressed() {
        switch state {
        case .idle: Task { if await showBubble(strip: false) { startCountdown() } }
        case .setup: startCountdown()
        case .countdown: cancelCountdown()
        case .recording, .paused: stopRecording()
        case .finishing: break
        }
    }

    /// The big Record button in the window: get the window out of the picture, then the same as the shortcut.
    func recordFromWindow() {
        guard state == .idle else { return }
        model.hideWindow()
        Task { if await showBubble(strip: false) { startCountdown() } }
    }

    var isRecording: Bool { state == .recording || state == .paused || state == .countdown || state == .finishing }

    // MARK: Draw area

    func drawArea() {
        let screen = chosenScreen()
        let id = AppModel.id(of: screen)
        picker?.orderOut(nil)
        let p = AreaPickerWindow(screen: screen)
        p.onPicked = { [weak self] local in
            guard let self else { return }
            self.picker = nil
            if let local { Prefs.setArea(local, for: id) }
            self.model.refreshArea()
            self.model.showWindowAgain()
        }
        picker = p
        model.hideWindow()
        p.present()
    }

    // MARK: Permissions and showing the bubble

    private func showBubble(strip showStrip: Bool) async -> Bool {
        guard await ensurePermissions() else { return false }
        if !bubble.isVisible {
            bubble.apply(shape: Prefs.shape, size: Prefs.size)
            bubble.move(to: initialBubbleOrigin(on: chosenScreen()))
            bubble.orderFrontRegardless()
            camera.start(device: Devices.preferredCamera()) { [weak self] in self?.bubble.bubbleView.applyMirror() }
        }
        if showStrip { strip.place(under: bubble.frame); strip.orderFrontRegardless() }
        return true
    }

    private func ensurePermissions() async -> Bool {
        if !(await authorize(.video)) {
            deny("Demo Better can't use your camera, so open System Settings, go to Privacy & Security, then Camera, and turn on Demo Better.",
                 pane: "Privacy_Camera")
            return false
        }
        if !(await authorize(.audio)) {
            deny("Demo Better can't hear your microphone, so open System Settings, go to Privacy & Security, then Microphone, and turn on Demo Better.",
                 pane: "Privacy_Microphone")
            return false
        }
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            deny("Demo Better can't record your screen, so open System Settings, go to Privacy & Security, then Screen & System Audio Recording, turn on Demo Better, and reopen the app.",
                 pane: "Privacy_ScreenCapture")
            return false
        }
        return true
    }

    private func authorize(_ type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }

    private func deny(_ sentence: String, pane: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Demo Better needs permission"
        alert.informativeText = sentence
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not now")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func notify(_ sentence: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Demo Better"
        alert.informativeText = sentence
        alert.runModal()
    }

    // MARK: Which screen / window / area

    func chosenScreen() -> NSScreen {
        let wanted = Prefs.displayID ?? CGMainDisplayID()
        return NSScreen.screens.first { AppModel.id(of: $0) == wanted }
            ?? NSScreen.screens.first { AppModel.id(of: $0) == CGMainDisplayID() }
            ?? NSScreen.screens[0]
    }

    private func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { AppModel.id(of: $0) == id }
    }

    /// Turns the saved choices into one concrete plan. Throws a plain sentence if a choice can't be used.
    private func resolvePlan() throws -> Plan {
        switch Prefs.mode {
        case .whole:
            let s = chosenScreen()
            let size = Geometry.outputSize(points: s.frame.size, scale: s.backingScaleFactor)
            return Plan(displayID: AppModel.id(of: s), screen: s, crop: nil, windowID: nil, outW: size.width, outH: size.height)
        case .area:
            let s = chosenScreen()
            let id = AppModel.id(of: s)
            guard let saved = Prefs.area(for: id) else {
                throw RecorderError("Draw the area first: open Demo Better, choose Custom area, and press Draw area.")
            }
            let crop = saved.intersection(CGRect(origin: .zero, size: s.frame.size))
            guard crop.width >= 20, crop.height >= 20 else {
                throw RecorderError("The saved area doesn't fit this screen any more. Press Redraw area.")
            }
            let size = Geometry.outputSize(points: crop.size, scale: s.backingScaleFactor)
            return Plan(displayID: id, screen: s, crop: crop, windowID: nil, outW: size.width, outH: size.height)
        case .window:
            guard let wid = Prefs.windowID, let bounds = Geometry.windowBounds(wid),
                  let (id, crop, s) = windowCrop(bounds) else {
                throw RecorderError("That window isn't open any more. Open Demo Better and pick the window again.")
            }
            let size = Geometry.outputSize(points: crop.size, scale: s.backingScaleFactor)
            lastWindowBounds = bounds
            return Plan(displayID: id, screen: s, crop: crop, windowID: wid, outW: size.width, outH: size.height)
        }
    }

    private func windowCrop(_ bounds: CGRect) -> (CGDirectDisplayID, CGRect, NSScreen)? {
        guard let id = Geometry.display(for: bounds), let s = screen(for: id) else { return nil }
        let crop = Geometry.local(fromCG: bounds, displayBounds: CGDisplayBounds(id))
        guard crop.width >= 20, crop.height >= 20 else { return nil }
        return (id, crop, s)
    }

    // MARK: Countdown

    private func startCountdown() {
        model.share.dismissForNewTake()
        guard state == .idle || state == .setup || state == .recording || state == .paused else { return }
        let plan: Plan
        do { plan = try resolvePlan() } catch {
            hideAll()
            notify(error.localizedDescription)
            return
        }
        self.plan = plan
        state = .countdown
        strip.orderOut(nil)
        placeBubble(for: plan)
        if let area = plan.areaNS { outline.show(around: area) }
        HotKeys.register(id: 2, keyCode: 53 /* Esc */, modifiers: 0) { [unowned self] in self.cancelCountdown() }
        let center = plan.areaNS.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSPoint(x: plan.screen.frame.midX, y: plan.screen.frame.midY)
        countdownTask = Task { @MainActor in
            countdown.show(number: 3, centeredAt: center)
            // The stream starts now, so any system permission box shows up during the 3-2-1.
            // Nothing is written to the file until the count reaches zero (Recorder.arm).
            let prep = Task { @MainActor in try await self.prepareStream(plan) }
            prepTask = prep
            for n in [3, 2, 1] {
                countdown.show(number: n, centeredAt: center)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown.orderOut(nil)
            HotKeys.unregister(id: 2)
            do { try await prep.value } catch {
                failStart(error)
                return
            }
            if Task.isCancelled { return }
            await beginRecording(plan)
        }
    }

    private func cancelCountdown() {
        guard state == .countdown else { return }
        countdownTask?.cancel()
        countdown.orderOut(nil)
        HotKeys.unregister(id: 2)
        discardPreparedStream()
        hideAll()
    }

    /// Stop and delete a stream that was started at the countdown but never armed.
    private func discardPreparedStream() {
        let p = prepTask
        prepTask = nil
        Task { _ = try? await p?.value; await recorder.cancel() }
    }

    private func failStart(_ error: Error) {
        discardPreparedStream()
        hideAll()
        if !CGPreflightScreenCaptureAccess() {
            deny("Demo Better can't record your screen, so open System Settings, go to Privacy & Security, then Screen & System Audio Recording, turn on Demo Better, and reopen the app.",
                 pane: "Privacy_ScreenCapture")
        } else {
            notify("The recording couldn't start: \(error.localizedDescription)")
        }
    }

    /// Moves the bubble into the recorded area (bottom-left, inset) if it isn't already inside it.
    private func placeBubble(for plan: Plan) {
        let f = bubble.frame
        if let area = plan.areaNS {
            if area.contains(f) { return }
            let inset: CGFloat = 24
            var x = area.minX + inset
            var y = area.minY + inset
            x = max(area.minX, min(x, area.maxX - f.width))
            y = max(area.minY, min(y, area.maxY - f.height))
            bubble.move(to: NSPoint(x: x, y: y))
        } else if !plan.screen.frame.contains(NSPoint(x: f.midX, y: f.midY)) {
            bubble.move(to: initialBubbleOrigin(on: plan.screen))
        }
    }

    // MARK: Recording

    /// Start the stream (not writing yet). Runs during the countdown.
    private func prepareStream(_ plan: Plan) async throws {
        let (display, excluded) = try await captureTargets(displayID: plan.displayID)
        let url = Self.newFileURL()
        try await recorder.prepare(display: display, excluding: excluded, sourceRect: plan.crop,
                                   outputWidth: plan.outW, outputHeight: plan.outH,
                                   micID: Devices.preferredMic()?.uniqueID, outputURL: url)
        takeURL = url
    }

    /// The countdown hit zero: show the strip, hide it from the stream, then start writing.
    private func beginRecording(_ plan: Plan) async {
        setStrip(.recording)
        strip.model.elapsed = "0:00"
        strip.place(under: bubble.frame)
        strip.orderFrontRegardless()
        do {
            try? await Task.sleep(for: .milliseconds(150))
            let (display, excluded) = try await captureTargets(displayID: plan.displayID)
            try await recorder.update(display: display, excluding: excluded, sourceRect: nil)
            try? await Task.sleep(for: .milliseconds(120))   // frames made with the old filter are gone
            if Task.isCancelled { return }
            recorder.arm()
            takeStart = Date(); pausedTotal = 0; pauseBegan = nil
            state = .recording
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } catch {
            failStart(error)
        }
    }

    /// The display to capture plus the windows that must stay out of the video.
    private func captureTargets(displayID: CGDirectDisplayID) async throws -> (SCDisplay, [SCWindow]) {
        let hidden: [NSWindow] = [strip, countdown, outline].filter { $0.isVisible }
        let ids = hidden.map { CGWindowID($0.windowNumber) }
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        var attempts = 0
        // Windows put on screen a moment ago may not be listed yet; give the system a moment.
        while !ids.allSatisfy({ id in content.windows.contains { $0.windowID == id } }), attempts < 4 {
            try? await Task.sleep(for: .milliseconds(150))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            attempts += 1
        }
        guard let display = content.displays.first(where: { $0.displayID == displayID }) ?? content.displays.first else {
            throw RecorderError("No display was found.")
        }
        return (display, content.windows.filter { ids.contains($0.windowID) })
    }

    private func togglePause() {
        if state == .recording {
            recorder.pause(); pauseBegan = Date(); state = .paused; setStrip(.paused)
        } else if state == .paused {
            recorder.resume()
            if let p = pauseBegan { pausedTotal += Date().timeIntervalSince(p) }
            pauseBegan = nil; state = .recording; setStrip(.recording)
        }
    }

    private func startOver() {
        guard state == .recording || state == .paused else { return }
        ticker?.invalidate(); ticker = nil
        state = .finishing
        Task {
            await recorder.cancel()
            state = .setup          // so the countdown treats this like a fresh start
            startCountdown()
        }
    }

    /// Command-Q: save a take in progress; drop one that hasn't started writing yet.
    func stopOrCancelForQuit() {
        switch state {
        case .recording, .paused: stopRecording()
        case .countdown: cancelCountdown(); onSaved?(); onSaved = nil
        case .finishing: break               // onSaved fires when the save ends
        default: onSaved?(); onSaved = nil
        }
    }

    func stopRecording() {
        guard state == .recording || state == .paused else { return }
        ticker?.invalidate(); ticker = nil
        state = .finishing
        setStrip(.saving)
        Task {
            do {
                let url = try await recorder.stop()
                didFinishRecording(url: url)
                model.loadRecordings()
                setStrip(.saved)
            } catch {
                hideAll()
                notify("The video couldn't be saved: \(error.localizedDescription)")
                onSaved?(); onSaved = nil
                return
            }
            try? await Task.sleep(for: .seconds(2))
            hideAll()
            onSaved?(); onSaved = nil
        }
    }

    /// Piece 2 hooks in here: upload the file, make the share page and the
    /// share link. Runs on the main actor right after the file is complete on disk.
    func didFinishRecording(url: URL) {
        NSLog("DemoBetter: saved %@", url.path)
        // The file is already saved; this only asks who it's for (or "Just save it").
        model.share.afterRecording(url: url, near: bubble.frame)
    }

    private func streamFailed(_ error: Error) {
        guard state == .recording || state == .paused else { return }
        ticker?.invalidate(); ticker = nil
        state = .finishing
        Task {
            if let url = try? await recorder.stop() { didFinishRecording(url: url) }
            hideAll()
            notify("The recording stopped on its own (\(error.localizedDescription)); what was recorded so far was saved.")
        }
    }

    private func hideAll() {
        countdownTask?.cancel()
        ticker?.invalidate(); ticker = nil
        countdown.orderOut(nil)
        outline.orderOut(nil)
        strip.orderOut(nil)
        bubble.orderOut(nil)
        plan = nil; lastWindowBounds = nil
        camera.stop()
        HotKeys.unregister(id: 2)
        state = .idle
    }

    private func setStrip(_ mode: StripModel.Mode) {
        strip.model.mode = mode
        DispatchQueue.main.async { [self] in
            if strip.isVisible { strip.place(under: bubble.frame) }
        }
    }

    // MARK: Timer: elapsed time and following a moved or resized window

    private func tick() {
        guard state == .recording || state == .paused else { return }
        var elapsed = Date().timeIntervalSince(takeStart) - pausedTotal
        if let p = pauseBegan { elapsed -= Date().timeIntervalSince(p) }
        let s = max(0, Int(elapsed))
        strip.model.elapsed = String(format: "%d:%02d", s / 60, s % 60)

        tickCount += 1
        if tickCount % 2 == 0, let wid = plan?.windowID, !following { followWindow(wid) }
    }

    /// One window mode: if the window moved or resized, move the crop (and the outline) with it.
    /// The output size stays fixed; a different shape is scaled to fit on navy.
    private func followWindow(_ wid: CGWindowID) {
        guard let bounds = Geometry.windowBounds(wid), bounds != lastWindowBounds,
              let (id, crop, scr) = windowCrop(bounds), var p = plan else { return }
        lastWindowBounds = bounds
        let displayChanged = id != p.displayID
        p.displayID = id; p.screen = scr; p.crop = crop
        plan = p
        if let area = p.areaNS { outline.show(around: area) }
        following = true
        Task {
            defer { following = false }
            do {
                var display: SCDisplay?
                var excluded: [SCWindow] = []
                if displayChanged { (display, excluded) = try await captureTargets(displayID: id) }
                try await recorder.update(display: display, excluding: excluded, sourceRect: crop)
            } catch {
                NSLog("DemoBetter: following the window failed: %@", error.localizedDescription)
                lastWindowBounds = nil   // try again on the next tick
            }
        }
    }

    // MARK: Positions

    private func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func bubbleScreen() -> NSScreen {
        let c = NSPoint(x: bubble.frame.midX, y: bubble.frame.midY)
        return NSScreen.screens.first { NSMouseInRect(c, $0.frame, false) } ?? chosenScreen()
    }

    /// Saved spot if there is one, else bottom-left of the given screen.
    private func initialBubbleOrigin(on screen: NSScreen) -> NSPoint {
        let v = screen.visibleFrame
        let side = bubble.frame.width
        if let f = Prefs.bubbleFraction {
            let x = screen.frame.minX + f.x * screen.frame.width
            let y = screen.frame.minY + f.y * screen.frame.height
            return NSPoint(x: min(max(x, v.minX), v.maxX - side), y: min(max(y, v.minY), v.maxY - side))
        }
        return NSPoint(x: v.minX + 40, y: v.minY + 40 + 56)   // 56 leaves room for the strip below
    }

    private func saveBubblePosition() {
        let s = bubbleScreen()
        Prefs.bubbleFraction = CGPoint(x: (bubble.frame.minX - s.frame.minX) / s.frame.width,
                                       y: (bubble.frame.minY - s.frame.minY) / s.frame.height)
    }

    private static func newFileURL() -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' h.mm.ss a"
        return recordingsFolder.appendingPathComponent("Recording \(f.string(from: Date())).mp4")
    }

    // MARK: Right-click menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let shape = NSMenu()
        for s in BubbleShape.allCases {
            shape.add(s.title, checked: Prefs.shape == s) { [unowned self] in
                self.model.shape = s
            }
        }
        let size = NSMenu()
        for s in BubbleSize.allCases {
            size.add(s.title, checked: Prefs.size == s) { [unowned self] in
                self.model.size = s
            }
        }
        let cams = NSMenu()
        let currentCam = Devices.preferredCamera()?.uniqueID
        for d in Devices.cameras() {
            cams.add(d.localizedName, checked: d.uniqueID == currentCam) { [unowned self] in
                self.model.cameraID = d.uniqueID
            }
        }
        let mics = NSMenu()
        let currentMic = Devices.preferredMic()?.uniqueID
        for d in Devices.microphones() {
            mics.add(d.localizedName, checked: d.uniqueID == currentMic) { [unowned self] in self.model.micID = d.uniqueID }
        }
        for (title, sub) in [("Shape", shape), ("Size", size), ("Camera", cams), ("Microphone", mics)] {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = sub
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.add("Quit Demo Better") { [unowned self] in
            NSApp.terminate(nil)   // AppDelegate waits for a take in progress to finish saving
        }
        return menu
    }
}
