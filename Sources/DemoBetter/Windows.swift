import AVFoundation
import AppKit
import Combine
import SwiftUI

// MARK: - Camera preview

/// Runs the camera only while the bubble is on screen (so the camera light is off otherwise).
final class CameraPreview {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.chriscordon.demobetter.camera")
    private(set) var isRunning = false

    func start(device: AVCaptureDevice?, then done: (() -> Void)? = nil) {
        isRunning = true
        queue.async { [session] in
            session.beginConfiguration()
            for input in session.inputs { session.removeInput(input) }
            if let device, let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
            }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
            DispatchQueue.main.async { done?() }
        }
    }

    func stop() {
        isRunning = false
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }
}

// MARK: - The camera bubble

final class BubbleView: NSView {
    let preview: AVCaptureVideoPreviewLayer
    var menuProvider: (() -> NSMenu)?
    var shape: BubbleShape = .circle { didSet { needsLayout = true } }

    init(session: AVCaptureSession) {
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Brand.navy.cgColor
        layer?.borderColor = Brand.gold.cgColor
        layer?.borderWidth = 3
        layer?.masksToBounds = true
        preview.videoGravity = .resizeAspectFill
        layer?.addSublayer(preview)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        preview.frame = bounds
        layer?.cornerRadius = shape == .circle ? min(bounds.width, bounds.height) / 2 : bounds.width * 0.14
    }

    /// Selfie-style mirror, as in every video-call app. Call after the camera input exists.
    func applyMirror() {
        if let c = preview.connection, c.isVideoMirroringSupported {
            c.automaticallyAdjustsVideoMirroring = false
            c.isVideoMirrored = true
        }
    }

    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func rightMouseDown(with event: NSEvent) {
        if let menu = menuProvider?() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

/// A borderless, always-on-top window that never takes focus. The recording captures it
/// like any other window; nothing is composited.
class FloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class BubbleWindow: FloatingPanel {
    let bubbleView: BubbleView
    /// Called when the user drags the bubble (not when the app moves it).
    var onUserMoved: (() -> Void)?
    var onMoved: (() -> Void)?
    var isMovingProgrammatically = false

    init(session: AVCaptureSession) {
        bubbleView = BubbleView(session: session)
        super.init(size: NSSize(width: 240, height: 240))
        contentView = bubbleView
        isMovableByWindowBackground = true
        level = .floating
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: self, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.onMoved?()
            if !self.isMovingProgrammatically { self.onUserMoved?() }
        }
    }

    /// Apply shape and size, keeping the bubble's centre where it was.
    func apply(shape: BubbleShape, size: BubbleSize) {
        bubbleView.shape = shape
        let side = size.points
        let c = NSPoint(x: frame.midX, y: frame.midY)
        isMovingProgrammatically = true
        setFrame(NSRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side), display: true)
        isMovingProgrammatically = false
    }

    func move(to origin: NSPoint) {
        isMovingProgrammatically = true
        setFrameOrigin(origin)
        isMovingProgrammatically = false
    }
}

// MARK: - Control strip

final class StripModel: ObservableObject {
    enum Mode { case setup, recording, paused, saving, saved }
    @Published var mode: Mode = .setup
    @Published var elapsed = "0:00"
    var onRecord: () -> Void = {}
    var onClose: () -> Void = {}
    var onPause: () -> Void = {}
    var onStop: () -> Void = {}
    var onStartOver: () -> Void = {}
}

private struct StripButtonStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(primary ? Color(nsColor: Brand.navy) : .white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(primary ? Color(nsColor: Brand.gold) : Color(nsColor: Brand.blue)))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct StripView: View {
    @ObservedObject var model: StripModel
    var body: some View {
        HStack(spacing: 10) {
            switch model.mode {
            case .setup:
                Button("Record") { model.onRecord() }.buttonStyle(StripButtonStyle(primary: true))
                Button("Close") { model.onClose() }.buttonStyle(StripButtonStyle())
            case .recording, .paused:
                Circle().fill(model.mode == .recording ? Color.red : Color.gray).frame(width: 9, height: 9)
                Text(model.elapsed).font(.system(size: 14, weight: .semibold).monospacedDigit()).foregroundColor(.white)
                Button(model.mode == .recording ? "Pause" : "Resume") { model.onPause() }.buttonStyle(StripButtonStyle())
                Button("Stop") { model.onStop() }.buttonStyle(StripButtonStyle(primary: true))
                Button("Start Over") { model.onStartOver() }.buttonStyle(StripButtonStyle())
            case .saving:
                Text("Saving...").font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
            case .saved:
                Text("Saved").font(.system(size: 14, weight: .semibold)).foregroundColor(Color(nsColor: Brand.gold))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Capsule().fill(Color(nsColor: Brand.navy)))
        .overlay(Capsule().stroke(Color(nsColor: Brand.gold).opacity(0.7), lineWidth: 1))
        .fixedSize()
    }
}

/// Sits just under the bubble (or above it near the bottom edge) and follows it.
/// Never part of the recording: the recorder excludes this window.
final class StripWindow: FloatingPanel {
    let model = StripModel()
    private let hosting: NSHostingView<AnyView>

