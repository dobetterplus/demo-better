import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var coordinator: Coordinator!
    private var mainWindow: MainWindow!
    private var model: AppModel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            Theme.registerFonts()
            model = AppModel()
            coordinator = Coordinator(model: model)
            mainWindow = MainWindow(model: model)
            model.hideWindow = { [unowned self] in mainWindow.hide() }
            model.showWindowAgain = { [unowned self] in mainWindow.show() }
            buildMenu()
            enableLoginOnce()
            // Started by macOS at login (or by the LaunchAgent): stay quiet, no window.
            // Opened by hand from Spotlight or the Dock: show the window.
            if !launchedInBackground() { mainWindow.show() }
        }
    }

    /// Clicking the Dock icon (or opening the app again) shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if !coordinator.isRecording { mainWindow.show() }
        }
        return true
    }

    /// Closing the window keeps Demo Better running so Control+Option+R still works.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Command-Q during a take: finish saving the video first, then quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let c: Coordinator = coordinator
        return MainActor.assumeIsolated {
            if c.isRecording {
                c.onSaved = { NSApp.reply(toApplicationShouldTerminate: true) }
                c.stopOrCancelForQuit()
                return .terminateLater
            }
            return .terminateNow
        }
    }

    /// Right-click the Dock icon: Copy last link.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        MainActor.assumeIsolated {
            let menu = NSMenu()
            let last = model.lastLink
            let item = NSMenuItem(title: last.map { "Copy last link (\($0.name))" } ?? "Copy last link",
                                  action: last == nil ? nil : #selector(copyLastLink), keyEquivalent: "")
            item.target = self
            menu.addItem(item)
            return menu
        }
    }

    @objc private func copyLastLink() {
        MainActor.assumeIsolated {
            if let l = model.lastLink { model.copyToClipboard(l.url) }
        }
    }

    private func launchedInBackground() -> Bool {
        if CommandLine.arguments.contains("--background") { return true }
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }

    /// Start at login is switched on once (it was always on in v1). If you turn it off it stays off.
    @MainActor private func enableLoginOnce() {
        guard !Prefs.didAutoEnableLogin else { return }
        LoginItem.set(true)
        Prefs.didAutoEnableLogin = true
    }

    // MARK: Menu (the menu bar while the app is in front; no menu bar icon)

    @MainActor private func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Hide Demo Better", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Demo Better", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)
        NSApp.windowsMenu = windowMenu
        NSApp.mainMenu = main
    }
}
