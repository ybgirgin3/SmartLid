import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let appState: AppState
    private var window: NSWindow?
    private var didCloseViaSave = false

    init(appState: AppState) {
        self.appState = appState
        super.init()
    }

    func show() {
        if let existing = window {
            appState.openSettingsSession()
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        didCloseViaSave = false
        appState.openSettingsSession()

        let rootView = SettingsView(appState: appState) { [weak self] in
            self?.didCloseViaSave = true
            self?.window?.close()
        }

        let hostingController = NSHostingController(rootView: rootView)
        let width: CGFloat = 460
        let height: CGFloat = max(480, hostingController.view.fittingSize.height)

        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "SmartLid"
        newWindow.isReleasedWhenClosed = false
        newWindow.level = .normal
        newWindow.contentViewController = hostingController
        newWindow.setContentSize(NSSize(width: width, height: height))
        newWindow.center()
        newWindow.delegate = self

        self.window = newWindow
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        if !didCloseViaSave {
            appState.closeSettingsWithoutSaving()
        }
        didCloseViaSave = false
    }
}
