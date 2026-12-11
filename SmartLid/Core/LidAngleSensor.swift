import Foundation
import IOKit
import IOKit.hid

@MainActor
public final class IOHIDLidAngleSensor: LidAngleSensorProviding {
    private static let appleVendorID = 0x05AC
    private static let lidSensorProductID = 0x8104
    private static let sensorUsagePage = 0x0020
    private static let orientationUsage = 0x008A
    private static let reportChangeEpsilon = 0.2

    public private(set) var capability: LidSensorCapability = .unavailable(reason: "Sensor not yet probed.")
    public private(set) var currentReading: LidAngleReading?
    public var onReading: ((LidAngleReading) -> Void)?
    public var onReadFailure: (() -> Void)?

    private let diagnostics: DiagnosticsRecorder
    private var hidDevice: IOHIDDevice?
    private var isDeviceOpen = false
    private var pollingTimer: Timer?
    private var pollingMode: SensorPollingMode = .stopped
    private var reportBuffer = [UInt8](repeating: 0, count: 8)
    private var lastDeliveredAngle: Double?

    public init(diagnostics: DiagnosticsRecorder = DiagnosticsRecorder()) {
        self.diagnostics = diagnostics
        _ = refreshCapability()
    }

    @discardableResult
    public func refreshCapability() -> LidSensorCapability {
        closeDeviceIfOpen()
        hidDevice = nil

        let noOptions = IOOptionBits(kIOHIDOptionsTypeNone)
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, noOptions)
        guard IOHIDManagerOpen(manager, noOptions) == kIOReturnSuccess else {
            let reason = "Unable to open macOS HID manager to probe the lid angle sensor."
            capability = .unavailable(reason: reason)
            SmartLidLog.sensor.error("\(reason, privacy: .public)")
            diagnostics.record(category: "sensor", message: reason)
            return capability
        }
        defer { IOHIDManagerClose(manager, noOptions) }

        let standardMatching: [String: Any] = [
            kIOHIDVendorIDKey as String: Self.appleVendorID,
            kIOHIDProductIDKey as String: Self.lidSensorProductID,
            "UsagePage": Self.sensorUsagePage,
            "Usage": Self.orientationUsage
        ]
        IOHIDManagerSetDeviceMatching(manager, standardMatching as CFDictionary)

        if let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !devices.isEmpty {
            for device in devices {
                guard IOHIDDeviceOpen(device, noOptions) == kIOReturnSuccess else { continue }
                defer { IOHIDDeviceClose(device, noOptions) }

                var probeReport = [UInt8](repeating: 0, count: 8)
                var length = CFIndex(probeReport.count)
                let status = IOHIDDeviceGetReport(
                    device,
                    kIOHIDReportTypeFeature,
                    1,
                    &probeReport,
                    &length
                )
                if status == kIOReturnSuccess, length >= 3 {
                    let raw = UInt16(probeReport[2]) << 8 | UInt16(probeReport[1])
                    let reading = LidAngleReading(angle: Double(raw))
                    if reading.isValid {
                        hidDevice = device
                        capability = .available
                        currentReading = reading
                        let msg = "Lid angle sensor detected (initial angle: \(Int(reading.angle.rounded()))°)."
                        SmartLidLog.sensor.info("\(msg, privacy: .public)")
                        diagnostics.record(category: "sensor", message: msg)
                        return capability
                    }
                }
            }
        }

        // Fallback check: detect whether 0x8104 exists under a vendor-specific usage page.
        let productMatching: [String: Any] = [
            kIOHIDVendorIDKey as String: Self.appleVendorID,
            kIOHIDProductIDKey as String: Self.lidSensorProductID
        ]
        IOHIDManagerSetDeviceMatching(manager, productMatching as CFDictionary)
        if let vendorDevices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !vendorDevices.isEmpty {
            capability = .vendorSpecificOnly
            SmartLidLog.sensor.notice("Lid sensor hardware found only on vendor-specific HID page.")
            diagnostics.record(category: "sensor", message: capability.summaryMessage)
            return capability
        }

        let model = DiagnosticsRecorder.currentMacModelIdentifier()
        let reason = "This Mac (\(model)) does not expose a supported lid-angle sensor."
        capability = .unavailable(reason: reason)
        currentReading = nil
        SmartLidLog.sensor.notice("\(reason, privacy: .public)")
        diagnostics.record(category: "sensor", message: reason)
        return capability
    }

    public func setPollingMode(_ mode: SensorPollingMode) {
        if pollingMode == mode, (mode == .stopped || pollingTimer != nil) {
            return
        }
        pollingMode = mode
        pollingTimer?.invalidate()
        pollingTimer = nil

        guard let interval = mode.interval, capability.isAvailable else {
            closeDeviceIfOpen()
            return
        }

        guard openDeviceIfNeeded() else {
            onReadFailure?()
            return
        }

        // Perform an immediate read so callers get fresh state without waiting a full tick.
        pollOnce(forceDeliver: true)

        pollingTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollOnce(forceDeliver: false)
            }
        }
        pollingTimer?.tolerance = min(interval * 0.2, 0.05)
    }

    public func readAngleOnce() -> LidAngleReading? {
        guard capability.isAvailable else { return nil }
        let wasOpen = isDeviceOpen
        guard openDeviceIfNeeded() else { return nil }
        defer {
            if !wasOpen {
                closeDeviceIfOpen()
            }
        }
        return performRawRead()
    }

    private func pollOnce(forceDeliver: Bool) {
        guard let reading = performRawRead() else {
            onReadFailure?()
            return
        }

        currentReading = reading
        let shouldDeliver: Bool
        if forceDeliver || lastDeliveredAngle == nil {
            shouldDeliver = true
        } else if let prev = lastDeliveredAngle, abs(reading.angle - prev) >= Self.reportChangeEpsilon {
            shouldDeliver = true
        } else {
            shouldDeliver = false
        }

        if shouldDeliver {
            lastDeliveredAngle = reading.angle
            onReading?(reading)
        }
    }

    private func performRawRead() -> LidAngleReading? {
        guard let device = hidDevice, isDeviceOpen else { return nil }

        var length = CFIndex(reportBuffer.count)
        let status = IOHIDDeviceGetReport(
            device,
            kIOHIDReportTypeFeature,
            1,
            &reportBuffer,
            &length
        )

        guard status == kIOReturnSuccess, length >= 3 else {
            return nil
        }

        let rawValue = UInt16(reportBuffer[2]) << 8 | UInt16(reportBuffer[1])
        let reading = LidAngleReading(angle: Double(rawValue))
        guard reading.isValid else {
            return nil
        }
        return reading
    }

    private func openDeviceIfNeeded() -> Bool {
        if isDeviceOpen { return true }
        guard let device = hidDevice else { return false }
        let status = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if status == kIOReturnSuccess {
            isDeviceOpen = true
            return true
        }
        SmartLidLog.sensor.error("IOHIDDeviceOpen failed with status \(status).")
        return false
    }

    private func closeDeviceIfOpen() {
        guard isDeviceOpen, let device = hidDevice else { return }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        isDeviceOpen = false
    }
}
