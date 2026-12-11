<div align="center">

# SmartLid

**Keep your MacBook lid slightly open. Disconnect the built-in display automatically.**

A lightweight, native macOS menu bar utility for Apple Silicon Macs that genuinely disconnects your MacBook's built-in display when the lid angle drops below a custom threshold—so you can work on an external monitor while keeping the built-in microphone, speakers, and airflow available.

![macOS 15.0+](https://img.shields.io/badge/macOS-15.0%2B-000000?style=flat-square&logo=apple)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-2563EB?style=flat-square)
![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/Dependencies-None-16A34A?style=flat-square)

<br />

<img src="assets/screenshot.png" alt="SmartLid Settings Window" width="480" />

</div>

---

## Why SmartLid?

When using a MacBook with an external monitor, you normally have to choose between two compromises:

- **Close the lid completely (Clamshell Mode)**: The built-in display turns off, but Apple Silicon's hardware privacy switch disconnects the built-in microphone, speakers are muffled, and macOS requires external power to stay awake.
- **Leave the lid partially open**: The microphone and speakers stay usable, but macOS keeps the built-in display active—meaning your mouse cursor and windows constantly wander onto a screen you aren't looking at.

**SmartLid** solves this cleanly. Leave your MacBook lid cracked open at whatever angle you like (for example, `20°–30°`), and SmartLid genuinely disconnects the built-in display from macOS's active display arrangement. It does **not** dim the backlight or place a black overlay—the built-in display is truly removed from the desktop space until you open the lid back up.

---

## How It Works

SmartLid reads your MacBook's built-in **IOHID lid-angle sensor** directly in Swift and manages display state through an explicit, safety-first state machine:

1. **Visual Angle Matching in Settings**
   - Open **Settings…** from the menu bar icon (`laptopcomputer`).
   - Tilt your MacBook lid to the exact position where you want the screen to turn off—the **translucent ghost lid** follows your physical lid in real time.
   - Drag the **Display cutoff angle** slider (`5°–90°`) until the **solid lid** lines up with the ghost lid (the arc highlights green when aligned within `1°`).
   - Click **Save** to apply. Moving the slider only previews—nothing changes until you save.

2. **Automatic, Flicker-Free Switching**
   - When automation is **Enabled** and a usable external monitor is active, lowering the lid at or below your saved cutoff angle (held steady for **300 ms**) disconnects the built-in display.
   - Raising the lid **5° above** your cutoff angle (built-in hysteresis) automatically restores the built-in display—preventing rapid toggling near the threshold.
   - Fully closing the lid (`≤ 2°`) is left to macOS's native clamshell/sleep behavior.

3. **Always-On External Monitor Safety**
   - SmartLid registers native CoreGraphics display reconfiguration callbacks.
   - The moment your last usable external monitor is unplugged, SmartLid immediately restores the built-in display—no waiting for the lid to move.
   - SmartLid will never disable the only active display, never interfere with mirrored setups, and tracks ownership so it won't override display states set by another app or manually by you.

---

## Key Features

- **Pure Native Menu Bar App** — Runs quietly in the menu bar (`LSUIElement`) with no Dock icon, no startup window, and ~0% idle CPU usage.
- **Interactive Vector Settings UI** — Real-time dual-lid SwiftUI Canvas illustration (selected cutoff vs. live physical angle), live angle readout, native light/dark mode, and Reduce Motion & VoiceOver support.
- **Genuine Display Disconnection** — Dynamically resolves `SLSConfigureDisplayEnabled` / `CGSConfigureDisplayEnabled` with temporary `.forAppOnly` configuration (safe `.forSession` fallback only, never `.permanently`).
- **Conservative Status Indicators** — Shows actual built-in display state (`Active` / `Disabled` / `Unavailable`) plus CoreAudio built-in microphone availability without requesting microphone permission or recording audio.
- **Sleep & Wake Aware** — Suspends sensor polling during system sleep and rediscovers displays and sensor capability upon wake.
- **Graceful Hardware Detection** — Detects lid-angle sensor support dynamically via IOHID; on Macs without a readable sensor, stays safe and keeps the built-in display active.

---

## Safety & Privacy

SmartLid is designed to leave zero permanent footprint on your Mac:

| Never Used | Instead |
| --- | --- |
| Root / `sudo` / Privileged Helpers | Runs strictly as a standard user app |
| `pmset` / NVRAM / SIP modifications | Temporary in-memory display configurations only |
| LaunchDaemons or background agents | Single self-contained `.app` bundle |
| Microphone permission or audio capture | Read-only CoreAudio device metadata |
| Network calls, analytics, or telemetry | 100% offline, local `OSLog` diagnostics only |

---

## Compatibility

- **macOS**: macOS 15.0 (Sequoia) and newer, including macOS 26 / 27
- **Architecture**: Apple Silicon (`arm64`)
- **Sensor Support**: Requires a MacBook with a standard IOHID lid-angle sensor (e.g., MacBook Air M2/M3/M4, MacBook Pro 14"/16" M1–M4). Macs without a readable sensor (such as MacBook Air M1 or desktop Macs) are detected gracefully without crashing or fabricating readings.

---

## Installation

### Option 1: Download Prebuilt DMG (Recommended)

1. Download the latest `SmartLid-x.y-arm64.dmg` from the **Releases** page.
2. Open the DMG and drag **SmartLid.app** into **Applications**.
3. Because the open-source release is ad-hoc signed (not notarized with a paid Apple Developer ID), clear macOS Gatekeeper quarantine on first install:

```bash
xattr -dr com.apple.quarantine /Applications/SmartLid.app
```

4. Launch **SmartLid** from Applications. It starts in the menu bar with automation initially **Disabled**—click the menu bar icon to configure **Settings…** and select **Enable**.

---

## Build, Test & Package from Source

### Run Automated Tests (Swift Testing)

```bash
swift test
```

### Build & Install Locally to `~/Applications/SmartLid.app`

```bash
./scripts/build-and-install.sh
```

### Package a Compressed DMG (`dist/SmartLid-1.0-arm64.dmg`)

```bash
VERSION=1.0 ./scripts/package-dmg.sh
```

### Build Directly with `xcodebuild`

```bash
xcodebuild \
  -project SmartLid.xcodeproj \
  -scheme SmartLid \
  -configuration Release \
  -arch arm64 \
  -derivedDataPath /tmp/SmartLidBuild \
  CODE_SIGN_IDENTITY="-" \
  build
```

---

## Known Limitations

- **Force-Quit (`SIGKILL`) Recovery**: While SmartLid uses `.forAppOnly` configuration, macOS WindowServer does not automatically restore a display disabled via `SLSConfigureDisplayEnabled` if the process is abruptly terminated with `SIGKILL`. Normal **Quit SmartLid**, **Disable**, `SIGTERM`/`SIGINT`, external monitor disconnect, sleep/wake, and sensor failures all restore the built-in display automatically. If SmartLid is force-killed while the built-in display is disabled, unplugging the external monitor, closing and reopening the lid, or adjusting **System Settings → Displays** restores it.
- **Hardware Microphone Switch**: CoreAudio reports whether the built-in microphone device is present, alive, and unmuted, but does not directly expose Apple Silicon's hardware lid-close mute circuit.
