import AppKit
import Darwin
import Foundation

@main
@MainActor
final class SmartLidAppDelegate: NSObject, NSApplicationDelegate {
    private var diagnostics: DiagnosticsRecorder!
    private var settingsStore: UserDefaultsSettingsStore!
    private var sensor: IOHIDLidAngleSensor!
    private var displayController: CoreGraphicsDisplayController!
    private var safetyCoordinator: DisplaySafetyCoordinator!
    private var automationController: AutomationController!
    private var microphoneProvider: CoreAudioMicrophoneStatusProvider!
    private var workspaceObserver: NSWorkspaceEventObserver!
    private var appState: AppState!
    private var menuBarController: MenuBarController!
    private var settingsWindowController: SettingsWindowController!
    private var signalSources: [DispatchSourceSignal] = []

    static func main() {
        let app = NSApplication.shared
        let delegate = SmartLidAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        diagnostics = DiagnosticsRecorder()
        settingsStore = UserDefaultsSettingsStore()
        sensor = IOHIDLidAngleSensor(diagnostics: diagnostics)
        displayController = CoreGraphicsDisplayController(diagnostics: diagnostics)
        safetyCoordinator = DisplaySafetyCoordinator(
            displayController: displayController,
            diagnostics: diagnostics
        )
        automationController = AutomationController(
            sensor: sensor,
            safetyCoordinator: safetyCoordinator,
            settingsStore: settingsStore,
            diagnostics: diagnostics
        )
        microphoneProvider = CoreAudioMicrophoneStatusProvider(diagnostics: diagnostics)
        workspaceObserver = NSWorkspaceEventObserver()

        appState = AppState(
            sensor: sensor,
            safetyCoordinator: safetyCoordinator,
            automationController: automationController,
            microphoneProvider: microphoneProvider,
            diagnostics: diagnostics
        )

        settingsWindowController = SettingsWindowController(appState: appState)
        menuBarController = MenuBarController(
            appState: appState,
            onOpenSettings: { [weak self] in
                self?.settingsWindowController.show()
            },
            onQuit: { [weak self] in
                self?.performSafeQuit()
            }
        )

        appState.onStateDidChange = { [weak self] in
            self?.menuBarController.refreshMenuState()
        }

        workspaceObserver.onWillSleep = { [weak self] in
            self?.automationController.handleSleep()
        }
        workspaceObserver.onDidWake = { [weak self] in
            self?.automationController.handleWake()
        }

        safetyCoordinator.startObserving()
        microphoneProvider.startObserving()
        workspaceObserver.startObserving()
        installTerminationSignalHandlers()

        SmartLidLog.lifecycle.info(
            "SmartLid launched on \(DiagnosticsRecorder.currentMacModelIdentifier(), privacy: .public) (\(DiagnosticsRecorder.currentOSVersionString(), privacy: .public))."
        )

        if CommandLine.arguments.contains("--open-settings") {
            settingsWindowController.show()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        workspaceObserver?.stopObserving()
        _ = appState?.prepareForTermination()
    }

    private func performSafeQuit() {
        workspaceObserver.stopObserving()
        let restored = appState.prepareForTermination()
        if !restored {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could Not Restore Built-In Display"
            alert.informativeText = "SmartLid could not verify that the built-in display was restored before quitting. Open System Settings → Displays or reconnect your external display if needed."
            alert.addButton(withTitle: "Quit Anyway")
            alert.addButton(withTitle: "Cancel")
            NSApp.activate(ignoringOtherApps: true)
            let response = alert.runModal()
            if response == .alertSecondButtonReturn {
                workspaceObserver.startObserving()
                safetyCoordinator.startObserving()
                microphoneProvider.startObserving()
                return
            }
        }
        NSApp.terminate(nil)
    }

    private func installTerminationSignalHandlers() {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                Task { @MainActor [weak self] in
                    self?.workspaceObserver?.stopObserving()
                    _ = self?.appState?.prepareForTermination()
                    NSApp.terminate(nil)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
