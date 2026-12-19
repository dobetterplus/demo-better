import AppKit
import SwiftUI

/// The Dock window: Record, Recordings, Settings. Closing it only hides it; the shortcut keeps working.
@MainActor
final class MainWindow {
    private let model: AppModel
    private lazy var window: NSWindow = {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 700),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Demo Better"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = Theme.canvasNS
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 520)
        window.contentView = NSHostingView(rootView: MainView(model: model))
        window.center()
        window.setFrameAutosaveName("DemoBetterMain")
        return window
    }()

    private var refreshTimer: Timer?

    init(model: AppModel) {
        self.model = model
        // Watched status refreshes every couple of minutes while the window is open.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.window.isVisible else { return }
                self.model.refreshRemote()
            }
        }
    }

    var isVisible: Bool { window.isVisible }

    func show() {
        model.reloadAll()
        model.refreshRemote()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func hide() { model.hover(nil); window.orderOut(nil) }
}

// MARK: - Shell

struct MainView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme

    private var railWidth: CGFloat { model.railCollapsed ? 84 : 196 }

    var body: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 0) {
                Rail(model: model, dark: scheme == .dark)
                    .frame(width: railWidth)
                    .clipped()
                VStack(spacing: 0) {
                    topBar
                    header
                    Group {
                        switch model.tab {
                        case .record: RecordTab(model: model)
                        case .recordings: RecordingsTab(model: model)
                        case .settings: SettingsTab(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity)
                .background(Theme.canvas)
            }
            // Window title, centered across the whole window.
            HStack(spacing: 8) {
                Text("+").font(Theme.font(22, .semibold)).foregroundStyle(Theme.gold).offset(y: -1)
                (Text("Demo").foregroundColor(Theme.titleDo) + Text(" Better").foregroundColor(Theme.titleBetter))
                    .font(Theme.font(16, .semibold)).tracking(-0.3)
            }
            .frame(maxWidth: .infinity).frame(height: 52)
            .allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.2), value: model.railCollapsed)
        .tint(Theme.buttonFill)
    }

    private var topBar: some View {
        ZStack(alignment: .leading) {
            Theme.bar
            Button { model.railCollapsed.toggle() } label: {
                Image(systemName: "sidebar.left").font(.system(size: 15, weight: .regular))
                    .foregroundStyle(Theme.icon).frame(width: 32, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show or hide sidebar")
            .padding(.leading, 14)
        }
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.barLine).frame(height: 1) }
    }

    private var header: some View {
        HStack {
            Spacer()
            DoBetterLogo(height: 18)
        }
        .padding(.horizontal, 28)
        .frame(height: 52)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.barLine).frame(height: 1) }
    }
}

/// The blue gradient rail: lights at the top, then icon + label nav items.
struct Rail: View {
    @ObservedObject var model: AppModel
    let dark: Bool

    private func icon(_ tab: AppModel.Tab) -> String {
        switch tab {
        case .record: return "record.circle"
        case .recordings: return "play.rectangle"
        case .settings: return "gearshape"
        }
    }

    var body: some View {
        let collapsed = model.railCollapsed
        VStack(alignment: .leading, spacing: 7) {
            ForEach(AppModel.Tab.allCases, id: \.self) { tab in
                let picked = model.tab == tab
                Button { model.tab = tab } label: {
                    HStack(spacing: 13) {
                        Image(systemName: icon(tab)).font(.system(size: 16, weight: .regular))
                            .foregroundStyle(picked ? Theme.blue : Color(hex: 0xB9DCFF))
                            .frame(width: 22)
                        if !collapsed {
                            Text(tab.rawValue).font(Theme.font(14, picked ? .semibold : .medium))
                                .foregroundStyle(picked ? Theme.navy : Color(hex: 0xF1F7FF))
                                .lineLimit(1).fixedSize()
                        }
                        if !collapsed { Spacer(minLength: 0) }
                    }
                    .padding(.horizontal, collapsed ? 0 : 12)
                    .frame(maxWidth: .infinity, alignment: collapsed ? .center : .leading)
                    .frame(height: 45)
                    .background(picked ? Color.white : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .shadow(color: picked ? Color(hex: 0x001D44).opacity(0.15) : .clear, radius: 4, y: 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.rawValue)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 133)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.rail(dark: dark))
        .overlay(alignment: .topLeading) {
            if Theme.drawFakeLights {
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: 0xFF5F69)); Circle().fill(Theme.gold); Circle().fill(Color(hex: 0x31CD65))
                }
                .frame(width: 52, height: 12).padding(.leading, 18).padding(.top, 20)
            }
        }
    }
}

