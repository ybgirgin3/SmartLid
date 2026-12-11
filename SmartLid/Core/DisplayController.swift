import CoreGraphics
import Darwin
import Foundation

/// Dynamically resolved private SkyLight / CoreGraphics display control functions.
private final class DynamicDisplaySymbols: @unchecked Sendable {
    typealias ConfigureDisplayEnabledFn = @convention(c) (CGDisplayConfigRef?, CGDirectDisplayID, Bool) -> CGError
    typealias SLSGetDisplayListFn = @convention(c) (UInt32, UnsafeMutablePointer<CGDirectDisplayID>?, UnsafeMutablePointer<UInt32>?) -> CGError

    private let skylightHandle: UnsafeMutableRawPointer?
    private let coreGraphicsHandle: UnsafeMutableRawPointer?

    let configureDisplayEnabled: ConfigureDisplayEnabledFn?
    let getDisplayList: SLSGetDisplayListFn?
    let resolvedSymbolName: String?

    init() {
        let sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY)
        self.skylightHandle = sl
        self.coreGraphicsHandle = cg

        var foundConfig: UnsafeMutableRawPointer?
        var foundName: String?

        let candidates: [(UnsafeMutableRawPointer?, String)] = [
            (sl, "SLSConfigureDisplayEnabled"),
            (sl, "CGSConfigureDisplayEnabled"),
            (cg, "CGSConfigureDisplayEnabled")
        ]
        for (handle, name) in candidates {
            if let handle, let sym = dlsym(handle, name) {
                foundConfig = sym
                foundName = name
                break
            }
        }

        if let foundConfig {
            self.configureDisplayEnabled = unsafeBitCast(foundConfig, to: ConfigureDisplayEnabledFn.self)
            self.resolvedSymbolName = foundName
        } else {
            self.configureDisplayEnabled = nil
            self.resolvedSymbolName = nil
        }

        if let sl, let listSym = dlsym(sl, "SLSGetDisplayList") {
            self.getDisplayList = unsafeBitCast(listSym, to: SLSGetDisplayListFn.self)
        } else {
            self.getDisplayList = nil
        }
    }

    var isAvailable: Bool {
        configureDisplayEnabled != nil
    }
}

public final class CoreGraphicsDisplayController: DisplayControlling, @unchecked Sendable {
    private static let minUsableExternalWidth: CGFloat = 640
    private static let minUsableExternalHeight: CGFloat = 480
    private static let unknownVirtualVendorID: UInt32 = 0x756E6B6E // 'unkn'

    private let symbols = DynamicDisplaySymbols()
    private let diagnostics: DiagnosticsRecorder
    private let operationLock = NSLock()

    private var cachedBuiltinDisplayID: CGDirectDisplayID?
    private var _lastUsedScope: DisplayConfigurationScope?
    private var reconfigurationHandler: (@Sendable (DisplaySnapshot) -> Void)?
    private var isObserving = false

    public init(diagnostics: DiagnosticsRecorder = DiagnosticsRecorder()) {
        self.diagnostics = diagnostics
        if let name = symbols.resolvedSymbolName {
            let msg = "Resolved display control symbol: \(name)"
            SmartLidLog.display.info("\(msg, privacy: .public)")
            diagnostics.record(category: "display", message: msg)
        } else {
            let msg = "Missing private display control symbols (SLSConfigureDisplayEnabled / CGSConfigureDisplayEnabled)."
            SmartLidLog.display.error("\(msg, privacy: .public)")
            diagnostics.record(category: "display", message: msg)
        }
    }

    deinit {
        stopObservingReconfigurations()
    }

    public var arePrivateSymbolsAvailable: Bool {
        symbols.isAvailable
    }

    public var lastUsedScope: DisplayConfigurationScope? {
        operationLock.lock()
        defer { operationLock.unlock() }
        return _lastUsedScope
    }

