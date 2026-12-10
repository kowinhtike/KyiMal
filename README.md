<a id="readme-top"></a>

<div align="center">

<img src="resources/logo/kyimal-icon.png" alt="Kyi Mal" width="128"/>

<h1>Kyi Mal (ကြည့်မယ်)</h1>

<p><em>Turn your Android tablet into a second display for macOS — USB-C or wireless, <strong>with sound, and a keyboard that types into your Mac</strong></em></p>

<p>
  <img src="https://img.shields.io/github/v/release/kowinhtike/KyiMal?style=for-the-badge&label=version&color=blue" alt="Version">
  <a href="https://github.com/kowinhtike/KyiMal/blob/main/LICENSE">
    <img src="https://img.shields.io/github/license/kowinhtike/KyiMal?style=for-the-badge&color=34C759" alt="License">
  </a>
  <a href="https://github.com/kowinhtike/KyiMal/stargazers">
    <img src="https://img.shields.io/github/stars/kowinhtike/KyiMal?style=for-the-badge&color=FF9500" alt="Stars">
  </a>
</p>

![Swift](https://img.shields.io/badge/Swift-FA7343?style=for-the-badge&logo=swift&logoColor=white)
![Kotlin](https://img.shields.io/badge/Kotlin-7F52FF?style=for-the-badge&logo=kotlin&logoColor=white)
![macOS](https://img.shields.io/badge/macOS_13+-000000?style=for-the-badge&logo=apple&logoColor=white)
![Android](https://img.shields.io/badge/Android_8+-3DDC84?style=for-the-badge&logo=android&logoColor=white)

</div>

---

<div align="center">
  <img src="resources/screenshots/hero_screenshot.jpeg" alt="Kyi Mal — Mac + Android tablet as second display" width="800"/>
</div>

---

## About

**Kyi Mal (ကြည့်မယ်)** turns an Android tablet or phone into a real second display for your Mac. Use a USB-C cable for the lowest latency, or pair once over WiFi and let the tablet reconnect automatically.

It creates a true virtual display on macOS — drag windows onto the tablet like a regular monitor — and sends touch input back to the Mac. Hardware-accelerated H.265 streaming keeps the pipeline fast, and the whole project is open source under the MIT license.

Sound plays through the tablet, and the tablet's own keyboard types straight into the Mac, so a screenless MacBook with a tablet on the stand is a complete machine — no HDMI dummy plug, no remote desktop, no second keyboard.

> **Credit:** Kyi Mal is developed by **Ko Win Htike**. It is based on [Side Screen](https://github.com/tranvuongquocdat/SideScreen) by **Tran Vuong Quoc Dat**, which is MIT licensed. The original MIT notice is preserved in [LICENSE](LICENSE).

<p align="right"><a href="#readme-top">↑ Back to top</a></p>

---

## Why Kyi Mal?

Kyi Mal is a fork of Side Screen and keeps its engine — true virtual display, hardware H.265 streaming, touch input, QR pairing. On top of that it adds the parts that make a tablet usable as the **only** screen of a Mac: you hear the Mac, you type on the Mac, and you fix the Mac, all without reaching for it.

| | Side Screen (upstream) | **Kyi Mal** |
|---|:---:|:---:|
| System audio on the tablet | — | **48 kHz stereo, three output modes** |
| Type on the tablet into the Mac | — | **Any keyboard or IME, Burmese included** |
| Control the Mac from the tablet | — | **Health page, full settings editor, one-tap rescue** |
| Start a Mac that is not running the app | — | **“Wait for Mac server” wake helper** |
| Display mode | Extend / Mirror + a separate main-display switch | **One 3-way picker** — beside Mac / as main / mirror |
| Remembered display arrangement | Tablet origin only | **Every display, keyed by stable UUID** |
| Waiting display before the tablet connects | — | **Parks beside a physical screen, never steals the menu bar** |
| Picture aspect | Fills the screen | **Exact ratio, black letterbox instead of stretching** |
| Floating keyboard button | — | **Draggable, position remembered per tablet** |

Upstream is very good at getting pixels onto a tablet. Kyi Mal is aimed at the case where the tablet *is* the computer.

<p align="right"><a href="#readme-top">↑ Back to top</a></p>

---

## Features

- **System sound on the tablet** — the Mac's system audio is captured with ScreenCaptureKit and streamed as 48 kHz stereo, so the tablet is a real second display with sound. Pick **Tablet only** (Mac speakers muted while the tablet is connected), **Mac only** (no audio capture at all) or **Both**. Microphone audio is never captured.
- **Type on the tablet, type on the Mac** — a floating keyboard button hands the tablet's own keyboard to whatever Mac text field has the cursor. Taps, autocorrect, paste and **Burmese composing** all work, because the text is injected as Unicode rather than key codes. The Mac replaces exactly the text it typed last time, so characters are never duplicated or left behind; apps that hide their text from Accessibility fall back to a safe mode.
- **USB-C or wireless** — USB-C sets up `adb reverse` automatically; wireless pairs once with a QR code and auto-reconnects.
- **True virtual display** — choose **Extend beside Mac**, **Extend as main**, or **Mirror a display** from one Display mode picker on the Mac or in the Android remote editor.
- **Safe waiting display** — if the server starts before the tablet connects, the virtual display parks beside a physical screen instead of stealing the menu bar, Dock and new windows. The saved tablet-as-main layout applies only after a real client connects.
- **Remembered arrangement** — where each physical display sits is saved too, so an order you set in System Settings survives a server restart instead of being recomputed in hot-plug order.
- **Follow tablet position** — lay the tablet flat for a wide display, stand it upright for a tall one. The Mac reshapes the virtual display, restarts the server and the tablet reconnects automatically. Both sides must opt in.
- **Quick setup** — one tap to choose Sharp text, Light, Gaming or full Customize. The selected preset is remembered per tablet.
- **Touch input** — taps, scrolling, drag, long-press (= right-click) and two-finger gestures work on the virtual display.
- **HiDPI (Retina)** — render at 2× for sharp text on high-resolution tablets.
- **Gaming Boost** — 120 Hz, 1000 Mbps and ultra-low latency encoding.
- **Headless / portable Mac** — fresh installs register the login item and auto-start the server (Screen Recording is requested once on the first launch), so the app and stream come back after a reboot without touching the Mac. Then use the tablet as the only screen. The Android **Mac** page reports health and applies a rescue preset without clicking on the Mac.
- **Per-tablet memory** — resolution, layout, orientation, connection mode and settings are restored on reconnect.

<p align="right"><a href="#readme-top">↑ Back to top</a></p>

---

## Requirements

| | macOS host | Android client |
|---|---|---|
| OS | macOS 13 (Ventura)+ | Android 8.0 (API 26)+ |
| Hardware | Apple Silicon or Intel | H.265 hardware decoder |
| USB mode | USB-C port + `adb` (`brew install android-platform-tools`) | USB-C cable + USB debugging enabled |
| Wireless mode | Same WiFi network as the tablet (5 GHz recommended) | Camera for QR scanning |

---

## Installation

- **macOS**: download a `.dmg` from [Releases](https://github.com/kowinhtike/KyiMal/releases), open it and drag `KyiMal.app` to Applications.
- **Android**: install the client APK from [Releases](https://github.com/kowinhtike/KyiMal/releases). For a separate daily build, use the debug APK (`applicationId` ends in `.debug`).

> The local Mac build is ad-hoc signed; if macOS says the app is damaged, run
> `sudo xattr -dr com.apple.quarantine /Applications/KyiMal.app` once.

### Build from source

```bash
git clone https://github.com/kowinhtike/KyiMal.git
cd KyiMal

# macOS (local ad-hoc build, Sparkle auto-update disabled)
PATH=/tmp/sidescreen-swift-shim:$PATH bash scripts/build_local.sh

# Android
export ANDROID_HOME=/Volumes/LEGION_SSD/Work_Sdk/Library/Android/sdk
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
cd AndroidClient && ./gradlew assembleDebug
```

<p align="right"><a href="#readme-top">↑ Back to top</a></p>

---

## Usage

### USB mode

1. Connect the tablet to the Mac with USB-C.
2. Launch **Kyi Mal** on the Mac; port forwarding is set up automatically.
3. Open **Kyi Mal** on the tablet and stay on the **USB** tab — it connects automatically and retries until the Mac server is ready. Manual **Connect** appears only if auto-reconnect is turned off.
4. Drag windows to the new display.

### Wireless mode

1. Launch **Kyi Mal** on the Mac, open the **Wireless** tab and show the QR code.
2. Open **Kyi Mal** on the tablet, switch to **Wireless**, tap **Scan QR Code** and scan it.
3. The tablet remembers the Mac and reconnects on future launches.

Use 5 GHz WiFi when possible. To revoke a tablet, use **Reset Token (forget all)** on the Mac and pair again.

### Follow tablet position

Turn on **Follow tablet position** in Mac Settings → Display and in the Android settings switch. When you rotate the tablet, the Mac changes the virtual display between landscape and portrait and the stream comes back automatically.

### Waiting before a tablet connects

If the Mac server starts first — after a reboot, or in Wireless mode before the Android app is opened — the virtual display stays parked beside the physical display. Your saved Extend/Mirror setting and tablet-as-main choice are untouched; once a tablet connects, the saved layout is applied. When it disconnects, the physical display becomes main again. On a truly headless Mac with no physical screen, the virtual display remains main so there is still somewhere to put windows.

The saved layout includes every online display's position, keyed by its stable display UUID. Reordering the tablet, monitor and MacBook in System Settings while streaming is remembered and restored after a server restart; the parked waiting position is never saved over it.

### Display mode

`Extend beside Mac` makes the tablet a second desktop while the menu bar and Dock stay on the Mac. `Extend as main` moves the menu bar and Dock to the tablet — useful for a screenless MacBook. `Mirror a display` copies the chosen panel. The same three choices appear in Mac Settings → Display Layout and in the Android **Mac** editor; switching between the two Extend choices is applied live without a server restart.

The tablet shows the stream at its exact aspect ratio. If the chosen Mac resolution does not match the tablet panel, the unused space is left black instead of stretching the picture. For a full-screen picture with no bars, choose a Mac resolution with the same ratio as the tablet (for example `1920x1200` on a 16:10 tablet).

### Sound

Open Mac Settings → **General** → **Audio Control** → *Audio Output* and choose a mode:

| Mode | What happens |
|---|---|
| **Tablet only** (default) | The Mac's system audio is streamed to the tablet and the Mac speakers are muted while an audio-capable tablet is connected. |
| **Mac only** | Audio capture is not started at all — no conversion, no packets. Best for screen-only use. |
| **Both** | Audio is streamed to the tablet and also plays on the Mac. |

The Mac volume is restored on disconnect, stop or quit. Only the system mix is captured — never the microphone.

### Typing from the tablet

1. Connect the tablet. The floating keyboard button group shows three chips from the start: the **keyboard icon** for the tablet's own keyboard, **⌘** for the modifier panel, and the gray **⌨** for the full floating keyboard. Tap the one you want — only that keyboard opens; the others stay closed.
2. With the **keyboard icon** selected, tap the Mac text field you want to type into — the tablet's own keyboard now sends everything to it: letters, numbers, emoji, autocorrect, paste and composed scripts such as Burmese.
3. Tap the active chip again to stop. Drag the group anywhere you like; its position is remembered per tablet.
4. Need modifiers? Tap the **⌘** chip beside the keyboard icon to open the key panel: `⇧ tab ⌃ ⌥ ⌘ esc`, a row of arrows `← ↑ ↓ →`, a row of `⏎ space ⌫ ⌦ ⇤ ⇥`, and one-tap `⌘C ⌘V ⌘Z ⌘A ⌘Tab`. A latched modifier applies to the next key (⇧← selects text, ⌥← jumps a word, ⌘← goes to the start of the line). The panel is hidden by default and hides again when you stop typing; drag it by any empty part of its background, or by a key, to move it.
5. For a Mac lock screen, password field or any app that hides its text from Accessibility, tap the gray **⌨** chip in the keyboard button group (or **keys** in the panel) for a full floating Mac keyboard: QWERTY letters, digits, punctuation, the four modifiers, Space, Return, deletes, Home/End and arrows. Every key is a real Mac key press, so it behaves just like a physical keyboard. Drag it anywhere and it remembers the position. Burmese and emoji still come from the tablet's own keyboard — the floating keyboard is the reliable fallback for secure fields, not a replacement for the IME.
6. Tap **more** in the panel to search Mac-wide commands: **Spotlight** (`⌘Space`), **System settings** (`⌘,`), Find, New/Close/Minimize/Hide/Quit window, **Screenshot** (`⌘⇧4`), **Lock screen** (`⌃⌘Q`), **Force quit** (`⌥⌘Esc`) and the App switcher. These are ordinary Mac shortcuts sent from the tablet, so they work without a keyboard even when the Mac has no visible screen. The tablet keyboard returns to the Mac field when the list closes.

The Mac types with Unicode injection, so any script works even when the Mac's own keyboard layout is different. When the focused Mac app exposes its text through Accessibility, Kyi Mal selects exactly the text it typed last time and replaces it — nothing is duplicated. In apps that hide their text, it uses a backspace-based fallback instead. Control keys (Return, Tab, Esc, arrows, Backspace on an empty line) are forwarded as real key presses, and typing after an arrow inserts at the new cursor position instead of retyping the word.

### Screenless Mac rescue

Once connected, open Android settings → **Mac**. The page shows the Mac's live health (permissions, server, USB bridge, stream, audio and last error). Tap **Apply rescue setup** to enable auto-start at login, USB startup, tablet-as-main, follow-tablet position, touch, tablet-only sound and the Sharp text preset in one command. The Mac restarts the stream once; after that, launching the app on the Mac is the only required action.

The same page also carries a full remote settings editor. Values follow the Mac until you change them; tap **Apply to Mac** to send the edited preset, display shape, layout, streaming, audio, connection mode and startup settings. The Mac stays the source of truth for display arrangement: **Connection mode** changes the active USB/Wireless transport immediately, while **Startup mode** only decides which transport is used after the next login. A connection-mode change flushes the health acknowledgement first, then restarts the server by itself, so there is no manual restart button to find on a screenless Mac. Shape and layout changes also cause one restart, while bitrate/quality changes are applied live. Port and pairing tokens are intentionally not editable from here.

When the Mac app is not running, use **Wait for Mac server** instead of guessing at the Mac. The first app launch asks for Screen Recording once, installs a tiny loopback-only wake helper and starts the server, so the tablet can cache its token from the health snapshot (**Apply rescue setup** also refreshes the helper). The helper launches Kyi Mal when it receives that token through `adb reverse`; auto-start brings the server up and the tablet reconnects. If the app is already running with a stopped server, reopening it through the helper also starts the server. The button is available on the Android Mac page and directly on the local home panel, so it remains reachable while the Mac server is stopped. A connected tablet instead sends a blind-safe start-server command (wire type 26) to the running app.

---

## Quick setup presets

| Preset | Frame rate | Quality | Bitrate | Notes |
|---|---:|---|---:|---|
| Sharp text | 60 Hz | Medium | 1000 Mbps | Recommended for reading and general use |
| Light | 60 Hz | Ultra Low | 300 Mbps | Lower bandwidth |
| Gaming | 120 Hz | Ultra Low | 1000 Mbps | Enables Gaming Boost |
| Customize | — | — | — | Tune every setting yourself |

Resolution and orientation are controlled by the display-shape controls above the presets. Changing a preset-controlled detail switches that tablet to Customize.

---

## Troubleshooting

- **Screen Recording permission** — grant it in System Settings → Privacy & Security → Screen Recording.
- **Typing from the tablet does nothing** — grant **Accessibility** in System Settings → Privacy & Security → Accessibility. Kyi Mal injects keystrokes, which macOS blocks without it. Tap the field on the Mac first so it has the cursor.
- **No sound on the tablet** — check Mac Settings → General → Audio Control is not **Mac only**, and raise the tablet's media volume. In **Tablet only** mode the Mac speakers are intentionally silent.
- **Connection refused** — ensure `adb` is installed and USB debugging is enabled.
- **High latency** — lower resolution or frame rate; use 5 GHz WiFi for wireless mode.
- **Black tablet when an app is fullscreen** — enable **Displays have separate Spaces** in Mission Control settings, then log out and back in.
- **Virtual display missing** — grant Screen Recording permission and restart the app.

<p align="right"><a href="#readme-top">↑ Back to top</a></p>

---

## Contributing

Issues and pull requests are welcome at [github.com/kowinhtike/KyiMal](https://github.com/kowinhtike/KyiMal).

---

## Credits

- **Developed by Ko Win Htike** — Kyi Mal fork (2026).
- **Based on Side Screen** by Tran Vuong Quoc Dat — [upstream repository](https://github.com/tranvuongquocdat/SideScreen), MIT licensed.

---

## License

[MIT License](LICENSE) — free for personal and commercial use. The original Side Screen copyright notice is preserved.

<div align="center">

Developed by **Ko Win Htike** · Based on Side Screen by **Tran Vuong Quoc Dat** (MIT)

[Report Bug](https://github.com/kowinhtike/KyiMal/issues) · [Source](https://github.com/kowinhtike/KyiMal)

</div>