// MARK: - Small pieces

/// Tab heading in caps with letter spacing, plus an optional count badge.
struct PageTitle: View {
    let text: String
    var count: Int? = nil
    var body: some View {
        HStack(spacing: 11) {
            Text(text).font(Theme.font(20, .bold)).tracking(1.2).foregroundStyle(Theme.ink)
            if let count {
                Text("\(count)").font(Theme.font(13, .semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 9).frame(height: 23)
                    .background(Theme.tint).clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text).font(Theme.font(11, .semibold)).foregroundStyle(Theme.muted).tracking(1.1).textCase(.uppercase)
    }
}

struct Caption: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(Theme.font(12)).foregroundStyle(Theme.inkSoft).fixedSize(horizontal: false, vertical: true)
    }
}

/// A card holding one section: caps title, then its controls.
struct SectionCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(text: title)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// A row of choices; the picked one is solid blue.
struct ChoiceRow<T: Hashable>: View {
    let options: [T]
    let title: (T) -> String
    let selected: T
    let pick: (T) -> Void
    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { o in
                let on = o == selected
                Button { pick(o) } label: {
                    Text(title(o))
                        .font(Theme.font(12, .medium))
                        .foregroundStyle(on ? Color.white : Theme.ink)
                        .padding(.horizontal, 12).frame(minHeight: 30)
                        .background(on ? Theme.buttonFill : Theme.field)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(on ? Color.clear : Theme.fieldEdge, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A labeled pop-up list (camera, microphone).
struct DevicePicker: View {
    let label: String
    let choices: [DeviceChoice]
    let selected: String
    let pick: (String) -> Void
    var body: some View {
        HStack {
            Text(label).font(Theme.font(13)).foregroundStyle(Theme.ink).frame(width: 90, alignment: .leading)
            Picker("", selection: Binding(get: { selected }, set: { pick($0) })) {
                ForEach(choices) { c in Text(c.name).tag(c.id) }
            }
            .labelsHidden()
            .frame(width: 320, alignment: .leading)
            Spacer()
        }
    }
}

/// Picture tile shell shared by screens and windows: tinted ground, blue ring when picked.
private struct TileFrame<Content: View>: View {
    let picked: Bool
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(6)
            .frame(width: 180, alignment: .leading)
            .background(picked ? Theme.tint : Theme.wash)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(picked ? Theme.focus : Theme.cardEdge, lineWidth: picked ? 2 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
    }
}

// MARK: - Record

struct RecordTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(text: "RECORD")

                SectionCard(title: "Screen") {
                    HStack(spacing: 12) {
                        ForEach(model.displays) { d in
                            Button { model.displayID = d.id } label: {
                                TileFrame(picked: d.id == model.displayID) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        ZStack {
                                            Theme.field
                                            if let t = d.thumb {
                                                Image(nsImage: t).resizable().scaledToFill()
                                            } else {
                                                Image(systemName: "display").font(.system(size: 22)).foregroundStyle(Theme.icon)
                                            }
                                        }
                                        .frame(width: 168, height: 94)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                        Text(d.name).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                                        Text(d.detail).font(Theme.font(10)).foregroundStyle(Theme.inkSoft).lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                SectionCard(title: "What to show") {
                    ChoiceRow(options: CaptureMode.allCases, title: { $0.title }, selected: model.mode) { model.mode = $0 }
                    switch model.mode {
                    case .whole:
                        Caption("Everything on the screen picked above.")
                    case .window:
                        HStack {
                            Caption("The video shows just that window, on whichever screen it is. It follows if you move or resize it.")
                            Spacer()
                            Button("Refresh list") { model.refreshWindows() }.buttonStyle(QuietButtonStyle())
                        }
                        if model.windows.isEmpty {
                            Caption("No windows found yet. Open the one you want, then press Refresh list.")
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 180, maximum: 200), spacing: 12, alignment: .top)],
                                  alignment: .leading, spacing: 12) {
                            ForEach(model.windows) { w in WindowTile(model: model, w: w) }
                        }
                        .onDisappear { model.hover(nil) }
                    case .area:
                        HStack(spacing: 12) {
                            Button(Prefs.area(for: model.displayID) == nil ? "Draw area" : "Redraw area") { model.onDrawArea() }
                                .buttonStyle(QuietButtonStyle())
                            Caption(model.areaText)
                        }
                    }
                }

                SectionCard(title: "Bubble") {
                    HStack(spacing: 20) {
                        ChoiceRow(options: BubbleShape.allCases, title: { $0.title }, selected: model.shape) { model.shape = $0 }
                        ChoiceRow(options: BubbleSize.allCases, title: { $0.title }, selected: model.size) { model.size = $0 }
                    }
                    DevicePicker(label: "Camera", choices: model.cameras, selected: model.cameraID) { model.cameraID = $0 }
                    DevicePicker(label: "Microphone", choices: model.mics, selected: model.micID) { model.micID = $0 }
                }

                HStack(spacing: 14) {
                    Button { model.onRecord() } label: {
                        HStack(spacing: 9) {
                            Circle().fill(Theme.stop).frame(width: 12, height: 12)
                            Text("Record").font(Theme.font(16, .semibold))
                        }
                        .padding(.horizontal, 18).frame(minHeight: 44)
                    }
                    .buttonStyle(BrandButtonStyle())
                    Caption("Or press \(AppModel.shortcutText) from anywhere. Same button, same settings.")
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
    }
}

/// One window as a picture tile: still, app icon and name, title. Hover outlines the real window.
struct WindowTile: View {
    @ObservedObject var model: AppModel
    let w: WindowChoice

    var body: some View {
        let picked = model.windowID == w.id
        Button { model.windowID = w.id } label: {
            TileFrame(picked: picked) {
                VStack(alignment: .leading, spacing: 5) {
                    ZStack {
                        Theme.field
                        if let t = w.thumb {
                            Image(nsImage: t).resizable().scaledToFit()
                        } else {
                            Image(systemName: "macwindow").font(.system(size: 22)).foregroundStyle(Theme.icon)
                        }
                    }
                    .frame(width: 168, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    HStack(spacing: 5) {
                        if let icon = w.icon { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
                        Text(w.appName).font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    }
                    Text(w.windowTitle).font(Theme.font(10)).foregroundStyle(Theme.inkSoft).lineLimit(1).truncationMode(.tail)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { inside in model.hover(inside ? w : nil) }
        .onDisappear { model.hover(nil) }
    }
}

// MARK: - Recordings

struct RecordingsTab: View {
    @ObservedObject var model: AppModel
    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy  h:mm a"
        return f
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(text: "RECORDINGS", count: model.recordings.count)
                if model.recordings.isEmpty {
                    Caption("No recordings yet. Your first one will show up here.")
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(model.recordings.enumerated()), id: \.element.id) { i, r in
                            if i > 0 { Hairline() }
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.name).font(Theme.font(14, .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                                        Text(Self.dateFormat.string(from: r.date)).font(Theme.font(11)).foregroundStyle(Theme.muted)
                                    }
                                    Spacer()
                                    Text(r.length ?? "").font(Theme.font(12)).foregroundStyle(Theme.inkSoft).frame(width: 50, alignment: .trailing)
                                    Button("Open") { model.open(r) }.buttonStyle(QuietButtonStyle())
                                    Button("Show in Finder") { model.reveal(r) }.buttonStyle(QuietButtonStyle())
                                }
                                LinkLine(model: model, row: r)
                            }
                            .padding(.horizontal, 18).padding(.vertical, 12)
                        }
                    }
                    .card()
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
    }
}

/// The share-link half of a recording row.
struct LinkLine: View {
    @ObservedObject var model: AppModel
    let row: RecordingRow

    var body: some View {
        let file = row.url.lastPathComponent
        let entry = model.links[file]
        VStack(alignment: .leading, spacing: 6) {
            if let work = model.linkWork[file] {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(work).font(Theme.font(12)).foregroundStyle(Theme.ink)
                }
            } else if let e = entry, e.uploaded, let url = e.url {
                HStack(spacing: 10) {
                    Text("For \(e.name)").font(Theme.font(12, .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(url).font(Theme.font(12)).foregroundStyle(Theme.accent).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Spacer()
                    Button(model.copiedFile == file ? "Copied" : "Copy") { model.copyLink(file) }.buttonStyle(QuietButtonStyle())
                    Button("Open") { model.openLink(url) }.buttonStyle(QuietButtonStyle())
                    Button("Take down link") { model.confirmTakeDown.insert(file) }.buttonStyle(QuietButtonStyle())
                }
                if model.confirmTakeDown.contains(file) {
                    HStack(spacing: 10) {
                        Text("Take this link down? Anyone with it will see a blank page. The video stays on your Mac.")
                            .font(Theme.font(12)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Take it down") { model.takeDown(row) }.buttonStyle(BrandButtonStyle(fill: Theme.stop, label: .white))
                        Button("Keep it") { model.confirmTakeDown.remove(file) }.buttonStyle(QuietButtonStyle())
                    }
                } else {
                    Text(model.watchedText(for: e)).font(Theme.font(11)).foregroundStyle(Theme.muted)
                }
            } else if let e = entry {
                HStack(spacing: 10) {
                    Text("For \(e.name) · Upload failed").font(Theme.font(12)).foregroundStyle(Theme.ink)
                    Button("Retry") { model.retry(row) }.buttonStyle(QuietButtonStyle())
                    Spacer()
                }
                if let err = model.linkError[file] { Text(err).font(Theme.font(11)).foregroundStyle(Theme.muted) }
            } else if model.hasKey {
                HStack(spacing: 10) {
                    Button("Get link") { model.getLink(row) }.buttonStyle(QuietButtonStyle())
                    Text("Makes a page you can send to the person this video is for.").font(Theme.font(11)).foregroundStyle(Theme.muted)
                    Spacer()
                }
                if let err = model.linkError[file] { Text(err).font(Theme.font(11)).foregroundStyle(Theme.muted) }
            }
        }
    }
}

// MARK: - Settings

struct SettingsTab: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(text: "SETTINGS")
                SectionCard(title: "Startup") {
                    Toggle("Start Demo Better at login", isOn: Binding(get: { model.loginOn }, set: { model.setLogin($0) }))
                        .toggleStyle(BrandToggleStyle())
                    Caption("It starts quietly, with no window, so the shortcut is ready.")
                }
                SectionCard(title: "Shortcut") {
                    Text(AppModel.shortcutText).font(Theme.font(15, .semibold)).foregroundStyle(Theme.accent)
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Theme.tint).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Caption("Starts the 3-2-1 and records with the settings from the Record tab. Press it again to stop and save.")
                }
                SectionCard(title: "Save folder") {
                    Text(Coordinator.recordingsFolder.path).font(Theme.font(12)).foregroundStyle(Theme.ink).textSelection(.enabled)
                    Button("Open folder") { model.openFolder() }.buttonStyle(QuietButtonStyle())
                }
                SectionCard(title: "Sharing links") {
                    if ShareAPI.key() != nil {
                        Caption("On. After each recording you can get a link to a page with the video on it. Your server: \(ShareAPI.base)")
                    } else {
                        Caption("Off. Recording works without it. To share links you need your own sharing server; the README explains how to set one up. Then put its address in a file named demo-server and your key in a file named demo-key, in the settings folder, and reopen the app.")
                    }
                    Button("Open settings folder") { model.openSettingsFolder() }.buttonStyle(QuietButtonStyle())
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
    }
}
