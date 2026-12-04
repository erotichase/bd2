import AppKit
import BD2Account
import SwiftUI

@main
enum Launcher {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = LauncherModel()
    var window: NSWindow?
    private var pendingURL: URL?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let application = NSMenu()
        application.addItem(withTitle: "关于 BD2 Launcher", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "退出 BD2 Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = menu.addItem(withTitle: "BD2 Launcher", action: nil, keyEquivalent: "")
        appItem.submenu = application
        NSApp.mainMenu = menu

        let view = NSHostingView(rootView: LauncherView(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 280),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "BD2 Launcher"
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        model.presentationWindow = window

        let events = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            events.addObserver(self, selector: #selector(runningApplicationChanged(_:)), name: name, object: nil)
        }
        show()
        if let pendingURL {
            model.openLink(pendingURL)
            self.pendingURL = nil
        } else {
            model.refresh()
        }
    }

    @objc private func runningApplicationChanged(_ event: Notification) {
        if let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == GamePreferenceBridge.gameBundleId {
            model.updateRunning()
            model.refreshAccountState()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshLocal()
        model.refreshAccountState()
    }

    private func show() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if window == nil { pendingURL = url; return }
        show()
        model.openLink(url)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.workingOnGame else { return .terminateNow }
        Task {
            await model.cancelAndWait()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
