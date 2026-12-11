import CoreGraphics
import Foundation

/// Owns display-disabling safety invariants, ownership tracking, and fail-safe restoration.
@MainActor
public final class DisplaySafetyCoordinator {
    private let displayController: DisplayControlling
    private let diagnostics: DiagnosticsRecorder

    public private(set) var ownsBuiltinDisable: Bool = false
    public private(set) var ownedDisplayID: CGDirectDisplayID?
    public private(set) var lastScopeUsed: DisplayConfigurationScope?
    public private(set) var isOperationInProgress: Bool = false
    public private(set) var isRestorationPending: Bool = false
    public private(set) var lastSnapshot: DisplaySnapshot

    public var onDisplaySnapshotChanged: ((DisplaySnapshot) -> Void)?

    public init(
        displayController: DisplayControlling,
        diagnostics: DiagnosticsRecorder = DiagnosticsRecorder()
    ) {
        self.displayController = displayController
        self.diagnostics = diagnostics
        self.lastSnapshot = displayController.currentSnapshot()
    }

    public var arePrivateSymbolsAvailable: Bool {
        displayController.arePrivateSymbolsAvailable
    }

    public func startObserving() {
        refreshSnapshot()
        displayController.startObservingReconfigurations { [weak self] snapshot in
            Task { @MainActor [weak self] in
                self?.handleExternalSnapshotUpdate(snapshot)
            }
        }
    }

    public func stopObserving() {
        displayController.stopObservingReconfigurations()
    }

    @discardableResult
    public func refreshSnapshot() -> DisplaySnapshot {
        let snapshot = displayController.currentSnapshot()
        lastSnapshot = snapshot
        if ownsBuiltinDisable && snapshot.isBuiltinActive {
            // Something outside SmartLid (e.g. macOS or user) already restored the built-in display.
            ownsBuiltinDisable = false
            ownedDisplayID = nil
        }
        return snapshot
    }

    public func disableBuiltinIfSafe() -> Result<DisplayOperationResult, DisplayControlError> {
        guard !isOperationInProgress else {
            return .failure(.operationInProgress)
        }
        guard !isRestorationPending else {
            return .failure(.operationInProgress)
        }
        guard displayController.arePrivateSymbolsAvailable else {
            return .failure(.missingPrivateSymbols)
        }

        let snapshot = refreshSnapshot()
        guard let builtinID = snapshot.builtinDisplayID else {
            return .failure(.builtinDisplayNotFound)
        }
        guard snapshot.hasUsableExternalDisplay else {
            return .failure(.noUsableExternalDisplay)
        }
        guard !snapshot.hasMirroring else {
            return .failure(.mirroredDisplayConfiguration)
        }

        // Do not claim ownership if the built-in display is already disabled by another app or user.
        if !snapshot.isBuiltinActive && !ownsBuiltinDisable {
            SmartLidLog.display.notice("Built-in display is already disabled externally; leaving ownership untouched.")
            return .success(DisplayOperationResult(scopeUsed: lastScopeUsed ?? .appOnly, displayID: builtinID))
        }

        if ownsBuiltinDisable && !snapshot.isBuiltinActive {
            return .success(DisplayOperationResult(scopeUsed: lastScopeUsed ?? .appOnly, displayID: builtinID))
        }

        isOperationInProgress = true
        let result = displayController.setBuiltinDisplayEnabled(false, displayIDHint: builtinID)
        isOperationInProgress = false

        switch result {
        case .success(let opResult):
            ownsBuiltinDisable = true
            ownedDisplayID = opResult.displayID
            lastScopeUsed = opResult.scopeUsed
            lastSnapshot = displayController.currentSnapshot()
            return .success(opResult)
        case .failure(let error):
            lastSnapshot = displayController.currentSnapshot()
            return .failure(error)
        }
    }

    /// Restores the built-in display ONLY if SmartLid owns the disable operation.
    /// Returns `true` if restored (or nothing to restore), `false` if restoration failed.
    @discardableResult
    public func restoreIfOwned(reason: String) -> Bool {
        guard ownsBuiltinDisable else {
            return true
        }
        guard !isOperationInProgress else {
            isRestorationPending = true
            return false
        }

        isRestorationPending = true
        isOperationInProgress = true
        let hint = ownedDisplayID ?? lastSnapshot.builtinDisplayID
        let result = displayController.setBuiltinDisplayEnabled(true, displayIDHint: hint)
        isOperationInProgress = false

        switch result {
        case .success(let opResult):
            ownsBuiltinDisable = false
            ownedDisplayID = nil
            lastScopeUsed = opResult.scopeUsed
            isRestorationPending = false
            lastSnapshot = displayController.currentSnapshot()
            let msg = "Restored built-in display (\(reason))."
            SmartLidLog.display.info("\(msg, privacy: .public)")
            diagnostics.record(category: "display", message: msg)
            return true
        case .failure(let error):
            isRestorationPending = false
            lastSnapshot = displayController.currentSnapshot()
            let msg = "FAILED to restore built-in display (\(reason)): \(error.localizedDescription)"
            SmartLidLog.display.error("\(msg, privacy: .public)")
            diagnostics.record(category: "display", message: msg)
            return false
        }
    }

    private func handleExternalSnapshotUpdate(_ snapshot: DisplaySnapshot) {
        lastSnapshot = snapshot
        if ownsBuiltinDisable && !snapshot.hasUsableExternalDisplay {
            SmartLidLog.display.warning("Last usable external display disconnected; triggering immediate safety restoration.")
            _ = restoreIfOwned(reason: "last external display disconnected")
        } else if ownsBuiltinDisable && snapshot.isBuiltinActive {
            ownsBuiltinDisable = false
            ownedDisplayID = nil
        }
        onDisplaySnapshotChanged?(lastSnapshot)
    }
}
