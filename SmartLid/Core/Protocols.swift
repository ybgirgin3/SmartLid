import CoreGraphics
import Foundation

// MARK: - Lid Angle Sensor

public struct LidAngleReading: Sendable, Equatable {
    public let angle: Double
    public let timestamp: Date

    public init(angle: Double, timestamp: Date = Date()) {
        self.angle = angle
        self.timestamp = timestamp
    }

    public var isValid: Bool {
        angle.isFinite && angle >= 0.0 && angle <= 180.0
    }
}

public enum LidSensorCapability: Sendable, Equatable {
    case available
    case vendorSpecificOnly
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var summaryMessage: String {
        switch self {
        case .available:
            return "Lid angle sensor available."
        case .vendorSpecificOnly:
            return "This Mac exposes a vendor-specific lid sensor interface that cannot be read safely."
        case .unavailable(let reason):
            return reason
        }
    }
}

public enum SensorPollingMode: Sendable, Equatable {
    case stopped
    case background   // Moderate cadence (~2.5 Hz)
    case interactive  // Smooth live preview (~20 Hz)

    public var interval: TimeInterval? {
        switch self {
        case .stopped: return nil
        case .background: return 0.4
        case .interactive: return 0.05
        }
    }
}

@MainActor
public protocol LidAngleSensorProviding: AnyObject {
    var capability: LidSensorCapability { get }
    var currentReading: LidAngleReading? { get }
    var onReading: ((LidAngleReading) -> Void)? { get set }
    var onReadFailure: (() -> Void)? { get set }

    func refreshCapability() -> LidSensorCapability
    func setPollingMode(_ mode: SensorPollingMode)
    func readAngleOnce() -> LidAngleReading?
}

// MARK: - Display Control

public enum DisplayConfigurationScope: String, Sendable, Equatable {
    case appOnly = "forAppOnly"
    case session = "forSession"
}

public enum BuiltinDisplayStatus: Sendable, Equatable {
    case active
    case disabled
    case unavailable

    public var label: String {
        switch self {
        case .active: return "Active"
        case .disabled: return "Disabled"
        case .unavailable: return "Unavailable"
        }
    }
}

public struct DisplaySnapshot: Sendable, Equatable {
    public let builtinDisplayID: CGDirectDisplayID?
    public let isBuiltinActive: Bool
    public let isBuiltinOnline: Bool
    public let usableExternalDisplayIDs: [CGDirectDisplayID]
    public let hasMirroring: Bool
    public let allDisplaysAsleep: Bool

    public init(
        builtinDisplayID: CGDirectDisplayID?,
        isBuiltinActive: Bool,
        isBuiltinOnline: Bool,
        usableExternalDisplayIDs: [CGDirectDisplayID],
        hasMirroring: Bool = false,
        allDisplaysAsleep: Bool = false
    ) {
        self.builtinDisplayID = builtinDisplayID
        self.isBuiltinActive = isBuiltinActive
        self.isBuiltinOnline = isBuiltinOnline
        self.usableExternalDisplayIDs = usableExternalDisplayIDs
        self.hasMirroring = hasMirroring
        self.allDisplaysAsleep = allDisplaysAsleep
    }

    public var hasUsableExternalDisplay: Bool {
        !usableExternalDisplayIDs.isEmpty
    }

    public var builtinStatus: BuiltinDisplayStatus {
        guard builtinDisplayID != nil else { return .unavailable }
        return isBuiltinActive ? .active : .disabled
    }
}

public enum DisplayControlError: Error, Sendable, Equatable, LocalizedError {
    case missingPrivateSymbols
    case builtinDisplayNotFound
    case noUsableExternalDisplay
    case mirroredDisplayConfiguration
    case configurationFailed(code: Int32)
    case verificationFailed
    case operationInProgress

    public var errorDescription: String? {
        switch self {
        case .missingPrivateSymbols:
            return "Required macOS display configuration symbols are unavailable on this system."
        case .builtinDisplayNotFound:
            return "No built-in display was detected."
        case .noUsableExternalDisplay:
            return "No usable external display is active."
        case .mirroredDisplayConfiguration:
            return "Display mirroring is active; refusing to disable the built-in display."
        case .configurationFailed(let code):
            return "macOS display configuration failed (CGError \(code))."
        case .verificationFailed:
            return "Display configuration completed, but the expected display state could not be verified."
        case .operationInProgress:
            return "A display reconfiguration operation is already in progress."
        }
    }
}

public struct DisplayOperationResult: Sendable, Equatable {
    public let scopeUsed: DisplayConfigurationScope
    public let displayID: CGDirectDisplayID

    public init(scopeUsed: DisplayConfigurationScope, displayID: CGDirectDisplayID) {
        self.scopeUsed = scopeUsed
        self.displayID = displayID
    }
}

public protocol DisplayControlling: AnyObject, Sendable {
    var arePrivateSymbolsAvailable: Bool { get }
    var lastUsedScope: DisplayConfigurationScope? { get }

    func currentSnapshot() -> DisplaySnapshot
    func setBuiltinDisplayEnabled(_ enabled: Bool, displayIDHint: CGDirectDisplayID?) -> Result<DisplayOperationResult, DisplayControlError>
    func startObservingReconfigurations(_ handler: @escaping @Sendable (DisplaySnapshot) -> Void)
    func stopObservingReconfigurations()
}

// MARK: - Microphone Availability

public enum MicrophoneAvailability: Sendable, Equatable {
    case available
    case unavailable
    case disconnected
    case unknown

    public var label: String {
        switch self {
        case .available: return "Available"
        case .unavailable: return "Unavailable"
        case .disconnected: return "Disconnected"
        case .unknown: return "Unknown"
        }
    }
}

@MainActor
public protocol MicrophoneStatusProviding: AnyObject {
    var currentStatus: MicrophoneAvailability { get }
    var statusDetail: String { get }
    var onStatusChange: ((MicrophoneAvailability, String) -> Void)? { get set }

    func startObserving()
    func stopObserving()
    func refresh() -> MicrophoneAvailability
}

// MARK: - Persistence

public protocol SettingsStoring: AnyObject {
    var isAutomationEnabled: Bool { get set }
    var cutoffAngle: Int { get set }
}

// MARK: - Workspace Events

@MainActor
public protocol WorkspaceEventObserving: AnyObject {
    var onWillSleep: (() -> Void)? { get set }
    var onDidWake: (() -> Void)? { get set }

    func startObserving()
    func stopObserving()
}
