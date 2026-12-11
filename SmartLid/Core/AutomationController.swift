import Foundation

public enum AutomationPhase: Sendable, Equatable {
    case disabled
    case unsupportedHardware(String)
    case monitoring
    case pendingDisable(since: Date)
    case builtinDisabledByApp
    case pendingRestore(since: Date)
    case suspendedNoExternalDisplay
    case suspendedForSleep
    case error(String)
}

@MainActor
public final class AutomationController {
    nonisolated public static let defaultHysteresisDegrees: Double = 5.0
    nonisolated public static let defaultDebounceInterval: TimeInterval = 0.30
    nonisolated public static let defaultExternalStabilizationInterval: TimeInterval = 0.50
    nonisolated public static let defaultMaxReadingAge: TimeInterval = 5.0
    nonisolated public static let minOpenLidAngleDegrees: Double = 2.0
    nonisolated public static let maxConsecutiveSensorFailures: Int = 3

    private let sensor: LidAngleSensorProviding
    private let safetyCoordinator: DisplaySafetyCoordinator
    private let settingsStore: SettingsStoring
    private let diagnostics: DiagnosticsRecorder
    private let now: () -> Date

    public let hysteresisDegrees: Double
    public let debounceInterval: TimeInterval
    public let externalStabilizationInterval: TimeInterval
    public let maxReadingAge: TimeInterval

    public private(set) var phase: AutomationPhase = .disabled {
        didSet {
            if phase != oldValue {
                onPhaseChanged?(phase)
            }
        }
    }

    public private(set) var isEnabled: Bool = false
    public private(set) var savedCutoffAngle: Int
    public private(set) var latestReading: LidAngleReading?
    public private(set) var lastErrorMessage: String?

    public var onPhaseChanged: ((AutomationPhase) -> Void)?
    public var onStateUpdated: (() -> Void)?

    private var consecutiveSensorFailures: Int = 0
    private var isSettingsVisible: Bool = false
    private var isSystemAsleep: Bool = false
    private var externalConnectedAt: Date?
    private var hadUsableExternalDisplay: Bool = false

    public init(
        sensor: LidAngleSensorProviding,
        safetyCoordinator: DisplaySafetyCoordinator,
        settingsStore: SettingsStoring,
        diagnostics: DiagnosticsRecorder = DiagnosticsRecorder(),
        hysteresisDegrees: Double = AutomationController.defaultHysteresisDegrees,
        debounceInterval: TimeInterval = AutomationController.defaultDebounceInterval,
        externalStabilizationInterval: TimeInterval = AutomationController.defaultExternalStabilizationInterval,
        maxReadingAge: TimeInterval = AutomationController.defaultMaxReadingAge,
        now: @escaping () -> Date = Date.init
    ) {
        self.sensor = sensor
        self.safetyCoordinator = safetyCoordinator
        self.settingsStore = settingsStore
        self.diagnostics = diagnostics
        self.hysteresisDegrees = hysteresisDegrees
        self.debounceInterval = debounceInterval
        self.externalStabilizationInterval = externalStabilizationInterval
        self.maxReadingAge = maxReadingAge
        self.now = now

        self.savedCutoffAngle = UserDefaultsSettingsStore.validatedCutoffAngle(settingsStore.cutoffAngle)
        self.latestReading = sensor.currentReading
        self.hadUsableExternalDisplay = safetyCoordinator.lastSnapshot.hasUsableExternalDisplay

        wireCallbacks()

        if !sensor.capability.isAvailable {
            phase = .unsupportedHardware(sensor.capability.summaryMessage)
            isEnabled = false
        } else if settingsStore.isAutomationEnabled {
            enable()
        } else {
            phase = .disabled
            updatePollingMode()
        }
    }

    // MARK: - Public Controls

    public var isHardwareSupported: Bool {
        sensor.capability.isAvailable
    }

    public var reopenThresholdDegrees: Double {
        Double(savedCutoffAngle) + hysteresisDegrees
    }

