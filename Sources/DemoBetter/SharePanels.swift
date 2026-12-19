import AVFoundation
import AppKit
import Combine
import SwiftUI

// The small panel that shows after a take ("Who's this for?", progress, "Link ready") and the flow behind it.

@MainActor
final class SharePanelModel: ObservableObject {
    enum Mode { case ask, working, ready, failed }
    @Published var mode: Mode = .ask
    @Published var name = ""
    @Published var message = ""
    @Published var link = ""
    @Published var copied = false
    var onSubmit: (String) -> Void = { _ in }
    var onSkip: () -> Void = {}
    var onRetry: () -> Void = {}
    var onCopy: () -> Void = {}
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
}

struct SharePanelView: View {
    @ObservedObject var model: SharePanelModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                PlusMark(size: 11)
                Text(title).font(Theme.font(14, .semibold)).foregroundStyle(Theme.ink)
                Spacer()
            }
            switch model.mode {
            case .ask:
                TextField("Alex Rivera", text: $model.name)
                    .textFieldStyle(BrandTextFieldStyle())
                    .focused($focused)
                    .onSubmit { submit() }
                    .onExitCommand { model.onSkip() }
                HStack(spacing: 8) {
                    Button("Get link") { submit() }
                        .buttonStyle(BrandButtonStyle())
                        .disabled(model.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Just save it") { model.onSkip() }.buttonStyle(QuietButtonStyle())
                }
                Caption("Your video is already saved. A name makes a link you can send.")
                    .onAppear { focused = true }
            case .working:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.message).font(Theme.font(13)).foregroundStyle(Theme.ink)
                }
            case .ready:
                Text(model.link)
                    .font(Theme.font(13, .medium)).foregroundStyle(Theme.accent)
                    .textSelection(.enabled).lineLimit(2)
                HStack(spacing: 8) {
                    Button(model.copied ? "Copied" : "Copy") { model.onCopy() }.buttonStyle(BrandButtonStyle())
                    Button("Open") { model.onOpen() }.buttonStyle(QuietButtonStyle())
                    Button("Close") { model.onClose() }.buttonStyle(QuietButtonStyle())
                }
                Caption("It's already on your clipboard.")
            case .failed:
                Text(model.message).font(Theme.font(12)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if model.onRetryAvailable { Button("Retry") { model.onRetry() }.buttonStyle(BrandButtonStyle()) }
                    Button("Close") { model.onClose() }.buttonStyle(QuietButtonStyle())
                }
            }
        }
        .padding(16)
        .frame(width: 330, alignment: .leading)
        .background(Theme.surface)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardEdge, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .tint(Theme.buttonFill)
    }

    private var title: String {
        switch model.mode {
        case .ask: return "Who's this for?"
        case .working: return "Share link"
        case .ready: return "Link ready"
        case .failed: return "Upload failed"
        }
    }

    private func submit() {
        let n = model.name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { model.onSubmit(n) }
    }
}

extension SharePanelModel {
    var onRetryAvailable: Bool { mode == .failed && !message.contains("key file is missing") }
}

/// Can take typing without pulling the whole app forward.
final class SharePanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 330, height: 150),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: - The flow

@MainActor
final class ShareController {
    unowned let model: AppModel
    let panelModel = SharePanelModel()
    private(set) lazy var panel: SharePanel = {
        let p = SharePanel()
        let host = NSHostingView(rootView: SharePanelView(model: panelModel))
        p.contentView = host
        return p
    }()
    private var closeTimer: Timer?
    private var sub: AnyCancellable?
    private var pending: (url: URL, name: String)?

