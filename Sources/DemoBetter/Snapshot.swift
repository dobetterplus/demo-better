import AppKit
import SwiftUI

/// `DemoBetter --selftest --snapshot <folder>`: draws each tab of the main window into PNGs, off screen.
/// No hotkey, no capture, no camera, no Dock icon.
@MainActor
enum Snapshot {
    static func render(to folder: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        for dir in [URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("../../Resources/Fonts").standardizedFileURL] {
            for file in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
            }
        }
        Theme.registerFonts()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let model = AppModel()
        model.offlineSample = true
        model.displays = [
            DisplayInfo(id: 1, name: "Studio Display", detail: "5120 x 2880  main", thumb: nil),
            DisplayInfo(id: 2, name: "Built-in Display", detail: "1920 x 1080", thumb: nil),
            DisplayInfo(id: 3, name: "External Display", detail: "1920 x 1080", thumb: nil),
        ]
        func sample(_ color: NSColor, _ label: String) -> NSImage {
            let img = NSImage(size: NSSize(width: 320, height: 200))
            img.lockFocus()
            color.setFill(); NSRect(x: 0, y: 0, width: 320, height: 200).fill()
            NSColor.white.withAlphaComponent(0.85).setFill(); NSRect(x: 0, y: 170, width: 320, height: 30).fill()
            NSColor.white.withAlphaComponent(0.5).setFill()
            for i in 0..<5 { NSRect(x: 20, y: 130 - CGFloat(i) * 22, width: CGFloat(120 + (i * 37) % 160), height: 10).fill() }
            (label as NSString).draw(at: NSPoint(x: 10, y: 176), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
            img.unlockFocus()
            return img
        }
        func icon(_ name: String) -> NSImage? { NSImage(systemSymbolName: name, accessibilityDescription: nil) }
        model.windows = [
            WindowChoice(id: 10, title: "Safari — Example Co | Home", appName: "Safari", windowTitle: "Example Co | Home", icon: icon("safari"), thumb: sample(.systemBlue, "example.com")),
            WindowChoice(id: 11, title: "Numbers — Pipeline 2027", appName: "Numbers", windowTitle: "Pipeline 2027", icon: icon("tablecells"), thumb: sample(.systemGreen, "Pipeline 2027")),
            WindowChoice(id: 12, title: "Terminal — notes", appName: "Terminal", windowTitle: "notes", icon: icon("terminal"), thumb: sample(.darkGray, "notes")),
            WindowChoice(id: 13, title: "Chrome — A very long window title that has to be cut off somewhere", appName: "Google Chrome", windowTitle: "A very long window title that has to be cut off somewhere", icon: icon("globe"), thumb: sample(.systemOrange, "Chrome")),
            WindowChoice(id: 14, title: "Chrome — Loading", appName: "Google Chrome", windowTitle: "Still loading (placeholder tile)", icon: icon("globe"), thumb: nil),
        ]
        model.windowID = 11
        model.areaText = "Saved area: 1280 x 720 on Studio Display"
        model.recordings = [
            RecordingRow(url: URL(fileURLWithPath: "/tmp/a.mp4"), name: "Recording 2026-12-11 at 3.42.10 PM", date: Date(), length: "2:14"),
            RecordingRow(url: URL(fileURLWithPath: "/tmp/b.mp4"), name: "Recording 2026-12-11 at 11.05.51 AM", date: Date().addingTimeInterval(-14_000), length: "0:48"),
        ]
        model.links = [
            "a.mp4": LinkEntry(name: "Alex Rivera", slug: "alex-rivera", url: "https://demos.example.com/v/alex-rivera", uploaded: true, duration: 134),
            "b.mp4": LinkEntry(name: "Sam Chen", slug: "sam-chen", url: "https://demos.example.com/v/sam-chen", uploaded: false, duration: 48),
        ]
        model.remote = ["alex-rivera": RemoteDemo(slug: "alex-rivera", url: "", live: true, duration: 134,
                                                plays: [RemotePlay(ts: Date(), seconds: 102)])]
        model.linkError["b.mp4"] = "Couldn't reach demos.example.com. Check the internet and try again."
        model.loadDevices()
        Theme.drawFakeLights = true
        func shoot<V: View>(_ root: V, size: NSSize?, appearance: NSAppearance.Name, file: String, settle: Double) {
            let view = NSHostingView(rootView: root)
            let size = size ?? view.fittingSize
            view.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: size.width, height: size.height),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = view
            window.orderFrontRegardless()
            RunLoop.current.run(until: Date().addingTimeInterval(settle))
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = folder.appendingPathComponent("\(file).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print("wrote", url.path)
            window.orderOut(nil)
        }
        for (look, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            for (tab, mode) in [(AppModel.Tab.record, CaptureMode.whole), (.record, .window), (.record, .area), (.recordings, .whole), (.settings, .whole)] {
                model.tab = tab
                model.mode = mode
                model.railCollapsed = false
                let base = tab == .record ? "record-\(mode.rawValue)" : tab.rawValue.lowercased()
                shoot(MainView(model: model), size: NSSize(width: 860, height: 760), appearance: look, file: "\(base)-\(name)", settle: 0.6)
            }
            model.tab = .recordings
            model.railCollapsed = true
            shoot(MainView(model: model), size: NSSize(width: 860, height: 760), appearance: look, file: "recordings-collapsed-\(name)", settle: 0.8)
            model.railCollapsed = false
            for (mode, pname) in [(SharePanelModel.Mode.ask, "panel-ask"), (.working, "panel-working"), (.ready, "panel-ready"), (.failed, "panel-failed")] {
                let pm = SharePanelModel()
                pm.mode = mode
                pm.name = "Alex Rivera"
                pm.message = mode == .working ? "Uploading the video…" : "Couldn't reach demos.example.com. Check the internet and try again. Your video is saved; you can retry from the Recordings tab too."
                pm.link = "https://demos.example.com/v/alex-rivera"
                shoot(SharePanelView(model: pm).padding(20).background(Theme.canvas), size: nil, appearance: look, file: "\(pname)-\(name)", settle: 0.4)
            }
        }
    }
}
