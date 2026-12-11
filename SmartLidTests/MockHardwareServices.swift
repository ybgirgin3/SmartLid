import CoreGraphics
import Foundation
@testable import SmartLidCore

final class MockClock: @unchecked Sendable {
    var current: Date
    init(start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.current = start
    }
    func advance(by seconds: TimeInterval) {
        current = current.addingTimeInterval(seconds)
    }
}

@MainActor
final class MockLidAngleSensor: LidAngleSensorProviding {
    var capability: LidSensorCapability
    var currentReading: LidAngleReading?
    var onReading: ((LidAngleReading) -> Void)?
    var onReadFailure: (() -> Void)?

    private(set) var pollingMode: SensorPollingMode = .stopped
    private(set) var refreshCount = 0

    init(
        capability: LidSensorCapability = .available,
        initialReading: LidAngleReading? = nil
    ) {
        self.capability = capability
        self.currentReading = initialReading
    }

    func refreshCapability() -> LidSensorCapability {
        refreshCount += 1
        return capability
    }

    func setPollingMode(_ mode: SensorPollingMode) {
        pollingMode = mode
    }

    func readAngleOnce() -> LidAngleReading? {
        guard capability.isAvailable else { return nil }
        return currentReading
    }

    func emit(angle: Double, at timestamp: Date) {
        let reading = LidAngleReading(angle: angle, timestamp: timestamp)
        currentReading = reading
        onReading?(reading)
    }

    func emitFailure() {
        onReadFailure?()
    }
}

final class MockDisplayController: DisplayControlling, @unchecked Sendable {
    private let lock = NSLock()

    var arePrivateSymbolsAvailable: Bool = true
    var lastUsedScope: DisplayConfigurationScope?
    var nextDisableError: DisplayControlError?
    var nextEnableError: DisplayControlError?
    var scopeToReturn: DisplayConfigurationScope = .appOnly

    var snapshot: DisplaySnapshot
    private(set) var disableCalls: Int = 0
    private(set) var enableCalls: Int = 0
    private(set) var isObserving: Bool = false
    private var handler: (@Sendable (DisplaySnapshot) -> Void)?

    init(
        builtinDisplayID: CGDirectDisplayID? = 1,
        isBuiltinActive: Bool = true,
        usableExternalDisplayIDs: [CGDirectDisplayID] = [3],
        hasMirroring: Bool = false
    ) {
        self.snapshot = DisplaySnapshot(
            builtinDisplayID: builtinDisplayID,
            isBuiltinActive: isBuiltinActive,
            isBuiltinOnline: builtinDisplayID != nil,
            usableExternalDisplayIDs: usableExternalDisplayIDs,
            hasMirroring: hasMirroring
        )
    }

    func currentSnapshot() -> DisplaySnapshot {
        lock.lock()
        defer { lock.unlock() }
        return snapshot
    }

    func setBuiltinDisplayEnabled(
        _ enabled: Bool,
        displayIDHint: CGDirectDisplayID?
    ) -> Result<DisplayOperationResult, DisplayControlError> {
        lock.lock()
        defer { lock.unlock() }

        guard arePrivateSymbolsAvailable else {
            return .failure(.missingPrivateSymbols)
        }

        guard let builtinID = snapshot.builtinDisplayID ?? displayIDHint else {
            return .failure(.builtinDisplayNotFound)
        }

        if enabled {
            enableCalls += 1
            if let error = nextEnableError {
                return .failure(error)
            }
            snapshot = DisplaySnapshot(
                builtinDisplayID: builtinID,
                isBuiltinActive: true,
                isBuiltinOnline: true,
                usableExternalDisplayIDs: snapshot.usableExternalDisplayIDs,
                hasMirroring: snapshot.hasMirroring
            )
            lastUsedScope = scopeToReturn
            return .success(DisplayOperationResult(scopeUsed: scopeToReturn, displayID: builtinID))
        } else {
            disableCalls += 1
            if snapshot.usableExternalDisplayIDs.isEmpty {
                return .failure(.noUsableExternalDisplay)
            }
            if let error = nextDisableError {
                return .failure(error)
            }
            snapshot = DisplaySnapshot(
                builtinDisplayID: builtinID,
                isBuiltinActive: false,
                isBuiltinOnline: false,
                usableExternalDisplayIDs: snapshot.usableExternalDisplayIDs,
                hasMirroring: snapshot.hasMirroring
            )
            lastUsedScope = scopeToReturn
            return .success(DisplayOperationResult(scopeUsed: scopeToReturn, displayID: builtinID))
        }
    }

    func startObservingReconfigurations(_ handler: @escaping @Sendable (DisplaySnapshot) -> Void) {
        lock.lock()
        self.handler = handler
        self.isObserving = true
        lock.unlock()
    }

    func stopObservingReconfigurations() {
        lock.lock()
        self.handler = nil
        self.isObserving = false
        lock.unlock()
    }

    func simulateDisplayChange(_ newSnapshot: DisplaySnapshot) {
        lock.lock()
        self.snapshot = newSnapshot
        let callback = handler
        lock.unlock()
        callback?(newSnapshot)
    }
}

@MainActor
final class MockMicrophoneStatusProvider: MicrophoneStatusProviding {
    var currentStatus: MicrophoneAvailability
    var statusDetail: String
    var onStatusChange: ((MicrophoneAvailability, String) -> Void)?
    private(set) var isObserving = false

    init(status: MicrophoneAvailability = .available, detail: String = "Mock microphone available.") {
        self.currentStatus = status
        self.statusDetail = detail
    }

    func startObserving() {
        isObserving = true
    }

    func stopObserving() {
        isObserving = false
    }

    func refresh() -> MicrophoneAvailability {
        currentStatus
    }

    func setStatus(_ status: MicrophoneAvailability, detail: String) {
        currentStatus = status
        statusDetail = detail
        onStatusChange?(status, detail)
    }
}

final class InMemorySettingsStore: SettingsStoring {
    var isAutomationEnabled: Bool
    var cutoffAngle: Int

    init(isAutomationEnabled: Bool = false, cutoffAngle: Int = UserDefaultsSettingsStore.defaultCutoffAngle) {
        self.isAutomationEnabled = isAutomationEnabled
        self.cutoffAngle = cutoffAngle
    }
}