    init(model: AppModel) {
        self.model = model
        panelModel.onSkip = { [unowned self] in dismiss() }
        panelModel.onClose = { [unowned self] in dismiss() }
        panelModel.onCopy = { [unowned self] in
            model.copyToClipboard(panelModel.link)
            panelModel.copied = true
        }
        panelModel.onOpen = { [unowned self] in model.openLink(panelModel.link) }
        panelModel.onRetry = { [unowned self] in if let p = pending { Task { await run(url: p.url, name: p.name) } } }
        sub = panelModel.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refit() }
        }
    }

    // MARK: Entry points

    /// Right after a take is saved. The file is already on disk; this only asks.
    func afterRecording(url: URL, near bubble: NSRect) {
        guard model.hasKey else { return }   // sharing is off: just save
        ask(for: url, anchor: bubble)
    }

    /// "Get link" on a recording without one.
    func askFromWindow(for url: URL) { ask(for: url, anchor: nil) }

    private func ask(for url: URL, anchor: NSRect?) {
        guard model.linkWork[url.lastPathComponent] == nil else { return }
        pending = (url, "")
        panelModel.name = model.links[url.lastPathComponent]?.name ?? ""
        panelModel.mode = .ask
        panelModel.copied = false
        panelModel.onSubmit = { [unowned self] name in
            pending = (url, name)
            Task { await run(url: url, name: name) }
        }
        place(anchor: anchor)
        panel.makeKeyAndOrderFront(nil)
    }

    /// A new take is starting: the panel must not end up in the video.
    func dismissForNewTake() { dismiss() }

    func dismiss() {
        closeTimer?.invalidate(); closeTimer = nil
        panel.orderOut(nil)
    }

    // MARK: The work

    func run(url: URL, name: String) async {
        let file = url.lastPathComponent
        guard model.linkWork[file] == nil else { return }
        guard let key = ShareAPI.key() else {
            fail(ShareError.noKey.text, file: file)
            return
        }
        closeTimer?.invalidate()
        var entry = model.links[file] ?? LinkEntry(name: name)
        entry.name = name
        if entry.duration == 0 {
            let s = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            entry.duration = s.isFinite ? Int(s.rounded()) : 0
        }
        model.setLink(file, entry)
        model.linkError[file] = nil
        setWork(file, "Getting your link ready…")
        do {
            setWork(file, "Making a web copy…")
            let out = try await WebCopy.make(from: url)
            if entry.slug == nil || entry.url == nil {
                setWork(file, "Getting your link ready…")
                let made = try await ShareAPI.create(name: name, duration: entry.duration, key: key)
                entry.slug = made.slug; entry.url = made.url
                model.setLink(file, entry)
            }
            setWork(file, "Uploading the video…")
            try await ShareAPI.upload(slug: entry.slug!, kind: "video", file: out.video, contentType: "video/mp4", key: key)
            entry.uploaded = true
            model.setLink(file, entry)
            try? await ShareAPI.upload(slug: entry.slug!, kind: "poster", file: out.poster, contentType: "image/jpeg", key: key)
            model.linkWork[file] = nil
            model.copyToClipboard(entry.url!)
            panelModel.link = entry.url!
            panelModel.copied = false
            panelModel.mode = .ready
            if !panel.isVisible { place(anchor: nil); panel.orderFrontRegardless() }
            closeTimer?.invalidate()
            closeTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
                Task { @MainActor in self?.dismiss() }
            }
            model.refreshRemote()
        } catch {
            fail(error.localizedDescription, file: file)
        }
    }

    private func setWork(_ file: String, _ text: String) {
        model.linkWork[file] = text
        panelModel.message = text
        panelModel.mode = .working
    }

    private func fail(_ text: String, file: String) {
        model.linkWork[file] = nil
        model.linkError[file] = text
        panelModel.message = text + (text.contains("saved on your Mac") ? "" : " Your video is saved; you can retry from the Recordings tab too.")
        panelModel.mode = .failed
        if !panel.isVisible { place(anchor: nil); panel.orderFrontRegardless() }
    }

    // MARK: Placement

    private func refit() {
        guard panel.isVisible, let host = panel.contentView as? NSHostingView<SharePanelView> else { return }
        let size = host.fittingSize
        var f = panel.frame
        let top = f.maxY
        f.size = NSSize(width: max(size.width, 330), height: max(size.height, 60))
        f.origin.y = top - f.height
        panel.setFrame(f, display: true)
    }

    private func place(anchor: NSRect?) {
        guard let host = panel.contentView as? NSHostingView<SharePanelView> else { return }
        let size = host.fittingSize
        panel.setContentSize(NSSize(width: max(size.width, 330), height: max(size.height, 60)))
        let w = panel.frame.width, h = panel.frame.height
        if let b = anchor {
            let screen = NSScreen.screens.first { $0.frame.contains(NSPoint(x: b.midX, y: b.midY)) } ?? NSScreen.main
            let vis = screen?.visibleFrame ?? b
            var x = b.maxX + 14
            if x + w > vis.maxX - 4 { x = b.minX - w - 14 }
            x = min(max(x, vis.minX + 4), vis.maxX - w - 4)
            var y = b.maxY - h
            y = min(max(y, vis.minY + 4), vis.maxY - h - 4)
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else if panel.isVisible == false {
            let vis = (NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            panel.setFrameOrigin(NSPoint(x: vis.midX - w / 2, y: vis.maxY - h - 80))
        }
    }
}
