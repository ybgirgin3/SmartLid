# SmartLid/UI — Settings Window & Vector Illustration

## Design & Layout Rules (`SettingsView.swift`)
- Compact native macOS settings surface (`460` pt wide, ~`450–500` pt tall), native SF system font, automatic light & dark mode, no sidebars, no tabs, no onboarding, no promotional content, and no extra buttons.
- Required sections in order:
  1. Header (`laptopcomputer` + `SmartLid` on left, `Settings` on right).
  2. Rounded card containing `MacBookLidIllustration`.
  3. Concise unsupported-hardware notice (shown **only** when `!appState.isHardwareSupported`).
  4. `Display cutoff angle` label + monospaced value + native `Slider` (`5°–90°`, `1°` snap without cluttered tick marks).
  5. Status section: `Built-in display` (`Active` / `Disabled` / `Unavailable` + clearly labeled secondary prediction when unsaved draft differs) and `Built-in microphone` (`Available` / `Unavailable` / `Disconnected` / `Unknown`).
  6. Footer: `Saved angle: XX°` on left, prominent `Save` button (`.borderedProminent`, `.keyboardShortcut(.defaultAction)`) on right.
- Moving the slider updates **only** `draftCutoffAngle` (preview). Never persist or trigger display reconfiguration until **Save** is pressed.

## Interactive MacBook Illustration (`MacBookLidIllustration.swift`)
- Pure native SwiftUI vector drawing (`Canvas` + `Path`); never use static PNGs.
- Stationary metallic aluminum base, physical hinge pivot on the left, rotatable primary solid lid (selected cutoff), rotatable translucent ghost lid (real physical sensor angle, ~25–35% opacity), dashed angle measurement arc, top-right `Current angle` readout (`XX°` or `Unavailable`), and bottom-center legend (`Selected angle` / `Physical angle`).
- Both lids **must** rotate around the exact same hinge pivot point—never around their own center—and fit inside the card with zero clipping across all angles (`0°–125°`).
- **Ghost lid** must never respond to the threshold slider and must never show fabricated values.
- **Visual alignment**: when `|selectedAngle - physicalAngle| <= 1°`, shift the arc and ghost lid accent to subtle green; do not auto-snap the slider value.
- **Animations**: smooth `120–140 ms` `.easeInOut` via `Animatable` (no spring overshoot, no decorative loops), disabled when `accessibilityReduceMotion` is active.

## Accessibility & Status Colors
- Support keyboard navigation and VoiceOver labels/values on the slider and illustration.
- Use restrained native status colors: green for confirmed active/available, secondary gray for disabled/unavailable/unknown, red only for confirmed disconnection/error.
