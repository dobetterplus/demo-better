import AVFoundation
import AppKit
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Brand

enum Brand {
    static let navy = NSColor(srgbRed: 4 / 255, green: 17 / 255, blue: 42 / 255, alpha: 1)
    static let blue = NSColor(srgbRed: 22 / 255, green: 102 / 255, blue: 186 / 255, alpha: 1)
    static let gold = NSColor(srgbRed: 252 / 255, green: 188 / 255, blue: 4 / 255, alpha: 1)
}

// MARK: - Saved choices

enum BubbleShape: String, CaseIterable {
    case circle, roundedSquare
    var title: String { self == .circle ? "Circle" : "Rounded square" }
}

enum BubbleSize: String, CaseIterable {
    case small, medium, large
    var title: String { rawValue.capitalized }
    var points: CGFloat {
        switch self {
        case .small: return 160
        case .medium: return 240
        case .large: return 340
        }
    }
}

enum CaptureMode: String, CaseIterable {
    case whole, window, area
    var title: String {
        switch self {
        case .whole: return "Whole screen"
        case .window: return "One window"
        case .area: return "Custom area"
        }
    }
}

enum Prefs {
    private static let d = UserDefaults.standard
    static var mode: CaptureMode {
        get { CaptureMode(rawValue: d.string(forKey: "mode") ?? "") ?? .whole }
        set { d.set(newValue.rawValue, forKey: "mode") }
    }
    /// Saved screen; nil means the main display.
    static var displayID: UInt32? {
        get { d.object(forKey: "displayID") as? UInt32 }
        set { d.set(newValue, forKey: "displayID") }
    }
    static var windowID: UInt32? {
        get { d.object(forKey: "windowID") as? UInt32 }
        set { d.set(newValue, forKey: "windowID") }
    }
    /// The drawn area for one display: points, top-left origin, local to that display.
    static func area(for display: UInt32) -> CGRect? {
        guard let a = d.array(forKey: "area.\(display)") as? [Double], a.count == 4 else { return nil }
        return CGRect(x: a[0], y: a[1], width: a[2], height: a[3])
    }
    static func setArea(_ r: CGRect?, for display: UInt32) {
        d.set(r.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }, forKey: "area.\(display)")
    }
    static var didAutoEnableLogin: Bool {
        get { d.bool(forKey: "didAutoEnableLogin") }
        set { d.set(newValue, forKey: "didAutoEnableLogin") }
    }
    static var shape: BubbleShape {
        get { BubbleShape(rawValue: d.string(forKey: "shape") ?? "") ?? .circle }
        set { d.set(newValue.rawValue, forKey: "shape") }
    }
    static var size: BubbleSize {
        get { BubbleSize(rawValue: d.string(forKey: "size") ?? "") ?? .medium }
        set { d.set(newValue.rawValue, forKey: "size") }
    }
    static var cameraID: String? {
        get { d.string(forKey: "cameraID") }
        set { d.set(newValue, forKey: "cameraID") }
    }
    static var micID: String? {
        get { d.string(forKey: "micID") }
        set { d.set(newValue, forKey: "micID") }
    }
    /// Where the bubble sits, as a fraction of the screen (0...1 from the bottom-left).
    static var bubbleFraction: CGPoint? {
        get {
            guard let a = d.array(forKey: "bubbleFraction") as? [Double], a.count == 2 else { return nil }
            return CGPoint(x: a[0], y: a[1])
        }
        set { d.set(newValue.map { [Double($0.x), Double($0.y)] }, forKey: "bubbleFraction") }
    }
}

// MARK: - Cameras and microphones

enum Devices {
    static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video, position: .unspecified).devices
    }

    static func microphones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified).devices
    }

    /// Saved choice if it is still plugged in, else the system default.
    static func preferredCamera() -> AVCaptureDevice? {
        let all = cameras()
        if let id = Prefs.cameraID, let match = all.first(where: { $0.uniqueID == id }) { return match }
        return AVCaptureDevice.default(for: .video) ?? all.first
    }

    /// Saved choice if it is still plugged in, else the system default.
    static func preferredMic() -> AVCaptureDevice? {
        let all = microphones()
        if let id = Prefs.micID, let match = all.first(where: { $0.uniqueID == id }) { return match }
        return AVCaptureDevice.default(for: .audio) ?? all.first
    }
}

// MARK: - Global shortcut (Carbon; needs no Accessibility permission)

enum HotKeys {
    static var handlers: [UInt32: () -> Void] = [:]
    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var installed = false

    static func register(id: UInt32, keyCode: Int, modifiers: Int, action: @escaping () -> Void) {
        install()
        unregister(id: id)
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: 0x5343_5243, id: id)   // 'SCRC'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[id] = ref
            handlers[id] = action
        } else {
            NSLog("DemoBetter: could not register hot key %d (status %d)", id, status)
        }
    }

    static func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeys.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: - Menu helper

/// Keeps a closure alive for an NSMenuItem (menu item targets are weak).
final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, checked: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
        let box = MenuAction(action)
        let item = NSMenuItem(title: title, action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = box
        item.representedObject = box
        item.state = checked ? .on : .off
        addItem(item)
        return item
    }
}

// MARK: - Start at login

enum LoginItem {
    private static var agentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/com.chriscordon.demobetter.plist")
    }

    static var isOn: Bool {
        SMAppService.mainApp.status == .enabled || FileManager.default.fileExists(atPath: agentURL.path)
    }

    static func set(_ on: Bool) {
        if on {
            if SMAppService.mainApp.status == .enabled { return }
            do { try SMAppService.mainApp.register() } catch {
                NSLog("DemoBetter: login item failed (%@); writing a LaunchAgent instead", error.localizedDescription)
                let plist: [String: Any] = [
                    "Label": "com.chriscordon.demobetter",
                    "ProgramArguments": ["/Applications/Demo Better.app/Contents/MacOS/DemoBetter", "--background"],
                    "RunAtLoad": true,
                ]
                try? FileManager.default.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                (plist as NSDictionary).write(to: agentURL, atomically: true)
            }
        } else {
            try? SMAppService.mainApp.unregister()
            try? FileManager.default.removeItem(at: agentURL)
        }
    }
}
