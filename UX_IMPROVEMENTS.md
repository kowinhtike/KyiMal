# UX pass — zero-touch startup for a broken-screen Mac

## Problems found in the code

| # | Finding | Evidence |
|---|---|---|
| 1 | **Android never auto-connects.** Even with a cached pairing the user must tap Reconnect; USB always requires tapping Connect. | `WirelessTabController.show()` comment: "No auto-connect: even when a cached pairing exists, the user must press the Reconnect button" |
| 2 | **Auto-start on the Mac has no retry.** If permission detection or capture fails once at launch, it logs and gives up — nobody can click Retry on a display-less Mac. | `AppDelegate.applicationDidFinishLaunching`: single `checkPermissions()` → `startServer()` pass |
| 3 | **Headless setup needs three separate toggles** in two different panes (Launch at Login, Auto-start, Startup mode), plus the new layout options. | `SettingsWindow` Startup and Display Layout sections |
| 4 | **A failed auto-connect left a spinner** with no way back to idle in the original code paths. | `WirelessTabController` state machine |

## Changes made

### Mac (works with the Play Store APK)

- **One-Tap Headless Setup** button in Display → Display Layout. Sets Launch at Login, Auto-start, startup mode, `tabletAsMain`, `rememberLayout`, registers the login item, and starts the server immediately.
- **Auto-start retries 4 times** at 5-second intervals so a still-settling permission/capture pipeline can come up on its own.

### Android (requires a custom APK — see note)

- New **Auto-connect on launch** switch in the tablet's Settings dialog.
- On app launch, after a 1.2 s delay, connects automatically in the remembered mode:
  - Wireless: uses the cached pairing (host, port, token, Mac name)
  - USB: connects to `127.0.0.1` on the saved port
- **Retries 4 times** with 6-second gaps, so a Mac that is still booting can finish starting its server.
- Error dialogs and error-state transitions are suppressed during background retries; after the retries end the UI returns to a usable idle state instead of a spinner.
- Tab switching still does **not** auto-connect (the original reason auto-connect was removed) — opt-in happens only at app launch.

## Important tradeoff

The Android changes live in the APK. **The Play Store APK does not have them.** For the full zero-touch flow you will need to build and sideload a custom APK later; the Mac-only improvements above already work with the Play Store app.

## Resulting flow

1. Mac boots → login item starts Kyi Mal → auto-start serves the virtual display, tablet kept as main with its remembered size/arrangement.
2. Tablet app opens (or is already running) → auto-connect joins the stream after ~1 s, retrying while the Mac finishes booting.
3. No clicks, no keyboard, no working Mac screen required after the one-time setup.
