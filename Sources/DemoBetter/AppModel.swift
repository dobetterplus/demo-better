import AVFoundation
import AppKit
import Combine
import ScreenCaptureKit

struct DisplayInfo: Identifiable {
    let id: UInt32
    let name: String
    let detail: String
    var thumb: NSImage?
}

struct WindowChoice: Identifiable {
    let id: UInt32
    let title: String      // "App — window title"
    var appName = ""
    var windowTitle = ""
    var icon: NSImage?
    var thumb: NSImage?
}

struct RecordingRow: Identifiable {
    var id: URL { url }
    let url: URL
    let name: String
    let date: Date
    var length: String?
}

struct DeviceChoice: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Everything the window shows. Choices are saved to Prefs the moment they change, so the shortcut
/// (which never opens the window) records with the last settings.
@MainActor
final class AppModel: ObservableObject {
    enum Tab: String, CaseIterable { case record = "Record", recordings = "Recordings", settings = "Settings" }

    @Published var railCollapsed = false
    @Published var tab: Tab = .record { didSet { if tab == .recordings { refreshRemote() } } }

    @Published var displays: [DisplayInfo] = []
    @Published var displayID: UInt32 { didSet { Prefs.displayID = displayID; refreshArea() } }
    @Published var mode: CaptureMode { didSet { Prefs.mode = mode; if mode == .window { refreshWindows() } } }
    @Published var windows: [WindowChoice] = []
    @Published var windowID: UInt32? { didSet { Prefs.windowID = windowID } }
    @Published var areaText = ""

    @Published var shape: BubbleShape { didSet { Prefs.shape = shape; onBubbleChanged() } }
    @Published var size: BubbleSize { didSet { Prefs.size = size; onBubbleChanged() } }
    @Published var cameras: [DeviceChoice] = []
    @Published var mics: [DeviceChoice] = []
    @Published var cameraID: String { didSet { Prefs.cameraID = cameraID; onCameraChanged() } }
    @Published var micID: String { didSet { Prefs.micID = micID } }

    @Published var recordings: [RecordingRow] = []
    @Published var loginOn = LoginItem.isOn
    @Published var busy = false

    // Share links (piece 2)
    @Published var links: [String: LinkEntry] = LinkStore.load()      // keyed by recording file name
    @Published var remote: [String: RemoteDemo] = [:]                 // keyed by slug
    @Published var linkWork: [String: String] = [:]                   // file name -> progress text
    @Published var linkError: [String: String] = [:]
    @Published var confirmTakeDown: Set<String> = []
    @Published var copiedFile: String?
    lazy var share = ShareController(model: self)
    private var hoverOutline: HoverOutlineWindow?
    private var thumbGeneration = 0
    /// Snapshot mode: show sample data only, touch neither the screen nor the network.
    var offlineSample = false

    var onRecord: () -> Void = {}
    var onDrawArea: () -> Void = {}
    var onBubbleChanged: () -> Void = {}
    var onCameraChanged: () -> Void = {}
    var hideWindow: () -> Void = {}
    var showWindowAgain: () -> Void = {}

    static let shortcutText = "Control + Option + R"

    init() {
        let screens = NSScreen.screens
        let saved = Prefs.displayID
        displayID = (saved.flatMap { id in screens.contains { Self.id(of: $0) == id } ? id : nil }) ?? CGMainDisplayID()
        mode = Prefs.mode
        windowID = Prefs.windowID
        shape = Prefs.shape
        size = Prefs.size
        cameraID = Devices.preferredCamera()?.uniqueID ?? ""
        micID = Devices.preferredMic()?.uniqueID ?? ""
    }

