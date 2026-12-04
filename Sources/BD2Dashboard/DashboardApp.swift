import AppKit
import BD2Account
import SwiftUI

@main
enum DashboardApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = DashboardAppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class DashboardAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = DashboardModel()
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "关于 BD2 Dashboard", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "退出 BD2 Dashboard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = menu.addItem(withTitle: "BD2 Dashboard", action: nil, keyEquivalent: "")
        appItem.submenu = application
        NSApp.mainMenu = menu

        let view = NSHostingView(rootView: DashboardRootView(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 900, height: 600)
        window.title = "BD2 Dashboard"
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window

        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            events.addObserver(self, selector: #selector(runningApplicationChanged(_:)), name: name, object: nil)
        }

        show()
        model.reloadSession()
    }

    @objc private func runningApplicationChanged(_ event: Notification) {
        if let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == GamePreferenceBridge.gameBundleId {
            model.updateGameStatus()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.reloadSession()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        show()
        model.reloadSession()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    private func show() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
