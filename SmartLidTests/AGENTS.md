# SmartLidTests — Automated Testing & Verification

## Testing Framework & Rules
- Use Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`) against `SmartLidCore`.
- Run with `swift test`.
- Use mock implementations in `MockHardwareServices.swift` (`MockClock`, `MockLidAngleSensor`, `MockDisplayController`, `MockMicrophoneStatusProvider`, `InMemorySettingsStore`) so tests are deterministic, fast, and **never** modify the user's real display configuration.
- Keep unit tests strictly separate from real-hardware verification; never fabricate or imply hardware verification that was not actually executed.

## Required Coverage Matrix (`SmartLidTests.swift`)
Maintain regression coverage for all critical behaviors:
- Automation disabled / enabled, repeated Enable/Disable idempotence.
- External monitor absent / present, last-display protection, external disconnect while built-in is disabled.
- Lid above, below, and exactly at cutoff; `5°` reopening hysteresis; `300 ms` debounce & rapid fluctuations; stationary lid completing debounce after Save without reopening Settings.
- Fully closed lid (`≤ 2°`) guard, invalid readings (`NaN`, negative, `> 180°`), persistent sensor failures, unsupported hardware.
- Concurrent display reconfiguration events, display configuration failure, missing private API symbols, ownership tracking (never restoring externally disabled displays).
- Sleep/wake suspension and rediscovery; application termination restoration & observer cleanup.
- Settings persistence: save, close without saving, reopen persisted value, slider preview isolation, ghost lid independence from slider.
- Microphone availability and `Unknown` / `Disconnected` reporting.
