import CoreGraphics
import Foundation
import Testing
@testable import SmartLidCore

@Suite("SmartLid State Machine, Safety, Settings & Hardware Tests")
@MainActor
struct SmartLidTests {

    // MARK: - Test Harness

    struct Harness {
        let clock: MockClock
        let sensor: MockLidAngleSensor
        let display: MockDisplayController
        let safety: DisplaySafetyCoordinator
        let settings: InMemorySettingsStore
        let mic: MockMicrophoneStatusProvider
        let automation: AutomationController
        let appState: AppState

        @MainActor
        init(
            sensorCapability: LidSensorCapability = .available,
            initialAngle: Double? = 60.0,
            hasExternalDisplay: Bool = true,
            builtinActive: Bool = true,
            savedCutoff: Int = 30,
            automationEnabled: Bool = false,
            privateSymbolsAvailable: Bool = true,
            micStatus: MicrophoneAvailability = .available,
            debounce: TimeInterval = 0.30,
            externalStabilization: TimeInterval = 0.50
        ) {
            let clock = MockClock()
            let initialReading = initialAngle.map { LidAngleReading(angle: $0, timestamp: clock.current) }
            let sensor = MockLidAngleSensor(capability: sensorCapability, initialReading: initialReading)
            let display = MockDisplayController(
                builtinDisplayID: 1,
                isBuiltinActive: builtinActive,
                usableExternalDisplayIDs: hasExternalDisplay ? [3] : []
            )
            display.arePrivateSymbolsAvailable = privateSymbolsAvailable
            let safety = DisplaySafetyCoordinator(displayController: display)
            let settings = InMemorySettingsStore(isAutomationEnabled: automationEnabled, cutoffAngle: savedCutoff)
            let mic = MockMicrophoneStatusProvider(status: micStatus)
            let diagnostics = DiagnosticsRecorder()

            let automation = AutomationController(
                sensor: sensor,
                safetyCoordinator: safety,
                settingsStore: settings,
                diagnostics: diagnostics,
                debounceInterval: debounce,
                externalStabilizationInterval: externalStabilization,
                now: { clock.current }
            )
            let appState = AppState(
                sensor: sensor,
                safetyCoordinator: safety,
                automationController: automation,
                microphoneProvider: mic,
                diagnostics: diagnostics
            )

            self.clock = clock
            self.sensor = sensor
            self.display = display
            self.safety = safety
            self.settings = settings
            self.mic = mic
            self.automation = automation
            self.appState = appState
        }

        @MainActor
        func emitStableAngle(_ angle: Double, holdSeconds: TimeInterval = 0.35) {
            sensor.emit(angle: angle, at: clock.current)
            clock.advance(by: holdSeconds)
            sensor.emit(angle: angle, at: clock.current)
        }
    }

