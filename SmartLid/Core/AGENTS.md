# SmartLid/Core — Hardware Services, Safety & State Machine

## Architectural Rules
- Keep all hardware access behind protocols in `Protocols.swift` (`LidAngleSensorProviding`, `DisplayControlling`, `MicrophoneStatusProviding`, `SettingsStoring`, `WorkspaceEventObserving`) so core logic is testable without altering real displays.
- Keep `AppState`, `AutomationController`, `DisplaySafetyCoordinator`, `IOHIDLidAngleSensor`, and `CoreAudioMicrophoneStatusProvider` isolated on `@MainActor`; guard CoreGraphics callbacks and display operations with `NSLock` (`DisplayController.swift`).
- Never use mock sensor data in production. Never fabricate live lid angles on unsupported hardware.

## Lid-Angle Sensor (`LidAngleSensor.swift`)
- Probe dynamically via `IOHIDManager` (Apple vendor `0x05AC`, product `0x8104`, UsagePage `0x0020`, Usage `0x008A`); do not hardcode model-name allowlists that block probing.
- Iterate all matching HID devices and verify `IOHIDDeviceGetReport(..., kIOHIDReportTypeFeature, 1, ...)` returns `kIOReturnSuccess` and `length >= 3` before selecting the device.
- Adaptive polling: `interactive` (`0.05s`) while Settings is open, `background` (`0.4s`) while automation is enabled and Settings is closed, `stopped` when disabled + Settings closed or during sleep. Schedule timer in `.common` run-loop mode.
- Always deliver fresh readings on every poll tick so stationary-lid debounce and reading freshness never stall; suppress redundant SwiftUI updates in `AppState.syncFromControllers()` instead.

## Display Control (`DisplayController.swift` & `DisplaySafetyCoordinator.swift`)
- Dynamically resolve `SLSConfigureDisplayEnabled` / `CGSConfigureDisplayEnabled` and `SLSGetDisplayList` via `dlopen`/`dlsym`. Handle missing symbols gracefully (`DisplayControlError.missingPrivateSymbols`).
- Prefer `CGCompleteDisplayConfiguration(config, .forAppOnly)`; fall back only to `.forSession` if `.forAppOnly` fails or fails active-list verification. **Never** use `.permanently`.
- Cache the discovered built-in `CGDirectDisplayID` so restoration succeeds even when absent from `CGGetOnlineDisplayList`.
- Filter usable external displays conservatively (non-builtin, active, online, awake, `≥ 640×480`, non-mirrored, non-zero/non-`'unkn'` vendor ID).
- Register `CGDisplayRegisterReconfigurationCallback` and immediately restore the built-in display if the last usable external display disconnects.
- Track ownership (`ownsBuiltinDisable`) so SmartLid never alters a display state set by the user or another application.
- Known platform limitation: WindowServer does not auto-restore `SLSConfigureDisplayEnabled` after `SIGKILL` even with `.forAppOnly`. Do not work around this with privileged helpers or LaunchDaemons.

## Automation State Machine (`AutomationController.swift`)
Permit automatic disabling **only** when all conditions hold:
1. Automation is enabled and sensor is available.
2. Valid built-in display and ≥ 1 stabilized usable external display are active (no mirroring).
3. Recent valid physical angle exists (`0...180°`, age ≤ `5s`), `angle <= savedCutoff`, and lid is not reported fully closed (`angle > 2.0°`).
4. No display reconfiguration or safety restoration is in progress.

- **Hysteresis**: internal `5°` (disable at `≤ cutoff`, re-enable at `≥ cutoff + 5°`); do not expose a hysteresis UI control.
- **Debouncing**: `300 ms` stability before disabling or reopening.
- **Fail-safe restoration**: restore on Disable, Quit, last external monitor disconnect, 3 consecutive sensor failures, sensor unavailable, sleep/wake uncertainty, or unrecoverable errors.

## Microphone Status (`MicrophoneStatusProvider.swift`)
- Query CoreAudio read-only (`kAudioDeviceTransportTypeBuiltIn`, input streams, `DeviceIsAlive`, `Mute`) and observe `kAudioHardwarePropertyDevices`.
- Never request microphone permission, never open an audio input stream, and never record audio.
- Report conservatively (`Available`, `Unavailable`, `Disconnected`, `Unknown`); do not claim hardware mic capture is guaranteed when CoreAudio cannot expose Apple Silicon's hardware lid-close mute switch.

## Persistence & Logging (`SettingsStore.swift`, `Diagnostics.swift`)
- Persist only app-owned preferences in `UserDefaults`: `isAutomationEnabled` (default `false`) and `cutoffAngle` (default `30`, clamped `5...90`). Never auto-add login items.
- Use `OSLog` (`SmartLidLog`) for lifecycle, sensor capability, display transitions, restorations, and errors; never log continuous identical angle readings or private user data.
