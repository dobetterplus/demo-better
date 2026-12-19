import AppKit

if CommandLine.arguments.contains("--selftest") {
    if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
        MainActor.assumeIsolated { Snapshot.render(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])) }
        exit(0)
    }
    exit(SelfTest.run())
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.regular)   // Dock app with a window (no menu bar icon)
app.run()