    init() {
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        super.init(size: NSSize(width: 300, height: 48))
        hosting.rootView = AnyView(StripView(model: model))
        contentView = hosting
        level = .floating
    }

    func fit() {
        let size = hosting.fittingSize
        setContentSize(NSSize(width: max(size.width, 60), height: max(size.height, 30)))
    }

    func place(under bubble: NSRect) {
        fit()
        let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: bubble.midX, y: bubble.midY)) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? bubble
        var x = bubble.midX - frame.width / 2
        x = min(max(x, visible.minX + 4), visible.maxX - frame.width - 4)
        var y = bubble.minY - 10 - frame.height
        if y < visible.minY + 4 { y = bubble.maxY + 10 }
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

// MARK: - Countdown

final class CountdownWindow: FloatingPanel {
    private let label = NSTextField(labelWithString: "3")

    init() {
        super.init(size: NSSize(width: 300, height: 300))
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 300))
        box.wantsLayer = true
        box.layer?.backgroundColor = Brand.navy.withAlphaComponent(0.88).cgColor
        box.layer?.cornerRadius = 150
        box.layer?.borderColor = Brand.gold.cgColor
        box.layer?.borderWidth = 4
        label.font = .systemFont(ofSize: 190, weight: .bold)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 40, width: 300, height: 220)
        box.addSubview(label)
        contentView = box
        ignoresMouseEvents = true
        level = .screenSaver
    }

    func show(number: Int, centeredAt c: NSPoint) {
        label.stringValue = "\(number)"
        setFrameOrigin(NSPoint(x: c.x - frame.width / 2, y: c.y - frame.height / 2))
        orderFrontRegardless()
    }
}

// MARK: - Recording outline

private final class OutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 2, yRadius: 2)
        path.lineWidth = 2
        path.setLineDash([9, 6], count: 2, phase: 0)
        Brand.gold.setStroke()
        path.stroke()
    }
}

/// A thin dashed gold frame just outside the recorded area. Click-through; the recorder excludes it.
final class OutlineWindow: FloatingPanel {
    private static let margin: CGFloat = 5
    init() {
        super.init(size: NSSize(width: 100, height: 100))
        contentView = OutlineView()
        ignoresMouseEvents = true
        level = .floating
    }

    /// `area` is the recorded rectangle in screen (NS) coordinates.
    func show(around area: NSRect) {
        setFrame(area.insetBy(dx: -Self.margin, dy: -Self.margin), display: true)
        contentView?.needsDisplay = true
        orderFrontRegardless()
    }
}

/// A thin solid gold frame around a real window while the user hovers its tile. Click-through.
private final class HoverOutlineView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
        path.lineWidth = 3
        Brand.gold.setStroke()
        path.stroke()
    }
}

final class HoverOutlineWindow: FloatingPanel {
    init() {
        super.init(size: NSSize(width: 100, height: 100))
        contentView = HoverOutlineView()
        ignoresMouseEvents = true
        level = .floating
    }

    func show(around r: NSRect) {
        setFrame(r.insetBy(dx: -3, dy: -3), display: true)
        contentView?.needsDisplay = true
        orderFrontRegardless()
    }
}

// MARK: - Area picker

private final class AreaPickView: NSView {
    var onDone: ((NSRect?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?

    private var dragRect: NSRect? {
        guard let a = start, let b = current else { return nil }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.45).setFill()
        bounds.fill()
        if let r = dragRect {
            NSGraphicsContext.current?.compositingOperation = .clear
            r.fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            let path = NSBezierPath(rect: r)
            path.lineWidth = 2
            path.setLineDash([9, 6], count: 2, phase: 0)
            Brand.gold.setStroke()
            path.stroke()
            let label = "\(Int(r.width)) x \(Int(r.height))" as NSString
            label.draw(at: NSPoint(x: r.minX + 6, y: max(r.minY - 20, 4)), withAttributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white])
        } else {
            let text = "Drag a rectangle over what you want to record. Esc cancels." as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20, weight: .semibold),
                                                        .foregroundColor: NSColor.white]
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil); current = start; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil); needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        let r = dragRect
        if let r, r.width >= 60, r.height >= 60 { onDone?(r) } else { start = nil; current = nil; needsDisplay = true }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onDone?(nil) }   // Esc
    }
}

/// A dimmed overlay on one screen. The user drags a rectangle; `onPicked` gets it in display-local points
/// (top-left origin), or nil if he pressed Esc.
final class AreaPickerWindow: NSPanel {
    private let pickView = AreaPickView()
    var onPicked: ((CGRect?) -> Void)?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        isReleasedWhenClosed = false
        contentView = pickView
        setFrame(screen.frame, display: false)
        pickView.onDone = { [weak self] r in
            guard let self else { return }
            var local: CGRect?
            if let r {
                // view coordinates are bottom-left; the saved area is top-left local
                local = CGRect(x: r.minX, y: screen.frame.height - r.maxY, width: r.width, height: r.height)
            }
            self.orderOut(nil)
            self.onPicked?(local)
        }
    }
    override var canBecomeKey: Bool { true }

    func present() {
        NSApp.activate()
        makeKeyAndOrderFront(nil)
        makeFirstResponder(pickView)
    }
}