    // 1. Automation disabled
    @Test("1. Automation disabled never disables built-in display")
    func automationDisabled() {
        let h = Harness(initialAngle: 20, hasExternalDisplay: true, automationEnabled: false)
        h.emitStableAngle(15)
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.automation.phase == .disabled)
    }

    // 2. Automation enabled
    @Test("2. Automation enabled monitors and acts on lid angle")
    func automationEnabled() {
        let h = Harness(initialAngle: 60, hasExternalDisplay: true, automationEnabled: false)
        h.automation.enable()
        #expect(h.automation.isEnabled == true)
        #expect(h.automation.phase == .monitoring)
        #expect(h.sensor.pollingMode == .background)
    }

    // 3. External monitor absent
    @Test("3. External monitor absent keeps built-in display active")
    func externalMonitorAbsent() {
        let h = Harness(initialAngle: 20, hasExternalDisplay: false, automationEnabled: true)
        h.emitStableAngle(15)
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.automation.phase == .suspendedNoExternalDisplay)
    }

    // 4. External monitor present + 5. Lid above cutoff
    @Test("4 & 5. External monitor present with lid above cutoff keeps built-in active")
    func externalPresentLidAboveCutoff() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(31)
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.automation.phase == .monitoring)
    }

    // 6. Lid below cutoff
    @Test("6. Lid below cutoff disables built-in display after debounce")
    func lidBelowCutoff() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(25)
        #expect(h.display.disableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)
        #expect(h.safety.ownsBuiltinDisable == true)
        #expect(h.automation.phase == .builtinDisabledByApp)
    }

    // 7. Lid exactly at cutoff
    @Test("7. Lid exactly at cutoff disables built-in display")
    func lidExactlyAtCutoff() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(30)
        #expect(h.display.disableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)
    }

    // 8. Reopening hysteresis
    @Test("8. Reopening hysteresis prevents toggling between cutoff and cutoff + 5°")
    func reopeningHysteresis() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(25)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)

        // Move to 32° and 34° (within 5° hysteresis band): must remain disabled
        h.emitStableAngle(32)
        h.emitStableAngle(34)
        #expect(h.display.enableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)

        // Move to 35° (cutoff + 5°): must re-enable after debounce
        h.emitStableAngle(35)
        #expect(h.display.enableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.safety.ownsBuiltinDisable == false)
    }

    // 9. Rapid angle fluctuations
    @Test("9. Rapid angle fluctuations across threshold do not trigger display reconfiguration")
    func rapidAngleFluctuations() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true, debounce: 0.30)
        h.sensor.emit(angle: 28, at: h.clock.current)
        h.clock.advance(by: 0.10)
        h.sensor.emit(angle: 33, at: h.clock.current)
        h.clock.advance(by: 0.10)
        h.sensor.emit(angle: 27, at: h.clock.current)
        h.clock.advance(by: 0.10)
        h.sensor.emit(angle: 34, at: h.clock.current)
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
    }

    // 10. External monitor disconnected while built-in display is disabled
    @Test("10. Disconnecting last external monitor immediately restores built-in display")
    func externalMonitorDisconnectedWhileDisabled() async {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.safety.startObserving()
        h.emitStableAngle(20)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)
        #expect(h.safety.ownsBuiltinDisable == true)

        // Simulate external monitor disconnect callback
        let disconnectedSnapshot = DisplaySnapshot(
            builtinDisplayID: 1,
            isBuiltinActive: false,
            isBuiltinOnline: false,
            usableExternalDisplayIDs: []
        )
        h.display.simulateDisplayChange(disconnectedSnapshot)
        await Task.yield()

        #expect(h.display.enableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.safety.ownsBuiltinDisable == false)
        #expect(h.automation.phase == .suspendedNoExternalDisplay)
    }

    // 11. Sensor failure while built-in display is disabled
    @Test("11. Persistent sensor failures restore built-in display")
    func sensorFailureWhileDisabled() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(20)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)

        h.sensor.emitFailure()
        h.sensor.emitFailure()
        #expect(h.display.enableCalls == 0)

        // 3rd consecutive failure triggers safety restoration
        h.sensor.emitFailure()
        #expect(h.display.enableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.safety.ownsBuiltinDisable == false)
    }

    // 12. Unsupported lid-angle hardware
    @Test("12. Unsupported hardware prevents enabling automation and keeps built-in active")
    func unsupportedHardware() {
        let h = Harness(
            sensorCapability: .unavailable(reason: "This Mac does not expose a supported lid-angle sensor."),
            initialAngle: nil,
            hasExternalDisplay: true,
            automationEnabled: false
        )
        h.automation.enable()
        #expect(h.automation.isEnabled == false)
        #expect(h.display.disableCalls == 0)
        #expect(h.appState.physicalAngle == nil)
        #expect(h.appState.isHardwareSupported == false)
        if case .unsupportedHardware = h.automation.phase {
            // expected
        } else {
            Issue.record("Expected unsupportedHardware phase, got \(h.automation.phase)")
        }
    }

    // 13. Invalid sensor readings
    @Test("13. Invalid sensor readings (NaN, negative, >180°, fully closed <=2°) never disable display")
    func invalidAndClosedSensorReadings() {
        let h = Harness(initialAngle: 60, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(-5)
        h.emitStableAngle(Double.nan)
        h.emitStableAngle(250)
        h.emitStableAngle(0)
        h.emitStableAngle(1.5)
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
    }

    // 14. Concurrent display reconfiguration events
    @Test("14. Concurrent display reconfiguration events are handled safely without duplicate disables")
    func concurrentDisplayReconfigurationEvents() {
        let h = Harness(initialAngle: 20, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.emitStableAngle(20)
        #expect(h.display.disableCalls == 1)

        // Fire multiple display snapshot updates while already disabled
        let current = h.display.currentSnapshot()
        h.automation.handleDisplaySnapshotChange(current)
        h.automation.handleDisplaySnapshotChange(current)
        h.emitStableAngle(18)
        #expect(h.display.disableCalls == 1)
    }

    // 15. Sleep and wake
    @Test("15. Sleep suspends polling and wake rediscovers and re-evaluates safely")
    func sleepAndWake() {
        let h = Harness(initialAngle: 60, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        #expect(h.sensor.pollingMode == .background)

        h.automation.handleSleep()
        #expect(h.sensor.pollingMode == .stopped)
        #expect(h.automation.phase == .suspendedForSleep)

        // External display disconnected during sleep while built-in was disabled?
        h.automation.handleWake()
        #expect(h.sensor.refreshCount >= 1)
        #expect(h.sensor.pollingMode == .background)
        #expect(h.automation.phase == .monitoring)
    }

    // 16. Application termination restoration
    @Test("16. Application termination restores built-in display and stops observers")
    func applicationTerminationRestoration() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.safety.startObserving()
        h.mic.startObserving()
        h.emitStableAngle(20)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)

        let restored = h.appState.prepareForTermination()
        #expect(restored == true)
        #expect(h.display.enableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.display.isObserving == false)
        #expect(h.mic.isObserving == false)
        #expect(h.sensor.pollingMode == .stopped)
    }

    // 17. Display configuration failure
    @Test("17. Display configuration failure keeps state consistent and reports error")
    func displayConfigurationFailure() {
        let h = Harness(initialAngle: 45, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.display.nextDisableError = .configurationFailed(code: 1000)

        h.emitStableAngle(20)
        #expect(h.display.disableCalls == 1)
        #expect(h.safety.ownsBuiltinDisable == false)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.automation.lastErrorMessage != nil)
        if case .error = h.automation.phase {
            // expected
        } else {
            Issue.record("Expected error phase on configuration failure")
        }
    }

    // 18. Repeated Enable and Disable commands
    @Test("18. Repeated Enable and Disable commands are idempotent and safe")
    func repeatedEnableDisableCommands() {
        let h = Harness(initialAngle: 20, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: false)
        h.automation.enable()
        h.automation.enable()
        h.emitStableAngle(20)
        #expect(h.display.disableCalls == 1)

        h.automation.disable()
        #expect(h.display.enableCalls == 1)
        h.automation.disable()
        #expect(h.display.enableCalls == 1)
        #expect(h.automation.isEnabled == false)
    }

    // 19, 20, 21. Saving threshold, closing without saving, reopening with persisted threshold
    @Test("19, 20 & 21. Settings persistence: save, cancel without saving, and reopen")
    func settingsPersistenceAndDraftIsolation() {
        let suiteName = "com.yuyuapps.SmartLid.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserDefaultsSettingsStore(defaults: defaults)
        #expect(store.cutoffAngle == 30)
        #expect(store.isAutomationEnabled == false)

        let clock = MockClock()
        let sensor = MockLidAngleSensor(initialReading: LidAngleReading(angle: 45, timestamp: clock.current))
        let display = MockDisplayController()
        let safety = DisplaySafetyCoordinator(displayController: display)
        let mic = MockMicrophoneStatusProvider()
        let automation = AutomationController(
            sensor: sensor,
            safetyCoordinator: safety,
            settingsStore: store,
            now: { clock.current }
        )
        let appState = AppState(
            sensor: sensor,
            safetyCoordinator: safety,
            automationController: automation,
            microphoneProvider: mic,
            diagnostics: DiagnosticsRecorder()
        )

        // Open Settings, change slider to 55, close WITHOUT saving
        appState.openSettingsSession()
        appState.draftCutoffAngle = 55
        appState.closeSettingsWithoutSaving()
        #expect(appState.savedCutoffAngle == 30)
        #expect(store.cutoffAngle == 30)
        #expect(appState.draftCutoffAngle == 30)

        // Open Settings, change slider to 42, SAVE
        appState.openSettingsSession()
        appState.draftCutoffAngle = 42
        #expect(appState.saveSettings() == true)
        #expect(appState.savedCutoffAngle == 42)
        #expect(store.cutoffAngle == 42)

        // Reopen Settings: persisted value is loaded
        appState.openSettingsSession()
        #expect(appState.draftCutoffAngle == 42)
    }

    // 22 & 23. Microphone availability reporting & unknown microphone hardware state
    @Test("22 & 23. Microphone availability and unknown state reporting")
    func microphoneAvailabilityAndUnknownState() {
        let h = Harness(micStatus: .available)
        #expect(h.appState.microphoneStatus == .available)
        #expect(h.appState.microphoneStatus.label == "Available")

        h.mic.setStatus(.unknown, detail: "CoreAudio could not confirm hardware mute state.")
        #expect(h.appState.microphoneStatus == .unknown)
        #expect(h.appState.microphoneStatus.label == "Unknown")

        h.mic.setStatus(.disconnected, detail: "No built-in microphone detected.")
        #expect(h.appState.microphoneStatus == .disconnected)
        #expect(h.appState.microphoneStatus.label == "Disconnected")
    }

    // 24. Preventing the last usable display from being disabled
    @Test("24. Safety coordinator refuses to disable the last usable display")
    func preventDisablingLastUsableDisplay() {
        let h = Harness(hasExternalDisplay: false)
        let result = h.safety.disableBuiltinIfSafe()
        #expect(result == .failure(.noUsableExternalDisplay))
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
    }

    // 25. Display ownership and restoration
    @Test("25. SmartLid does not modify or restore a built-in display disabled by another app")
    func displayOwnershipTracking() {
        let h = Harness(initialAngle: 20, hasExternalDisplay: true, builtinActive: false, automationEnabled: true)
        // Built-in was already disabled before SmartLid acted
        h.emitStableAngle(20)
        #expect(h.safety.ownsBuiltinDisable == false)
        #expect(h.display.disableCalls == 0)

        // Disabling SmartLid must NOT restore a display it doesn't own
        h.automation.disable()
        #expect(h.display.enableCalls == 0)
    }

    // 26. Slider preview not applying unsaved display configuration
    @Test("26. Moving slider preview does not persist or trigger display reconfiguration")
    func sliderPreviewDoesNotApplyUnsavedConfig() {
        let h = Harness(initialAngle: 40, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true)
        h.appState.openSettingsSession()

        // Drag slider to 60° (above current physical 40°): must NOT disable until Save is clicked
        h.appState.draftCutoffAngle = 60
        h.clock.advance(by: 1.0)
        h.sensor.emit(angle: 40, at: h.clock.current)
        #expect(h.display.disableCalls == 0)
        #expect(h.appState.savedCutoffAngle == 30)
        #expect(h.appState.unsavedDisplayPrediction == "Will disable at the selected angle.")
    }

    // 27. Ghost lid remaining independent from the slider
    @Test("27. Physical angle (ghost lid) remains independent from threshold slider")
    func ghostLidIndependentFromSlider() {
        let h = Harness(initialAngle: 27, hasExternalDisplay: true, savedCutoff: 30)
        h.appState.openSettingsSession()
        #expect(h.appState.physicalAngle == 27)

        h.appState.draftCutoffAngle = 75
        #expect(h.appState.physicalAngle == 27)
        #expect(h.appState.isAlignedWithPhysicalAngle == false)

        h.appState.draftCutoffAngle = 27
        #expect(h.appState.isAlignedWithPhysicalAngle == true)
    }

    // 28. Missing private API symbols
    @Test("28. Missing private display API symbols fail safely without disabling display")
    func missingPrivateAPISymbols() {
        let h = Harness(
            initialAngle: 20,
            hasExternalDisplay: true,
            savedCutoff: 30,
            automationEnabled: true,
            privateSymbolsAvailable: false
        )
        h.emitStableAngle(20)
        #expect(h.display.disableCalls == 0)
        #expect(h.display.currentSnapshot().isBuiltinActive == true)
        #expect(h.safety.ownsBuiltinDisable == false)
        if case .error(let msg) = h.automation.phase {
            #expect(msg.contains("symbols"))
        } else {
            Issue.record("Expected error phase when private symbols are missing")
        }
    }

    // 29. Regression: stationary lid after saving a higher cutoff completes debounce on background poll
    @Test("29. Stationary lid after saving threshold completes debounce without reopening Settings")
    func stationaryLidAfterSaveCompletesDebounce() {
        let h = Harness(initialAngle: 41, hasExternalDisplay: true, savedCutoff: 30, automationEnabled: true, debounce: 0.30)
        h.appState.openSettingsSession()
        h.appState.draftCutoffAngle = 50
        #expect(h.appState.saveSettings() == true)
        #expect(h.sensor.pollingMode == .background)
        #expect(h.display.disableCalls == 0)

        // Background poll delivers the same stationary angle (41°) 400ms later
        h.clock.advance(by: 0.40)
        h.sensor.emit(angle: 41, at: h.clock.current)
        #expect(h.display.disableCalls == 1)
        #expect(h.display.currentSnapshot().isBuiltinActive == false)
    }
}