    public func currentSnapshot() -> DisplaySnapshot {
        operationLock.lock()
        let cachedBuiltin = cachedBuiltinDisplayID
        operationLock.unlock()

        let activeDisplays = fetchActiveDisplays()
        let activeSet = Set(activeDisplays)
        let onlineDisplays = fetchOnlineDisplays()
        let allKnownDisplays = fetchAllKnownDisplays(onlineFallback: onlineDisplays)

        var builtinID = allKnownDisplays.first(where: { CGDisplayIsBuiltin($0) != 0 })
        if let found = builtinID {
            operationLock.lock()
            cachedBuiltinDisplayID = found
            operationLock.unlock()
        } else if let cachedBuiltin {
            builtinID = cachedBuiltin
        }

        let isBuiltinActive = builtinID.map { activeSet.contains($0) } ?? false
        let isBuiltinOnline = builtinID.map { CGDisplayIsOnline($0) != 0 } ?? false

        let usableExternals = activeDisplays.filter { id in
            isUsableExternalDisplay(id, builtinID: builtinID)
        }

        let hasMirroring = allKnownDisplays.contains { id in
            CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay
                || CGDisplayIsInMirrorSet(id) != 0
                || CGDisplayIsInHWMirrorSet(id) != 0
        }

        let allAsleep = !onlineDisplays.isEmpty && onlineDisplays.allSatisfy { CGDisplayIsAsleep($0) != 0 }

        return DisplaySnapshot(
            builtinDisplayID: builtinID,
            isBuiltinActive: isBuiltinActive,
            isBuiltinOnline: isBuiltinOnline,
            usableExternalDisplayIDs: usableExternals,
            hasMirroring: hasMirroring,
            allDisplaysAsleep: allAsleep
        )
    }

    public func setBuiltinDisplayEnabled(
        _ enabled: Bool,
        displayIDHint: CGDirectDisplayID? = nil
    ) -> Result<DisplayOperationResult, DisplayControlError> {
        guard let configureFn = symbols.configureDisplayEnabled else {
            return .failure(.missingPrivateSymbols)
        }

        guard operationLock.try() else {
            return .failure(.operationInProgress)
        }
        defer { operationLock.unlock() }

        let activeDisplays = fetchActiveDisplays()
        let activeSet = Set(activeDisplays)
        let onlineDisplays = fetchOnlineDisplays()
        let allKnown = fetchAllKnownDisplays(onlineFallback: onlineDisplays)

        let builtinID = allKnown.first(where: { CGDisplayIsBuiltin($0) != 0 })
            ?? displayIDHint
            ?? cachedBuiltinDisplayID

        guard let targetDisplayID = builtinID else {
            return .failure(.builtinDisplayNotFound)
        }
        cachedBuiltinDisplayID = targetDisplayID

        if !enabled {
            let usableExternals = activeDisplays.filter { isUsableExternalDisplay($0, builtinID: targetDisplayID) }
            guard !usableExternals.isEmpty else {
                return .failure(.noUsableExternalDisplay)
            }
            let hasMirroring = allKnown.contains { id in
                CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay
                    || CGDisplayIsInMirrorSet(id) != 0
                    || CGDisplayIsInHWMirrorSet(id) != 0
            }
            if hasMirroring {
                return .failure(.mirroredDisplayConfiguration)
            }
        }

        // Already in desired state?
        let currentlyActive = activeSet.contains(targetDisplayID)
        if currentlyActive == enabled {
            let scope = _lastUsedScope ?? .appOnly
            return .success(DisplayOperationResult(scopeUsed: scope, displayID: targetDisplayID))
        }

        // Try application-scoped configuration first (mandatory safety preference).
        // Never use .permanently (kCGConfigurePermanently).
        let scopesToTry: [(CGConfigureOption, DisplayConfigurationScope)] = [
            (.forAppOnly, .appOnly),
            (.forSession, .session)
        ]

        let maxAttempts = enabled ? 5 : 1
        var lastError: DisplayControlError = .verificationFailed

        for attempt in 1...maxAttempts {
            for (cgOption, scope) in scopesToTry {
                let commitResult = applyConfiguration(
                    configureFn: configureFn,
                    displayID: targetDisplayID,
                    enabled: enabled,
                    option: cgOption
                )
                switch commitResult {
                case .failure(let error):
                    lastError = error
                    SmartLidLog.display.warning(
                        "Display config (\(enabled ? "enable" : "disable"), scope=\(scope.rawValue)) failed: \(error.localizedDescription, privacy: .public)"
                    )
                case .success:
                    // Give WindowServer a brief window to reflect the updated active display list.
                    if verifyActiveState(displayID: targetDisplayID, expectedActive: enabled) {
                        _lastUsedScope = scope
                        let msg = "Built-in display \(enabled ? "enabled" : "disabled") (id=\(targetDisplayID), scope=\(scope.rawValue))."
                        SmartLidLog.display.info("\(msg, privacy: .public)")
                        diagnostics.record(category: "display", message: msg)
                        return .success(DisplayOperationResult(scopeUsed: scope, displayID: targetDisplayID))
                    } else {
                        lastError = .verificationFailed
                        SmartLidLog.display.notice(
                            "Scope \(scope.rawValue) completed without changing active state for display \(targetDisplayID); trying next safe scope."
                        )
                    }
                }
            }

            if attempt < maxAttempts {
                usleep(250_000)
            }
        }

        let errMsg = "Failed to \(enabled ? "enable" : "disable") built-in display \(targetDisplayID): \(lastError.localizedDescription)"
        SmartLidLog.display.error("\(errMsg, privacy: .public)")
        diagnostics.record(category: "display", message: errMsg)
        return .failure(lastError)
    }

