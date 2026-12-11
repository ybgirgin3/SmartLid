# SmartLid/App — Menu Bar, Window & App Lifecycle

## Menu Bar Application (`SmartLidApp.swift`, `MenuBarController.swift`)
- Run strictly as an accessory / menu bar app (`LSUIElement = true`, `NSApp.setActivationPolicy(.accessory)`): no Dock icon, no main window on launch, `applicationShouldTerminateAfterLastWindowClosed` returns `false`.
- **Menu bar icon**:
  - Draw natively via `NSImage(size: NSSize(width: 18, height: 18), flipped: true)` and `NSBezierPath`, with `isTemplate = true` and `accessibilityDescription = "SmartLid"`.
  - Geometry: horizontal MacBook base, solid lid at ~27°, dashed ghost lid at ~62° (`45%` alpha), circular hinge connecting both lids to the base, rounded caps/joins.
  - Keep the icon **completely static**: no animations, no dynamic angle changes, no state-dependent icon variants, no badges or colors.
- **Exact primary menu structure**:
  1. `Enable` (disabled when sensor hardware is unsupported)
  2. `Disable` (immediately restores built-in display if owned; never terminates app)
  3. Separator
  4. `Settings…` (`⌘,`)
  5. Separator
  6. `Quit SmartLid` (`⌘Q`)

## Settings Window (`SettingsWindowController.swift`)
- Single native `NSWindow` (`460` pt wide, compact height ~`480–500` pt, `.titled, .closable`).
- Re-opening Settings brings the existing window to front (`makeKeyAndOrderFront` + `NSApp.activate(ignoringOtherApps: true)`) instead of creating duplicates.
- Opening notifies `appState.openSettingsSession()` (loads saved cutoff into draft, switches sensor to interactive polling).
- Closing without clicking Save calls `appState.closeSettingsWithoutSaving()` (discards unsaved draft, returns sensor to background/stopped polling).

## Sleep/Wake & Safe Termination (`WorkspaceEventObserver.swift`, `SmartLidApp.swift`)
- Observe `NSWorkspace.willSleepNotification`, `didWakeNotification`, and `screensDidWakeNotification` to suspend polling during sleep and rediscover hardware on wake.
- Install `SIGTERM` / `SIGINT` handlers and `applicationWillTerminate` to stop observers and restore any owned built-in display disable.
- In `performSafeQuit()`, if restoration returns `false`, present an explicit `NSAlert` warning instead of silently claiming success.