    public func enable() {
        let cap = sensor.capability
        guard cap.isAvailable else {
            isEnabled = false
            settingsStore.isAutomationEnabled = false
            phase = .unsupportedHardware(cap.summaryMessage)
            lastErrorMessage = cap.summaryMessage
            updatePollingMode()
            onStateUpdated?()
            return
        }

        if isEnabled {
            evaluate(at: now())
            onStateUpdated?()
            return
        }

        isEnabled = true
        settingsStore.isAutomationEnabled = true
        lastErrorMessage = nil
        consecutiveSensorFailures = 0

        SmartLidLog.automation.info("Automation enabled (cutoff=\(self.savedCutoffAngle)°).")
        diagnostics.record(category: "automation", message: "Automation enabled (cutoff=\(savedCutoffAngle)°).")

        updatePollingMode()
        if let fresh = sensor.readAngleOnce() {
            latestReading = fresh
        }
        evaluate(at: now())
        onStateUpdated?()
    }

    public func disable() {
        let wasEnabled = isEnabled
        isEnabled = false
        settingsStore.isAutomationEnabled = false
        lastErrorMessage = nil
        consecutiveSensorFailures = 0

        let restored = safetyCoordinator.restoreIfOwned(reason: "automation disabled by user")
        if !restored {
            lastErrorMessage = "Failed to restore built-in display when disabling SmartLid."
            phase = .error(lastErrorMessage!)
        } else if !sensor.capability.isAvailable {
            phase = .unsupportedHardware(sensor.capability.summaryMessage)
        } else {
            phase = .disabled
        }

        if wasEnabled {
            SmartLidLog.automation.info("Automation disabled.")
            diagnostics.record(category: "automation", message: "Automation disabled.")
        }

        updatePollingMode()
        onStateUpdated?()
    }

    public func updateSavedThreshold(_ newCutoff: Int) {
        let validated = UserDefaultsSettingsStore.validatedCutoffAngle(newCutoff)
        savedCutoffAngle = validated
        settingsStore.cutoffAngle = validated
        SmartLidLog.automation.info("Saved cutoff angle updated to \(validated)°.")
        diagnostics.record(category: "automation", message: "Saved cutoff angle updated to \(validated)°.")

        // Reset any pending debounce timer so the new threshold is evaluated cleanly.
        if case .pendingDisable = phase {
            phase = .monitoring
        } else if case .pendingRestore = phase {
            phase = safetyCoordinator.ownsBuiltinDisable ? .builtinDisabledByApp : .monitoring
        }

        evaluate(at: now())
        onStateUpdated?()
    }

    public func setSettingsVisible(_ visible: Bool) {
        guard isSettingsVisible != visible else { return }
        isSettingsVisible = visible
        updatePollingMode()
    }

    public func handleSleep() {
        isSystemAsleep = true
        sensor.setPollingMode(.stopped)
        if isEnabled {
            phase = .suspendedForSleep
        }
        SmartLidLog.lifecycle.info("System entering sleep; suspended sensor polling.")
        diagnostics.record(category: "lifecycle", message: "System entering sleep; suspended sensor polling.")
        onStateUpdated?()
    }

    public func handleWake() {
        isSystemAsleep = false
        let cap = sensor.refreshCapability()
        let snapshot = safetyCoordinator.refreshSnapshot()
        hadUsableExternalDisplay = snapshot.hasUsableExternalDisplay
        externalConnectedAt = nil
        consecutiveSensorFailures = 0

        SmartLidLog.lifecycle.info("System woke; rediscovered displays and sensor (available=\(cap.isAvailable)).")
        diagnostics.record(category: "lifecycle", message: "System woke; sensor available=\(cap.isAvailable).")

        if !cap.isAvailable {
            _ = safetyCoordinator.restoreIfOwned(reason: "sensor unavailable after wake")
            isEnabled = false
            phase = .unsupportedHardware(cap.summaryMessage)
            updatePollingMode()
            onStateUpdated?()
            return
        }

        if !snapshot.hasUsableExternalDisplay {
            _ = safetyCoordinator.restoreIfOwned(reason: "no usable external display after wake")
        }

        updatePollingMode()
        if let fresh = sensor.readAngleOnce() {
            latestReading = fresh
        }
        evaluate(at: now())
        onStateUpdated?()
    }