    public func startObservingReconfigurations(_ handler: @escaping @Sendable (DisplaySnapshot) -> Void) {
        operationLock.lock()
        reconfigurationHandler = handler
        let shouldRegister = !isObserving
        isObserving = true
        operationLock.unlock()

        if shouldRegister {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRegisterReconfigurationCallback(Self.reconfigurationCallback, userInfo)
            SmartLidLog.display.info("Registered CGDisplay reconfiguration callback.")
        }
    }

    public func stopObservingReconfigurations() {
        operationLock.lock()
        let wasObserving = isObserving
        isObserving = false
        reconfigurationHandler = nil
        operationLock.unlock()

        if wasObserving {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(Self.reconfigurationCallback, userInfo)
            SmartLidLog.display.info("Removed CGDisplay reconfiguration callback.")
        }
    }

    // MARK: - Private Helpers

    private static let reconfigurationCallback: CGDisplayReconfigurationCallBack = { _, flags, userInfo in
        guard let userInfo else { return }
        // Ignore begin-configuration notifications; act immediately on completion or removal.
        if flags.contains(.beginConfigurationFlag) {
            return
        }
        let controller = Unmanaged<CoreGraphicsDisplayController>.fromOpaque(userInfo).takeUnretainedValue()
        controller.handleReconfigurationNotification()
    }

    private func handleReconfigurationNotification() {
        operationLock.lock()
        let handler = reconfigurationHandler
        operationLock.unlock()
        guard let handler else { return }
        let snapshot = currentSnapshot()
        handler(snapshot)
    }

    private func applyConfiguration(
        configureFn: DynamicDisplaySymbols.ConfigureDisplayEnabledFn,
        displayID: CGDirectDisplayID,
        enabled: Bool,
        option: CGConfigureOption
    ) -> Result<Void, DisplayControlError> {
        var config: CGDisplayConfigRef?
        let beginErr = CGBeginDisplayConfiguration(&config)
        guard beginErr == .success, let config else {
            return .failure(.configurationFailed(code: beginErr.rawValue))
        }

        let cfgErr = configureFn(config, displayID, enabled)
        guard cfgErr == .success else {
            CGCancelDisplayConfiguration(config)
            return .failure(.configurationFailed(code: cfgErr.rawValue))
        }

        let completeErr = CGCompleteDisplayConfiguration(config, option)
        guard completeErr == .success else {
            return .failure(.configurationFailed(code: completeErr.rawValue))
        }

        return .success(())
    }

    private func verifyActiveState(displayID: CGDirectDisplayID, expectedActive: Bool) -> Bool {
        for _ in 0..<8 {
            let active = fetchActiveDisplays().contains(displayID)
            if active == expectedActive {
                return true
            }
            usleep(60_000)
        }
        return fetchActiveDisplays().contains(displayID) == expectedActive
    }

    private func fetchActiveDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }

    private func fetchOnlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return [] }
        return Array(displays.prefix(Int(count)))
    }

    private func fetchAllKnownDisplays(onlineFallback: [CGDirectDisplayID]) -> [CGDirectDisplayID] {
        guard let getList = symbols.getDisplayList else {
            return onlineFallback
        }
        var count: UInt32 = 0
        guard getList(0, nil, &count) == .success, count > 0 else {
            return onlineFallback
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard getList(count, &displays, &count) == .success else {
            return onlineFallback
        }
        return Array(displays.prefix(Int(count)))
    }

    private func isUsableExternalDisplay(_ id: CGDirectDisplayID, builtinID: CGDirectDisplayID?) -> Bool {
        guard CGDisplayIsBuiltin(id) == 0 else { return false }
        guard CGDisplayIsOnline(id) != 0, CGDisplayIsAsleep(id) == 0 else { return false }

        // Reject displays mirroring the built-in display.
        let mirrorTarget = CGDisplayMirrorsDisplay(id)
        if mirrorTarget != kCGNullDirectDisplay {
            if let builtinID, mirrorTarget == builtinID {
                return false
            }
        }

        // Require a real usable desktop resolution.
        let bounds = CGDisplayBounds(id)
        guard bounds.width >= Self.minUsableExternalWidth, bounds.height >= Self.minUsableExternalHeight else {
            return false
        }

        // Conservatively reject synthetic/virtual displays with unknown/zero vendor IDs.
        let vendor = CGDisplayVendorNumber(id)
        if vendor == 0 || vendor == Self.unknownVirtualVendorID {
            return false
        }

        return true
    }
}
