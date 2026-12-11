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
        updateToolTip()
    }

    private func configureStatusItem() {
        if let button = statusItem.button {
            button.image = Self.makeMenuBarIcon()
            button.imagePosition = .imageOnly
        }
        updateToolTip()
        statusItem.menu = menu
    }

    private func updateToolTip() {
        statusItem.button?.toolTip = appState.isAutomationEnabled
            ? "SmartLid (Enabled — \(appState.savedCutoffAngle)°)"
            : "SmartLid (Disabled)"
    }

    /// Static minimalist vector menu bar icon (18×18 pt, template image for automatic light/dark mode).
    private static func makeMenuBarIcon() -> NSImage {
        let iconSize = NSSize(width: 18, height: 18)
        let image = NSImage(size: iconSize, flipped: true) { rect in
            let scale = min(rect.width, rect.height) / 64.0
            let yOffset: CGFloat = 3.0 // Optically center y=10..46 inside 0..64

            func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: x * scale, y: (y + yOffset) * scale)
            }

            let baseY = round((46.0 + yOffset) * scale * 2.0) / 2.0
            let hinge = pt(12, 44)
            let solidTip = pt(49, 25) // ~27°
            let ghostTip = pt(30, 10) // ~62°

            // 1. Dashed ghost lid (~62°)
            let ghostPath = NSBezierPath()
            ghostPath.move(to: hinge)
            ghostPath.line(to: ghostTip)
            ghostPath.lineWidth = 1.2
            ghostPath.lineCapStyle = .round
            ghostPath.lineJoinStyle = .round
            let dashPattern: [CGFloat] = [1.4, 1.8]
            ghostPath.setLineDash(dashPattern, count: dashPattern.count, phase: 0)
            NSColor.black.withAlphaComponent(0.45).setStroke()
            ghostPath.stroke()

            // 2. Solid base + solid lid (~27°)
            let solidPath = NSBezierPath()
            solidPath.move(to: NSPoint(x: 8.0 * scale, y: baseY))
            solidPath.line(to: NSPoint(x: 56.0 * scale, y: baseY))
            solidPath.move(to: hinge)
            solidPath.line(to: solidTip)
            solidPath.lineWidth = 1.45
            solidPath.lineCapStyle = .round
            solidPath.lineJoinStyle = .round
            NSColor.black.setStroke()
            solidPath.stroke()

            // 3. Circular hinge connecting both lids to the base
            let hingeRadius: CGFloat = 1.15
            let hingeRect = NSRect(
                x: hinge.x - hingeRadius,
                y: hinge.y - hingeRadius,
                width: hingeRadius * 2.0,
                height: hingeRadius * 2.0
            )
            NSColor.black.setFill()
            NSBezierPath(ovalIn: hingeRect).fill()

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SmartLid"
        return image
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
