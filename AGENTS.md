# SmartLid — Project Instructions

## Objective
SmartLid is a lightweight, native macOS menu bar application (`LSUIElement`) for Apple Silicon Macs (macOS 15.0+, verified through macOS 26/27). It genuinely disconnects the MacBook's built-in display from the active display arrangement when the physical lid angle falls below a user-configured cutoff angle while a usable external monitor is connected—keeping the built-in microphone and speakers available without closing the lid completely.

## Technology Stack & Prohibitions
- **Use only native Apple frameworks**: Swift 6, SwiftUI, AppKit, CoreGraphics, IOKit / IOHID, CoreAudio, UserDefaults, OSLog, and dynamically resolved SkyLight symbols (`dlopen`/`dlsym`).
- **Strictly prohibited**: Electron, React, WebViews, Python runtimes, third-party background services, Homebrew runtime dependencies, external CLI runtime dependencies, network calls, analytics, or telemetry.

## Mandatory Safety Rules
Never make persistent modifications to macOS system settings or files. Strictly prohibited:
- Modifying system files, framework binaries, global display preferences, `pmset`, NVRAM, or SIP.
- Requiring root privileges, `sudo`, kernel extensions, privileged helpers, or LaunchDaemons.
- Using permanent display configuration (`kCGConfigurePermanently`).
- Bypassing Apple's hardware microphone privacy protections or recording audio.
- Leaving the user without a usable display (never disable the last active display).
- Using mock/simulated sensor data in production builds.

## Architecture & Scoped Guides
To keep context focused, detailed rules live in each module's own `AGENTS.md`:

| Directory | Guide | Scope |
| --- | --- | --- |
| `SmartLid/Core/` | [SmartLid/Core/AGENTS.md](SmartLid/Core/AGENTS.md) | IOHID lid sensor, SkyLight/CG display control, safety coordinator, state machine, CoreAudio mic status, persistence, `AppState`, logging |
| `SmartLid/App/` | [SmartLid/App/AGENTS.md](SmartLid/App/AGENTS.md) | Menu bar status item & custom vector icon, exact menu structure, Settings window lifecycle, sleep/wake observer, safe termination |
| `SmartLid/UI/` | [SmartLid/UI/AGENTS.md](SmartLid/UI/AGENTS.md) | Settings window layout, dual-lid vector MacBook illustration, cutoff slider, status indicators, Save/Cancel behavior, accessibility |
| `SmartLidTests/` | [SmartLidTests/AGENTS.md](SmartLidTests/AGENTS.md) | Swift Testing suite, protocol-based mocks, required test matrix, separation of automated tests vs. hardware validation |
| `scripts/` | [scripts/AGENTS.md](scripts/AGENTS.md) | `xcodebuild`, `Config/Info.plist`, local install (`~/Applications/SmartLid.app`), DMG packaging, signing & Gatekeeper rules |

## Quick Commands
- **Run unit tests**: `swift test`
- **Build & install locally**: `./scripts/build-and-install.sh`
- **Package DMG**: `VERSION=1.0 ./scripts/package-dmg.sh`