    /// Stops monitoring, unregisters observers, and restores built-in display if owned.
    /// Returns `true` if restoration succeeded (or was unnecessary), `false` otherwise.
    @discardableResult
    public func handleTermination() -> Bool {
        isEnabled = false
        sensor.setPollingMode(.stopped)
        safetyCoordinator.stopObserving()
        let restored = safetyCoordinator.restoreIfOwned(reason: "application terminating")
        if !restored {
            lastErrorMessage = "Failed to restore built-in display on quit."
            SmartLidLog.lifecycle.error("Failed to restore built-in display during termination.")
        }
        phase = .disabled
        onStateUpdated?()
        return restored
    }

    // MARK: - Event Handling (internal / testable)

    public func handleAngleReading(_ reading: LidAngleReading) {
        guard reading.isValid else {
            handleSensorFailure()
            return
        }
        consecutiveSensorFailures = 0
        latestReading = reading
        evaluate(at: reading.timestamp)
        onStateUpdated?()
    }

    public func handleSensorFailure() {
        consecutiveSensorFailures += 1
        SmartLidLog.sensor.warning("Lid angle sensor read failure #\(self.consecutiveSensorFailures).")

        if consecutiveSensorFailures >= Self.maxConsecutiveSensorFailures {
            let restored = safetyCoordinator.restoreIfOwned(reason: "persistent sensor read failure")
            let msg = restored
                ? "Lid angle sensor read failed repeatedly; kept built-in display active."
                : "Lid angle sensor failed and built-in display restoration failed."
            lastErrorMessage = msg
            if isEnabled {
                phase = .error(msg)
            }
            diagnostics.record(category: "sensor", message: msg)
        }
        onStateUpdated?()
    }

    public func handleDisplaySnapshotChange(_ snapshot: DisplaySnapshot) {
        let timestamp = now()
        if !snapshot.hasUsableExternalDisplay {
            hadUsableExternalDisplay = false
            externalConnectedAt = nil
            // SafetyCoordinator already restores immediately; ensure state machine reflects it.
            if safetyCoordinator.ownsBuiltinDisable {
                _ = safetyCoordinator.restoreIfOwned(reason: "last usable external display disconnected")
            }
            if isEnabled && !isSystemAsleep {
                phase = .suspendedNoExternalDisplay
            }
            onStateUpdated?()
            return
        }

        if !hadUsableExternalDisplay && snapshot.hasUsableExternalDisplay {
            hadUsableExternalDisplay = true
            externalConnectedAt = timestamp
            SmartLidLog.display.info("External display connected; waiting for stabilization.")
            diagnostics.record(category: "display", message: "External display connected; waiting for stabilization.")
        }

        evaluate(at: timestamp)
        onStateUpdated?()
    }

    // MARK: - Core State Machine Evaluation

