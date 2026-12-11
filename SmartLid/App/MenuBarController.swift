import AppKit
import Foundation

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let appState: AppState
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void

    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private let enableItem: NSMenuItem
    private let disableItem: NSMenuItem
    private let settingsItem: NSMenuItem
    private let quitItem: NSMenuItem

    init(
        appState: AppState,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.appState = appState
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit

        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.enableItem = NSMenuItem(title: "Enable", action: #selector(handleEnable), keyEquivalent: "")
        self.disableItem = NSMenuItem(title: "Disable", action: #selector(handleDisable), keyEquivalent: "")
        self.settingsItem = NSMenuItem(title: "Settings…", action: #selector(handleSettings), keyEquivalent: ",")
        self.quitItem = NSMenuItem(title: "Quit SmartLid", action: #selector(handleQuit), keyEquivalent: "q")

        super.init()

        configureStatusItem()
        configureMenu()
        refreshMenuState()
    }

    func refreshMenuState() {
        let supported = appState.isHardwareSupported
        enableItem.isEnabled = supported
        enableItem.state = appState.isAutomationEnabled ? .on : .off
        disableItem.state = appState.isAutomationEnabled ? .off : .on
        updateStatusIcon()
    }

    private func configureStatusItem() {
        updateStatusIcon()
        statusItem.menu = menu
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let symbolName = appState.ownsBuiltinDisable ? "laptopcomputer.slash" : "laptopcomputer"
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "SmartLid")
        image?.isTemplate = true
        button.image = image
        button.toolTip = appState.isAutomationEnabled
            ? "SmartLid (Enabled — \(appState.savedCutoffAngle)°)"
            : "SmartLid (Disabled)"
    }

    private func configureMenu() {
        menu.autoenablesItems = false
        menu.delegate = self

        enableItem.target = self
        disableItem.target = self
        settingsItem.target = self
        quitItem.target = self

        menu.addItem(enableItem)
        menu.addItem(disableItem)
        menu.addItem(.separator())
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        menu.addItem(quitItem)
    }

    func menuWillOpen(_ menu: NSMenu) {
        appState.syncFromControllers()
        refreshMenuState()
    }

    @objc private func handleEnable() {
        appState.enableAutomation()
        refreshMenuState()
    }

    @objc private func handleDisable() {
        appState.disableAutomation()
        refreshMenuState()
    }

    @objc private func handleSettings() {
        onOpenSettings()
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
