import CoreAudio
import Foundation

/// Queries macOS CoreAudio for the built-in microphone's reported availability
/// without requesting microphone recording permission or activating any audio stream.
@MainActor
public final class CoreAudioMicrophoneStatusProvider: MicrophoneStatusProviding {
    public private(set) var currentStatus: MicrophoneAvailability = .unknown
    public private(set) var statusDetail: String = "CoreAudio status not yet queried."
    public var onStatusChange: ((MicrophoneAvailability, String) -> Void)?

    private let diagnostics: DiagnosticsRecorder
    private var devicesListenerBlock: AudioObjectPropertyListenerBlock?
    private var isObserving = false

    public init(diagnostics: DiagnosticsRecorder = DiagnosticsRecorder()) {
        self.diagnostics = diagnostics
        _ = refresh()
    }

    public func startObserving() {
        guard !isObserving else { return }
        isObserving = true
        _ = refresh()

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                _ = self?.refresh()
            }
        }
        devicesListenerBlock = block

        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        if status != noErr {
            SmartLidLog.audio.warning("Failed to register CoreAudio device listener (OSStatus \(status)).")
        }
    }

    public func stopObserving() {
        guard isObserving, let block = devicesListenerBlock else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )
        devicesListenerBlock = nil
        isObserving = false
    }

    @discardableResult
    public func refresh() -> MicrophoneAvailability {
        let (newStatus, newDetail) = queryBuiltInMicrophone()
        if newStatus != currentStatus || newDetail != statusDetail {
            currentStatus = newStatus
            statusDetail = newDetail
            SmartLidLog.audio.info("Built-in microphone status: \(newStatus.label, privacy: .public)")
            diagnostics.record(category: "audio", message: "Built-in microphone: \(newStatus.label) (\(newDetail))")
            onStatusChange?(newStatus, newDetail)
        }
        return currentStatus
    }

    private func queryBuiltInMicrophone() -> (MicrophoneAvailability, String) {
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let sizeStatus = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize
        )
        guard sizeStatus == noErr else {
            return (.unknown, "Unable to query CoreAudio devices (OSStatus \(sizeStatus)).")
        }

        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        guard deviceCount > 0 else {
            return (.disconnected, "No audio devices reported by CoreAudio.")
        }

        var devices = [AudioDeviceID](repeating: 0, count: deviceCount)
        let listStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &devicesAddress,
            0,
            nil,
            &dataSize,
            &devices
        )
        guard listStatus == noErr else {
            return (.unknown, "Unable to read CoreAudio device list (OSStatus \(listStatus)).")
        }

        for device in devices {
            guard hasInputStreams(device), isBuiltInTransport(device) else { continue }

            let alive = isDeviceAlive(device)
            if alive == false {
                return (.unavailable, "Built-in microphone is reported as not alive by CoreAudio.")
            }

            let muted = isInputMuted(device)
            if muted == true {
                return (.unavailable, "Built-in microphone is currently muted.")
            }

            if alive == true {
                // Note: CoreAudio confirms the built-in input device is present and alive,
                // though Apple's hardware lid-close mute switch is enforced at the hardware level.
                return (.available, "Built-in microphone device is present and active in CoreAudio.")
            }

            return (.unknown, "Built-in microphone found, but hardware state could not be confirmed.")
        }

        return (.disconnected, "No built-in microphone input device found.")
    }

    private func hasInputStreams(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size)
        return status == noErr && size > 0
    }

    private func isBuiltInTransport(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        return status == noErr && transport == kAudioDeviceTransportTypeBuiltIn
    }

    private func isDeviceAlive(_ device: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &alive)
        guard status == noErr else { return nil }
        return alive != 0
    }

    private func isInputMuted(_ device: AudioDeviceID) -> Bool? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &muted)
        guard status == noErr else { return nil }
        return muted != 0
    }
}
