# scripts & Packaging — Build, Install & DMG Distribution

## Project & Bundle Configuration
- Xcode project: `SmartLid.xcodeproj` (`PBXFileSystemSynchronizedRootGroup` synced to `SmartLid/`).
- Info.plist: `Config/Info.plist` (kept outside `SmartLid/` so it is not duplicated into bundle resources).
  - `LSMinimumSystemVersion = 15.0`
  - `LSUIElement = true`
  - `PRODUCT_BUNDLE_IDENTIFIER = com.yuyuapps.SmartLid`
  - `ENABLE_APP_SANDBOX = NO` (required for IOHID lid sensor and CoreGraphics/SkyLight display APIs without root).
- Target Apple Silicon (`-arch arm64`) with Release configuration.

## Scripts
- `scripts/build-and-install.sh`:
  - Builds Release `arm64` `SmartLid.app` with local ad-hoc signing (`CODE_SIGN_IDENTITY="-"`).
  - Gracefully terminates any running `SmartLid` instance (`SIGTERM`), installs into `~/Applications/SmartLid.app` (never protected system locations, never touches unrelated utilities like Clamless or lidsleep).
- `scripts/package-dmg.sh`:
  - Builds Release `arm64` `SmartLid.app`, stages `SmartLid.app` + `/Applications` symlink, and produces a compressed UDZO DMG at `dist/SmartLid-<VERSION>-arm64.dmg` using native `hdiutil`.
  - `dist/` is gitignored; upload DMGs to GitHub Releases rather than committing binaries.

## Signing Honesty
- Local builds use ad-hoc signing (`CODE_SIGN_IDENTITY="-"`). Never claim Developer ID signing or notarization unless explicitly performed with `Developer ID Application`, `xcrun notarytool`, and `xcrun stapler`.
