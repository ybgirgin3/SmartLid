# SmartLid

A lightweight, native macOS menu bar application for Apple Silicon Macs (macOS 15.0+) that automatically disconnects the built-in MacBook display when the lid angle drops below a configurable threshold while an external monitor is active—allowing the lid to stay partially open so the built-in microphone and speakers remain accessible.

## Features

- **Native Menu Bar App (`LSUIElement`)**: No Dock icon, no startup window, automatic light/dark mode support.
- **Interactive Settings Window**: Native SwiftUI vector side-view MacBook illustration with simultaneous **Selected cutoff** (solid lid) and **Physical lid angle** (translucent ghost lid) pivoting around the physical hinge, live sensor readout, cutoff slider (`5°–90°`, default `30°`), built-in display & CoreAudio microphone status indicators, and explicit Save/Cancel behavior.
- **Genuine Display Disconnection**: Uses dynamically resolved `SLSConfigureDisplayEnabled` / `CGSConfigureDisplayEnabled` with temporary `CGCompleteDisplayConfiguration(..., .forAppOnly)` (falling back only to `.forSession` if needed, never `.permanently`). The mouse cursor cannot enter the disabled built-in display.
- **Safety-First State Machine**:
  - 5° reopening hysteresis and 300 ms debounce.
  - External monitor disconnect callback (`CGDisplayRegisterReconfigurationCallback`) immediately restores the built-in display if SmartLid disabled it.
  - Refuses to disable the last usable display, mirrored configurations, or when the lid is reported as fully closed (`≤ 2°`).
  - Tracks ownership so SmartLid never alters display configurations set by the user or another app.
  - Suspends polling during sleep and rediscovers sensor & displays on wake.
  - Graceful handling on Macs without a readable IOHID lid-angle sensor.

## Build & Test

### Run Automated Tests (Swift Testing)

```bash
swift test
```

### Build Release `SmartLid.app` and Install Locally

```bash
./scripts/build-and-install.sh
```

Or run `xcodebuild` directly:

```bash
xcodebuild -project SmartLid.xcodeproj -scheme SmartLid -configuration Release -arch arm64 -derivedDataPath /tmp/SmartLidBuild CODE_SIGN_IDENTITY="-" build
```

## Safety & Known Limitations

- **No persistent system changes**: SmartLid never modifies system files, NVRAM, `pmset`, SIP, or global display preferences, and requires no root privileges, LaunchDaemons, or privileged helpers.
- **Crash / `SIGKILL` recovery limitation**: Experimental verification on macOS 27.0.1 (MacBook Air M4) showed that while `SLSConfigureDisplayEnabled` succeeds with `.forAppOnly`, WindowServer does **not** automatically restore the built-in display if the process is terminated abruptly via `SIGKILL`. Normal Quit, Disable, `SIGTERM`/`SIGINT`, external monitor disconnect, sleep/wake, and persistent sensor failures all restore the built-in display automatically. If SmartLid is force-killed while the built-in display is disabled, disconnecting the external monitor, closing/reopening the lid, or adjusting System Settings → Displays restores it.
- **Hardware microphone switch**: CoreAudio reports whether the built-in microphone device is present, alive, and unmuted without requesting microphone permission or recording audio. Apple Silicon's hardware lid-close microphone disconnect is enforced in hardware and is not directly exposed by CoreAudio.
