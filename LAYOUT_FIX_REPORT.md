# Display layout persistence — implementation report

Status: **code complete, statically verified, not built** (build deferred as requested).

## What was changed

| # | Problem found | Fix |
|---|---|---|
| 1 | `ensurePhysicalDisplayStaysMain()` always forced a physical display into slot (0,0) — the built-in broken screen counted as physical, so the tablet could never be main | Replaced with `enforceLayoutInvariant()`, which follows the stored `tabletAsMain` choice. The old safety net still runs by default for other users |
| 2 | Saved position (0,0) was deliberately skipped when any physical display was online | Removed the skip; `makeVirtualMain()` moves physical displays to the right and keeps the tablet at (0,0) |
| 3 | Changing resolution/HiDPI changed `productID`, so macOS forgot the arrangement | Arrangement is now stored by the app itself (per tablet), independent of macOS's per-display preference |
| 4 | Arrangement was applied `.forSession` and never re-checked | Topology observer now re-asserts stored intent after hot-plug/wake, debounced 0.3 s and skipped while we apply it ourselves |
| 5 | Mirror mode was never saved; every connect forced extend | `mirrorMode` persisted globally and per device; applied in `restoreLayout()` via `setMirrorMode()` |
| 6 | Position was one global slot shared by all tablets | `captureAndSaveLayout()` writes into the active tablet's `ProfileSettings` through `DeviceProfileStore` |
| 7 | `resetToDefaults()` left stale position keys | Reset now clears `positionX/Y/hasPosition` and the three new layout keys |
| 8 | Display was built before the tablet identified; profile applied afterwards | Startup flushes UI changes into the last-used profile via `syncCurrentProfile()` before building the display |

Two additional bugs found and fixed during review:

- **Intent race:** a disconnect before the 0.3 s invariant ran could capture a momentary "physical is main" state and permanently overwrite the user's `tabletAsMain = true` choice. `currentLayout()` now reads only the live origin; the AppDelegate fills flags from Settings.
- **Ordering:** `rememberLayout = false` used to bypass `tabletAsMain`. Main placement is now applied first, independent of position memory.

## Files

- `MacHost/Sources/DisplayLayout.swift` — new `DisplayLayout` model, backward-compatible decoding
- `MacHost/Sources/DeviceProfileStore.swift` — layout fields in `ProfileSettings`, explicit Codable for old profiles
- `MacHost/Sources/SettingsWindow.swift` — three @Published settings, profile apply/capture, new **Display Layout** section, reset fix
- `MacHost/Sources/VirtualDisplayManager.swift` — configurable layout engine, mirror persistence, debounced invariant
- `MacHost/Sources/AppDelegate.swift` — per-device capture/restore wiring, Apply Layout Now callback
- `MacHost/Tests/SideScreenTests/DisplayLayoutTests.swift` — new XCTest coverage
- `CHANGELOG.md` — Unreleased entry

## Backward compatibility

Profiles saved by older versions contain only `positionX/positionY`. The new fields are decoded with defaults (`tabletAsMain = false`, `mirrorMode = false`, `rememberLayout = true`), so existing installations keep the current safe behaviour — physical display main, extend mode. The old memberwise initializer is still available for existing call sites and tests.

## Verification performed

- `swiftc -parse` on every modified Swift file: **all pass**
- Compiled and ran a Foundation-only executable harness for the persistence layer: **12/12 checks pass**, including decoding legacy JSON, round trips, per-device isolation, and disk round trip
- Brace/paren balance and cross-file API reference checks: **pass**
- Verified `CGDisplayIsInMirrorSet` exists on macOS 10.2+ via Apple developer docs

Full app typecheck/build was **not** run: this sandbox is Linux and the Mac target needs AppKit, CoreGraphics, CGVirtualDisplay and Xcode. That step is intentionally left for later as requested.

## How to use once built

Settings → Display → **Display Layout**:

1. Turn on **Keep tablet as main display** for the broken-screen MacBook case
2. Turn on **Remember this layout** (default) so size/position are restored per tablet
3. Use **Mirror display** only if you want the same picture on both screens
4. **Apply Layout Now** applies the choices to the running stream without restarting it

After that, login + auto-start streaming should bring the tablet up as the main display with its own last-used size and arrangement.
