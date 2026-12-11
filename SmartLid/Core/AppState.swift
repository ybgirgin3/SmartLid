import Foundation
import Observation

@MainActor
@Observable
public final class AppState {
    public private(set) var isAutomationEnabled: Bool = false
    public private(set) var savedCutoffAngle: Int = UserDefaultsSettingsStore.defaultCutoffAngle
    public var draftCutoffAngle: Double = Double(UserDefaultsSettingsStore.defaultCutoffAngle)

    public private(set) var physicalAngle: Double?
    public private(set) var sensorCapability: LidSensorCapability = .unavailable(reason: "Checking sensor…")
    public private(set) var builtinDisplayStatus: BuiltinDisplayStatus = .unavailable
    public private(set) var hasUsableExternalDisplay: Bool = false
    public private(set) var ownsBuiltinDisable: Bool = false
    public private(set) var microphoneStatus: MicrophoneAvailability = .unknown
    public private(set) var microphoneDetail: String = ""
    public private(set) var automationPhase: AutomationPhase = .disabled
    public private(set) var lastErrorMessage: String?
    public private(set) var lastConfigurationScope: DisplayConfigurationScope?

    @ObservationIgnored public let automationController: AutomationController
    @ObservationIgnored public let safetyCoordinator: DisplaySafetyCoordinator
    @ObservationIgnored public let sensor: LidAngleSensorProviding
    @ObservationIgnored public let microphoneProvider: MicrophoneStatusProviding
    @ObservationIgnored public let diagnostics: DiagnosticsRecorder

    @ObservationIgnored public var onStateDidChange: (() -> Void)?

    public init(
        sensor: LidAngleSensorProviding,
        safetyCoordinator: DisplaySafetyCoordinator,
        automationController: AutomationController,
        microphoneProvider: MicrophoneStatusProviding,
        diagnostics: DiagnosticsRecorder
    ) {
        self.sensor = sensor
        self.safetyCoordinator = safetyCoordinator
        self.automationController = automationController
        self.microphoneProvider = microphoneProvider
        self.diagnostics = diagnostics

        syncFromControllers()
        self.draftCutoffAngle = Double(savedCutoffAngle)

        automationController.onStateUpdated = { [weak self] in
            self?.syncFromControllers()
        }
        microphoneProvider.onStatusChange = { [weak self] status, detail in
            self?.microphoneStatus = status
            self?.microphoneDetail = detail
            self?.onStateDidChange?()
        }
    }

    // MARK: - Computed Properties for Settings UI

    public var isHardwareSupported: Bool {
        sensorCapability.isAvailable
    }

    public var isAlignedWithPhysicalAngle: Bool {
        guard let physicalAngle else { return false }
        return abs(draftCutoffAngle - physicalAngle) <= 1.0
    }

    public var isDraftValid: Bool {
        let rounded = Int(draftCutoffAngle.rounded())
        return (UserDefaultsSettingsStore.minCutoffAngle...UserDefaultsSettingsStore.maxCutoffAngle).contains(rounded)
    }

    public var hasUnsavedChanges: Bool {
        Int(draftCutoffAngle.rounded()) != savedCutoffAngle
    }

    /// Clearly labeled prediction for the unsaved draft angle, never replacing actual display state.
    public var unsavedDisplayPrediction: String? {
        guard hasUnsavedChanges, isHardwareSupported, let physicalAngle else { return nil }
        guard hasUsableExternalDisplay else {
            return "External display required to disable built-in display."
        }
        let draft = draftCutoffAngle.rounded()
        if physicalAngle <= draft && physicalAngle > AutomationController.minOpenLidAngleDegrees {
            return "Will disable at the selected angle."
        } else {
            return "Will remain active at the selected angle."
        }
    }

    // MARK: - Actions

    public func enableAutomation() {
        automationController.enable()
        syncFromControllers()
    }

    public func disableAutomation() {
        automationController.disable()
        syncFromControllers()
    }

    public func openSettingsSession() {
        draftCutoffAngle = Double(savedCutoffAngle)
        _ = microphoneProvider.refresh()
        _ = safetyCoordinator.refreshSnapshot()
        automationController.setSettingsVisible(true)
        syncFromControllers()
    }

    public func closeSettingsWithoutSaving() {
        draftCutoffAngle = Double(savedCutoffAngle)
        automationController.setSettingsVisible(false)
        syncFromControllers()
    }

    @discardableResult
    public func saveSettings() -> Bool {
        guard isDraftValid else { return false }
        let newCutoff = Int(draftCutoffAngle.rounded())
        automationController.updateSavedThreshold(newCutoff)
        automationController.setSettingsVisible(false)
        syncFromControllers()
        return true
    }

    @discardableResult
    public func prepareForTermination() -> Bool {
        microphoneProvider.stopObserving()
        return automationController.handleTermination()
    }

    public func syncFromControllers() {
        let newEnabled = automationController.isEnabled
        if isAutomationEnabled != newEnabled { isAutomationEnabled = newEnabled }

        let newCutoff = automationController.savedCutoffAngle
        if savedCutoffAngle != newCutoff { savedCutoffAngle = newCutoff }

        let newAngle = automationController.latestReading?.angle
        if physicalAngle == nil && newAngle != nil {
            physicalAngle = newAngle
        } else if physicalAngle != nil && newAngle == nil {
            physicalAngle = nil
        } else if let oldA = physicalAngle, let newA = newAngle, abs(oldA - newA) >= 0.2 {
            physicalAngle = newA
        }

        let newCap = sensor.capability
        if sensorCapability != newCap { sensorCapability = newCap }

        let snapshot = safetyCoordinator.lastSnapshot
        let newDisplayStatus = snapshot.builtinStatus
        if builtinDisplayStatus != newDisplayStatus { builtinDisplayStatus = newDisplayStatus }
        if hasUsableExternalDisplay != snapshot.hasUsableExternalDisplay {
            hasUsableExternalDisplay = snapshot.hasUsableExternalDisplay
        }
        if ownsBuiltinDisable != safetyCoordinator.ownsBuiltinDisable {
            ownsBuiltinDisable = safetyCoordinator.ownsBuiltinDisable
        }
        if lastConfigurationScope != safetyCoordinator.lastScopeUsed {
            lastConfigurationScope = safetyCoordinator.lastScopeUsed
        }
        if microphoneStatus != microphoneProvider.currentStatus {
            microphoneStatus = microphoneProvider.currentStatus
        }
        if microphoneDetail != microphoneProvider.statusDetail {
            microphoneDetail = microphoneProvider.statusDetail
        }
        if automationPhase != automationController.phase {
            automationPhase = automationController.phase
        }
        if lastErrorMessage != automationController.lastErrorMessage {
            lastErrorMessage = automationController.lastErrorMessage
        }
        onStateDidChange?()
    }
}