    static func id(of screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    // MARK: Loading

    /// Called whenever the window opens.
    func reloadAll() {
        loadDisplays()
        loadDevices()
        refreshArea()
        loadRecordings()
        loginOn = LoginItem.isOn
        if mode == .window { refreshWindows() }
        refreshThumbnails()
    }

    func loadDisplays() {
        let old = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0.thumb) })
        displays = NSScreen.screens.map { s in
            let id = Self.id(of: s)
            let scale = s.backingScaleFactor
            let detail = "\(Int(s.frame.width * scale)) x \(Int(s.frame.height * scale))" + (id == CGMainDisplayID() ? "  main" : "")
            return DisplayInfo(id: id, name: s.localizedName, detail: detail, thumb: old[id] ?? nil)
        }
        if !displays.contains(where: { $0.id == displayID }) { displayID = CGMainDisplayID() }
    }

    func loadDevices() {
        cameras = Devices.cameras().map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) }
        mics = Devices.microphones().map { DeviceChoice(id: $0.uniqueID, name: $0.localizedName) }
    }

    func refreshArea() {
        if let r = Prefs.area(for: displayID) {
            areaText = "Saved area: \(Int(r.width)) x \(Int(r.height)) on \(displays.first { $0.id == displayID }?.name ?? "this screen")"
        } else {
            areaText = "No area drawn on this screen yet."
        }
    }

    func refreshWindows() {
        guard !offlineSample else { return }
        guard CGPreflightScreenCaptureAccess() else { windows = []; return }
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            let old = Dictionary(windows.map { ($0.id, $0.thumb) }, uniquingKeysWith: { a, _ in a })
            var list: [WindowChoice] = []
            var shots: [SCWindow] = []
            for w in content.windows {
                guard w.windowLayer == 0, w.frame.width >= 160, w.frame.height >= 120,
                      let app = w.owningApplication, app.bundleIdentifier != Bundle.main.bundleIdentifier,
                      let title = w.title, !title.trimmingCharacters(in: .whitespaces).isEmpty,
                      Geometry.display(for: w.frame) != nil else { continue }
                var c = WindowChoice(id: w.windowID, title: "\(app.applicationName) — \(title)")
                c.appName = app.applicationName
                c.windowTitle = title
                c.icon = NSRunningApplication(processIdentifier: app.processID)?.icon
                c.thumb = old[w.windowID] ?? nil
                list.append(c)
                shots.append(w)
            }
            windows = list
            if let id = windowID, !list.contains(where: { $0.id == id }) { windowID = nil }
            captureWindowThumbs(shots)
        }
    }

    /// Stills of each window, taken off the main thread; tiles show a placeholder until theirs arrives.
    private func captureWindowThumbs(_ shots: [SCWindow]) {
        thumbGeneration += 1
        let gen = thumbGeneration
        Task.detached(priority: .utility) { [weak self] in
            for w in shots.prefix(30) {
                let cfg = SCStreamConfiguration()
                cfg.width = 320
                cfg.height = max(2, Int((320 * w.frame.height / max(w.frame.width, 1)).rounded()))
                cfg.showsCursor = false
                guard let img = try? await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg) else { continue }
                let id = w.windowID
                await MainActor.run {
                    guard let self, self.thumbGeneration == gen, let i = self.windows.firstIndex(where: { $0.id == id }) else { return }
                    self.windows[i].thumb = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                }
            }
        }
    }

    /// Hovering a tile outlines that real window on screen.
    func hover(_ w: WindowChoice?) {
        guard let w else { hoverOutline?.orderOut(nil); return }
        guard let arr = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(w.id)) as? [[String: Any]],
              let b = arr.first?[kCGWindowBounds as String] as? [String: Any],
              let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { hoverOutline?.orderOut(nil); return }
        if hoverOutline == nil { hoverOutline = HoverOutlineWindow() }
        hoverOutline?.show(around: Geometry.nsRect(fromCG: r, primaryHeight: Geometry.primaryHeight))
    }

    func refreshThumbnails() {
        guard CGPreflightScreenCaptureAccess() else { return }
        Task {
            guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return }
            for d in content.displays {
                let cfg = SCStreamConfiguration()
                cfg.width = 320
                cfg.height = max(2, Int(320 * CGFloat(d.height) / CGFloat(max(d.width, 1))))
                cfg.showsCursor = false
                guard let img = try? await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(display: d, excludingWindows: []), configuration: cfg) else { continue }
                if let i = displays.firstIndex(where: { $0.id == d.displayID }) {
                    displays[i].thumb = NSImage(cgImage: img, size: NSSize(width: img.width, height: img.height))
                }
            }
        }
    }

    func loadRecordings() {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: Coordinator.recordingsFolder, includingPropertiesForKeys: keys)) ?? []
        let rows = files.filter { $0.pathExtension.lowercased() == "mp4" }.map { url -> RecordingRow in
            let v = try? url.resourceValues(forKeys: Set(keys))
            return RecordingRow(url: url, name: url.deletingPathExtension().lastPathComponent,
                                date: v?.creationDate ?? v?.contentModificationDate ?? .distantPast)
        }.sorted { $0.date > $1.date }
        recordings = rows
        Task {
            for row in rows {
                let seconds = (try? await AVURLAsset(url: row.url).load(.duration).seconds) ?? 0
                guard seconds.isFinite, let i = recordings.firstIndex(where: { $0.url == row.url }) else { continue }
                let s = Int(seconds.rounded())
                recordings[i].length = String(format: "%d:%02d", s / 60, s % 60)
            }
        }
    }

    // MARK: Actions

    func setLogin(_ on: Bool) {
        LoginItem.set(on)
        loginOn = LoginItem.isOn
    }

    func open(_ row: RecordingRow) { NSWorkspace.shared.open(row.url) }
    func reveal(_ row: RecordingRow) { NSWorkspace.shared.activateFileViewerSelecting([row.url]) }
    func openFolder() {
        try? FileManager.default.createDirectory(at: Coordinator.recordingsFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Coordinator.recordingsFolder)
    }

    func openSettingsFolder() {
        try? FileManager.default.createDirectory(at: LinkStore.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(LinkStore.folder)
    }

    // MARK: Share links

    var hasKey: Bool { offlineSample || ShareAPI.key() != nil }

    func setLink(_ file: String, _ entry: LinkEntry) {
        links[file] = entry
        LinkStore.save(links)
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func copyLink(_ file: String) {
        guard let u = links[file]?.url else { return }
        copyToClipboard(u)
        copiedFile = file
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.copiedFile == file { self?.copiedFile = nil }
        }
    }

    /// Opens with ?me=1 so your own views never count as plays.
    func openLink(_ url: String) {
        let withMe = url.contains("?") ? url + "&me=1" : url + "?me=1"
        if let u = URL(string: withMe) { NSWorkspace.shared.open(u) }
    }

    func getLink(_ row: RecordingRow) { share.askFromWindow(for: row.url) }

    func retry(_ row: RecordingRow) {
        guard let e = links[row.url.lastPathComponent] else { return getLink(row) }
        Task { await share.run(url: row.url, name: e.name) }
    }

    func takeDown(_ row: RecordingRow) {
        let file = row.url.lastPathComponent
        confirmTakeDown.remove(file)
        guard let e = links[file] else { return }
        guard let key = ShareAPI.key() else { linkError[file] = ShareError.noKey.text; return }
        linkWork[file] = "Taking the link down…"
        Task {
            do {
                if let slug = e.slug { try await ShareAPI.delete(slug: slug, key: key) }
                links[file] = nil
                LinkStore.save(links)
                linkError[file] = nil
            } catch { linkError[file] = error.localizedDescription }
            linkWork[file] = nil
        }
    }

    /// Latest link that is live, for "Copy last link" in the Dock menu.
    var lastLink: (name: String, url: String)? {
        links.values.filter { $0.uploaded && $0.url != nil }.max { $0.created < $1.created }.map { ($0.name, $0.url!) }
    }

    func refreshRemote() {
        guard !offlineSample else { return }
        guard links.values.contains(where: { $0.slug != nil }), let key = ShareAPI.key() else { return }
        Task {
            guard let list = try? await ShareAPI.list(key: key) else { return }
            remote = Dictionary(list.map { ($0.slug, $0) }, uniquingKeysWith: { a, _ in a })
        }
    }

    private static let timeFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "h:mm a"; return f }()
    private static let dayFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MMM d, h:mm a"; return f }()

    static func clock(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Not watched yet" or "Watched · 1:42 of 2:14 · today 3:10 PM".
    func watchedText(for entry: LinkEntry) -> String {
        guard let slug = entry.slug, let r = remote[slug] else { return "Checking views…" }
        guard let last = r.plays.max(by: { ($0.ts ?? .distantPast) < ($1.ts ?? .distantPast) }) else { return "Not watched yet" }
        let total = r.duration ?? Double(entry.duration)
        var text = "Watched · \(Self.clock(last.seconds)) of \(Self.clock(total))"
        if let ts = last.ts {
            let cal = Calendar.current
            let when = cal.isDateInToday(ts) ? "today " + Self.timeFormat.string(from: ts)
                : cal.isDateInYesterday(ts) ? "yesterday " + Self.timeFormat.string(from: ts) : Self.dayFormat.string(from: ts)
            text += " · " + when
        }
        if r.plays.count > 1 { text += " · \(r.plays.count) views" }
        return text
    }
}
