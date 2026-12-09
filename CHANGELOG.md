# Changelog

All notable changes to Kyi Mal will be documented here.

Kyi Mal is a fork of [Side Screen](https://github.com/tranvuongquocdat/SideScreen) by Tran Vuong Quoc Dat (MIT). The upstream project's earlier release history remains available in the [upstream changelog](https://github.com/tranvuongquocdat/SideScreen/blob/main/CHANGELOG.md).

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

### Added
- **Follow tablet position (opt-in).** Lay the tablet flat for a wide display or stand it upright for a tall one. The Mac reshapes the virtual display, restarts the server and the existing auto-reconnect brings the stream back. Both the Mac toggle and the Android switch must be on; the APK and DMG must be used together (new wire message).
- **Quick setup presets on the Mac.** Sharp text (60 Hz / Medium / 1000 Mbps), Light (60 Hz / Ultra Low / 300 Mbps), Gaming (120 Hz + Gaming Boost) and Customize. The chosen preset and its values are saved per tablet and restored on reconnect.
- **Cleaner Display settings.** Detailed resolution, orientation, layout, frame-rate and streaming controls appear only after choosing Customize. Other presets show a compact Current setup card.
- **Persisted display layout.** Tablet-as-main, mirror/extend and arrangement are remembered per tablet and restored on every connect, including auto-start after login.
- **Headless UX.** One-Tap Headless Setup configures login, auto-start and layout in one action. Android has an opt-in auto-connect on launch with retries.
- **Audio output modes on the Mac.** Choose **Tablet only** (default), **Mac only**, or **Both**. Tablet only streams system audio and mutes the Mac speakers while an audio-capable tablet is connected; Mac only stops the audio capture stream entirely, so a screen-only session does no audio capture, conversion or packet sending; Both streams without muting the Mac. A separate ScreenCaptureKit stream is used, and microphone audio is never included.
- **Mac health page on Android.** The settings dialog now has a **Mac** page showing app state, permissions, server/port/USB bridge, connected tablet, display shape, pipeline stats, audio state and the last error. A status-capable tablet opts in with wire type 22; the Mac sends JSON snapshots on type 23 every 3 seconds.
- **One-command rescue setup.** The Mac page's **Apply rescue setup** button sends wire type 24. The Mac then enables auto-start at login, USB startup mode, tablet-as-main, follow-tablet position, touch, tablet-only audio and the 60 Hz / Medium / 1000 Mbps preset in one go, and restarts the stream once. All of it is saved to the active tablet's profile.
- **Remote settings editor.** The Android Mac page now mirrors the Mac's editable settings from the type-23 snapshot and sends changes back with wire type 25. Preset, resolution, rotation, refresh rate, bitrate, quality, audio output, startup connection, auto-start, HiDPI, Gaming Boost, follow-position, touch, layout and flippable display controls can all be changed without touching the Mac. The command carries a four-byte high-bit length prefix so TCP fragmentation cannot truncate the JSON. Dropdown values render in readable white text both before and after opening the list (the expanded rows use a dark background), and off/disabled switches use a grey track. Port and pairing tokens stay excluded so the control connection cannot be dropped by the editor itself.
- **Super connect.** A loopback wake helper accepts a one-line token command over `adb reverse` and launches Kyi Mal on a Mac that is not running the app at all. It is installed automatically on the first app launch and is also refreshed by **Apply rescue setup**. The Android Mac page and the local home panel both have a **Super connect** button; it sends wire type 26 when a server connection is already live, otherwise it sends the cached wake token to the helper. Auto-start then brings the server up and the tablet reconnects. The helper is loopback-only and accepts no arbitrary commands.

### Changed
- **Blind-safe unattended start.** Auto-start and remote rescue no longer raise the Mac's Start Server or permission dialogs; failures are reported through the Android health page instead of waiting for a click on a screenless Mac. Fresh installs now default to auto-start on, register the login item silently on the first launch, and request Screen Recording once on that first launch; later launches stay blind-safe. After a reboot the app therefore comes back by itself and auto-connect needs no tablet-side action. Existing saved choices, including an explicit off, are preserved.
- **Simpler settings layout.** The Connection tab is gone; its port and wireless pairing settings now sit at the bottom of General under a short Connection label. On the Android home panel the USB **Connect** button is now hidden while auto-reconnect is on (it already retries every 3 s); Wi-Fi keeps its own Reconnect/pairing controls, and manual Connect returns when auto-reconnect is off. The wake button is now labelled **Wait for Mac server** instead of **Super connect**.
- **Lower streamed audio latency.** The Android AudioTrack buffer was reduced from roughly 100 ms to about 20 ms, the PCM queue from 16 blocks to 3, and low-latency performance mode is enabled. TCP already runs with no-delay.
- **Project identity.** The app is now Kyi Mal (ကြည့်မယ်), developed by Ko Win Htike. Upstream Side Screen remains credited under the MIT license.
- **Local Mac builds use the Kyi Mal name.** DMGs are named `KyiMal-<version>-local.dmg` and `KyiMal-<version>-debug.dmg`. Bundle identifiers, Android package names, the QR scheme and service names are unchanged so existing settings and permissions carry over.

### Fixed
- **HyperOS orientation reporting.** Tablet orientation now uses the live display aspect ratio instead of `Display.Mode.physicalWidth/Height`, which some HyperOS builds report in the current orientation.
- **Settings window can be dragged again.** The full-window blur view was swallowing mouse-downs; it no longer intercepts hit-testing, and the top band is now a native drag handle.
- **Audio playback survives reconnects.** The Android AudioTrack is now released on its writer coroutine instead of the UI thread, avoiding “Unable to retrieve AudioTrack pointer” during disconnect/reconnect.
- **No doubled audio on the Mac.** In Tablet only mode the Mac output is muted only while an audio-capable tablet is connected, and the original volume is restored on disconnect, stop, quit, or output-device change. ScreenCaptureKit captures the system mix before the output fader, so muting the speakers does not silence the stream.
- **Quiet auto-reconnect on Android.** While the Mac server is not running, `adb reverse` still accepts the local socket, so the app used to switch to the streaming UI and immediately tear it down every 3 seconds. A connection now counts as ready only after displayConfig arrives; until then the home screen stays put and a throttled “Mac server not ready — retrying…” toast explains what is happening. The connection checklist no longer opens its own probe socket while auto-reconnect is on, so it cannot steal the Mac's single client slot.
- **Super connect actually starts the server.** The wake helper used to be installed only from the Android Mac page, which is unreachable once the server is stopped, and its `open -a` did nothing when the app was already running with a stopped server. The helper is now installed on app launch, reopening the running app starts the server when auto-start is on, and the retry toast is suppressed briefly so the wake result stays readable. The helper no longer spawns `adb` on every listener loop — the app installs the wake-port reverse rule once at launch, which also removes a startup stall caused by competing ADB probes. When no wake token has been cached yet, Android now says to launch Kyi Mal on the Mac and grant Screen Recording once instead of pointing at an unreachable settings page.

---

[Unreleased]: https://github.com/kowinhtike/KyiMal/compare/main...HEAD