    public func evaluate(at timestamp: Date) {
        guard !isSystemAsleep else {
            if isEnabled { phase = .suspendedForSleep }
            return
        }

        guard sensor.capability.isAvailable else {
            _ = safetyCoordinator.restoreIfOwned(reason: "sensor unavailable")
            isEnabled = false
            phase = .unsupportedHardware(sensor.capability.summaryMessage)
            return
        }

        guard isEnabled else {
            if safetyCoordinator.ownsBuiltinDisable {
                _ = safetyCoordinator.restoreIfOwned(reason: "automation disabled")
            }
            if case .error = phase {
                // Keep explicit error if restoration failed during disable.
            } else {
                phase = .disabled
            }
            return
        }

        let snapshot = safetyCoordinator.refreshSnapshot()

        // Safety gate 1: Must have a valid built-in display and a usable external display.
        guard snapshot.builtinDisplayID != nil else {
            phase = .error("No built-in display identified.")
            return
        }

        guard snapshot.hasUsableExternalDisplay else {
            _ = safetyCoordinator.restoreIfOwned(reason: "no usable external display")
            phase = .suspendedNoExternalDisplay
            return
        }

        guard !snapshot.hasMirroring else {
            _ = safetyCoordinator.restoreIfOwned(reason: "display mirroring detected")
            phase = .monitoring
            return
        }

        guard !safetyCoordinator.isOperationInProgress, !safetyCoordinator.isRestorationPending else {
            return
        }

        // Wait for newly connected external display to stabilize before disabling.
        if let connectedAt = externalConnectedAt {
            if timestamp.timeIntervalSince(connectedAt) < externalStabilizationInterval {
                phase = .monitoring
                return
            } else {
                externalConnectedAt = nil
            }
        }

        // Safety gate 2: Must have a recent, valid sensor reading.
        guard let reading = latestReading,
              reading.isValid,
              timestamp.timeIntervalSince(reading.timestamp) <= maxReadingAge
        else {
            if safetyCoordinator.ownsBuiltinDisable {
                _ = safetyCoordinator.restoreIfOwned(reason: "stale or missing sensor reading")
            }
            phase = .monitoring
            return
        }

        let angle = reading.angle
        let cutoff = Double(savedCutoffAngle)
        let reopenThreshold = cutoff + hysteresisDegrees

        // If SmartLid currently owns a disabled built-in display:
        if safetyCoordinator.ownsBuiltinDisable {
            if angle >= reopenThreshold {
                switch phase {
                case .pendingRestore(let since):
                    if timestamp.timeIntervalSince(since) >= debounceInterval {
                        let restored = safetyCoordinator.restoreIfOwned(
                            reason: "lid opened to \(Int(angle.rounded()))° (≥ \(Int(reopenThreshold))°)"
                        )
                        if restored {
                            lastErrorMessage = nil
                            phase = .monitoring
                        } else {
                            let msg = "Failed to restore built-in display after lid reopened."
                            lastErrorMessage = msg
                            phase = .error(msg)
                        }
                    }
                default:
                    if debounceInterval <= 0 {
                        let restored = safetyCoordinator.restoreIfOwned(
                            reason: "lid opened to \(Int(angle.rounded()))° (≥ \(Int(reopenThreshold))°)"
                        )
                        phase = restored ? .monitoring : .error("Failed to restore built-in display.")
                    } else {
                        phase = .pendingRestore(since: timestamp)
                    }
                }
            } else {
                // Still below reopen threshold (inside hysteresis band or below cutoff).
                phase = .builtinDisabledByApp
            }
            return
        }

        // Built-in display is NOT currently disabled by SmartLid.
        // Do not disable if lid is reported as fully closed (<= 2°).
        let shouldDisable = angle <= cutoff && angle > Self.minOpenLidAngleDegrees

        if shouldDisable {
            guard safetyCoordinator.arePrivateSymbolsAvailable else {
                let msg = DisplayControlError.missingPrivateSymbols.localizedDescription
                lastErrorMessage = msg
                phase = .error(msg)
                return
            }

            switch phase {
            case .pendingDisable(let since):
                if timestamp.timeIntervalSince(since) >= debounceInterval {
                    attemptDisable(atAngle: angle)
                }
            default:
                if debounceInterval <= 0 {
                    attemptDisable(atAngle: angle)
                } else {
                    phase = .pendingDisable(since: timestamp)
                }
            }
        } else {
            phase = .monitoring
        }
    }

    // MARK: - Private Helpers

    private func attemptDisable(atAngle angle: Double) {
        let result = safetyCoordinator.disableBuiltinIfSafe()
        switch result {
        case .success:
            lastErrorMessage = nil
            phase = safetyCoordinator.ownsBuiltinDisable ? .builtinDisabledByApp : .monitoring
        case .failure(let error):
            lastErrorMessage = error.localizedDescription
            phase = .error(error.localizedDescription)
        }
    }

    private func wireCallbacks() {
        sensor.onReading = { [weak self] reading in
            self?.handleAngleReading(reading)
        }
        sensor.onReadFailure = { [weak self] in
            self?.handleSensorFailure()
        }
        safetyCoordinator.onDisplaySnapshotChanged = { [weak self] snapshot in
            self?.handleDisplaySnapshotChange(snapshot)
        }
    }

    private func updatePollingMode() {
        if isSystemAsleep || !sensor.capability.isAvailable {
            sensor.setPollingMode(.stopped)
        } else if isSettingsVisible {
            sensor.setPollingMode(.interactive)
        } else if isEnabled {
            sensor.setPollingMode(.background)
        } else {
            sensor.setPollingMode(.stopped)
        }
    }
}
