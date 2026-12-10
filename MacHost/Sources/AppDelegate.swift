import Cocoa
import SwiftUI
import Combine
import ApplicationServices
import os.log
@preconcurrency import ScreenCaptureKit

// Debug file logger - writes to /tmp/sidescreen.log
func debugLog(_ message: String) {
    let timestamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
    let line = "[\(timestamp)] \(message)\n"
    print(message)
    if let data = line.data(using: .utf8) {
        let url = URL(fileURLWithPath: "/tmp/sidescreen.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            try? data.write(to: url)
        }
    }
}

// MARK: - Gesture State Machine

enum GestureState {
    case idle
    case pending          // Touch down, waiting to determine gesture
    case scrolling        // 1-finger scroll
    case longPressReady   // Long press detected, waiting for drag or release
    case dragging         // Long press + drag (left mouse drag)
    case twoFingerScroll  // 2-finger scroll
    case pinching         // Pinch zoom
}

struct GestureThresholds {
    static let tapMaxDistance: CGFloat = 15
    static let tapMaxTime: UInt64 = 250_000_000       // 250ms
    static let doubleTapMaxTime: UInt64 = 400_000_000  // 400ms
    static let doubleTapMaxDistance: CGFloat = 20
    static let longPressTime: UInt64 = 500_000_000     // 500ms
    static let scrollSensitivity: CGFloat = 1.2
    static let pinchMinDistance: CGFloat = 20
    static let minTouchInterval: UInt64 = 8_000_000    // ~120Hz
}

class AppDelegate: NSObject, NSApplicationDelegate {
    var streamingServer: StreamingServer?
    var screenCapture: ScreenCapture?
    /// Independent audio-only SCStream. Nil whenever the audio toggle is off
    /// or the server is stopped, so screen-only sessions do no audio work.
    var audioCapture: AudioCapture?
    var virtualDisplayManager: VirtualDisplayManager?
    var settings = DisplaySettings()
    var settingsWindow: SettingsWindowController?
    var statusItem: NSStatusItem?
    let pairedDeviceStore = PairedDeviceStore()
    let deviceProfileStore = DeviceProfileStore()
    /// Profile key of the tablet currently streaming (nil when none, or when
    /// it is an older USB app that does not identify itself).
    private var activeProfileKey: String?
    /// True while prepareProfile copies a profile into `settings` and rebuilds
    /// the display: the observers that would restart the server or push a
    /// display config early stand down, the switch does that work itself.
    private var isSwitchingProfile = false
    /// True while a tablet-reported orientation is being installed, so the
    /// ordinary transform observer does not push a display config for the old
    /// display just before the restart rebuilds it.
    private var isApplyingTabletOrientation = false
    /// Name of the wireless device currently streaming (nil when no wireless client is active).
    /// Used to roll its `lastConnected` timestamp forward every status refresh tick so the UI
    /// shows "just now" while connected and freezes at the disconnect moment afterward.
    private var currentWirelessDevice: String?
    private var cancellables = Set<AnyCancellable>()
    private var permissionCheckTimer: Timer?
    private var statusRefreshTimer: Timer?
    /// Reentrancy latch for startServer() — a second Start (double-clicked menu
    /// item, auto-start racing a manual click) must not build a second virtual
    /// display / server. Main-actor confined.
    private var isStartingServer = false
    /// Most recent failure a headless tablet should see in its health page.
    /// Never shown as a modal when the Mac has no usable screen.
    private var lastRuntimeError: String?
    /// Latest health JSON, refreshed on the main actor every status tick.
    /// The server reads this on its network queue, so it never has to cross
    /// actors — important on a headless Mac where a blocked main thread would
    /// freeze the only app the user can start.
    private var cachedMacStatusJSON: Data?
    private let statusCacheLock = NSLock()
    /// The effective refresh rate the running pipeline was built with — lets
    /// the refresh-rate observer skip restarts that would change nothing.
    private var lastAppliedRefreshRate: Int?
    /// Physical display being copied in touch-display mode. Nil in the normal
    /// virtual-display flow.
    /// Mode the running server was built for.
    private var runningMirrorMode: Bool?
    var isDaemonMode = false // Deprecated: keeping variable for ABI compatibility but unused

    func applicationDidFinishLaunching(_ notification: Notification) {
        print("✅ App launched")

        // Create menu bar item
        setupMenuBar()

        // Setup settings window
        setupSettingsWindow()

        // Setup settings observers
        setupSettingsObservers()

        // A screenless Mac gets exactly one action: launch the app. Install the
        // loopback wake helper on that first launch so a later Super connect
        // can bring the app back without any further Mac interaction.
        if #available(macOS 13.0, *) {
            do {
                try WakeHelperManager.shared.install()
                debugLog("Wake helper ready on port \(WakeHelperManager.shared.info().port)")
            } catch {
                debugLog("Wake helper install failed: \(error.localizedDescription)")
            }
        }

        // A screenless Mac must survive a reboot with no tablet-side rescue.
        // Register the login item once on the first launch; main-app login
        // items via SMAppService are silent. Existing user choices are kept.
        if #available(macOS 13.0, *) {
            let loginKey = "SideScreen_didConfigureLoginItem"
            if UserDefaults.standard.object(forKey: loginKey) as? Bool != true {
                UserDefaults.standard.set(true, forKey: loginKey)
                do {
                    try DaemonManager.shared.enable()
                    debugLog("Login item enabled on first launch: \(DaemonManager.shared.isEnabled)")
                } catch {
                    debugLog("Could not enable login item on first launch: \(error.localizedDescription)")
                    if lastRuntimeError == nil {
                        lastRuntimeError = "Could not enable Launch at Login on the Mac"
                    }
                }
            }
        }

        // Check permissions. A blind auto-start must not raise a system modal
        // nobody can answer — the tablet will report the permission in health.
        Task {
            // A fresh install now auto-starts, so it must ask for Screen
            // Recording once — otherwise auto-start silently fails. Later
            // launches stay blind-safe even with auto-start enabled.
            let firstRunKey = "SideScreen_didRequestInitialPermissions"
            let isFirstRun = UserDefaults.standard.object(forKey: firstRunKey) as? Bool != true
            if isFirstRun {
                UserDefaults.standard.set(true, forKey: firstRunKey)
            }
            let mayPrompt = isFirstRun || !settings.autoStartStreamingOnLaunch
            await checkPermissions(requestPrompt: mayPrompt)
        }

        // Periodic status refresh for the per-mode checklist (ADB / WiFi / Listening IP).
        statusRefreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshStatusIndicators()
            }
        }
        // Initial refresh so the UI isn't blank for 2 seconds.
        Task { @MainActor in
            refreshStatusIndicators()
        }

        if #available(macOS 13.0, *) {
            if DaemonManager.shared.isEnabled {
                print("🚀 Launch at Login is enabled - starting silently in background")
                // Do not show settings window automatically.
                // applicationShouldHandleReopen will show it if the user manually launched the app.
            } else {
                showSettings()
            }
        } else {
            showSettings()
        }

        // Declarative auto-start (no Mac interaction): start the server in the
        // chosen Startup mode if enabled. No blocking permission modal here —
        // it cannot be acted on when the Mac is headless.
        if settings.autoStartStreamingOnLaunch {
            settings.connectionMode = settings.startupMode
            Task {
                // Nobody can click Retry on a display-less Mac. Give permission
                // detection and the capture pipeline a few attempts to settle.
                for attempt in 0..<4 {
                    await self.checkPermissions(requestPrompt: false)
                    if self.settings.hasScreenRecordingPermission {
                        await self.startServer(showPermissionPrompt: false)
                        if self.settings.isRunning { break }
                    }
                    debugLog("Auto-start attempt \(attempt + 1) did not come up")
                    if attempt < 3 { try? await Task.sleep(nanoseconds: 5_000_000_000) }
                }
                if !self.settings.isRunning {
                    self.lastRuntimeError = "Auto-start failed — check Screen Recording permission on the Mac"
                    debugLog("Auto-start failed after 4 attempts — check Screen Recording permission")
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showSettings()
        }
        // Super connect ends in `open -a`. That wakes a stopped app, but when
        // the app is already running with a stopped server it only reopens the
        // window. Start the server here too so both paths behave the same.
        if settings.autoStartStreamingOnLaunch && !settings.isRunning {
            debugLog("Reopen requested — starting server for Super connect")
            Task { @MainActor in
                await self.checkPermissions(requestPrompt: false)
                await self.startServer(showPermissionPrompt: false)
                self.storeMacStatusJSON(self.macStatusData())
                self.streamingServer?.refreshMacStatusSnapshot()
            }
        }
        return true
    }

    @MainActor
    private func refreshStatusIndicators() {
        settings.adbInstalled = StatusDetector.adbInstalled()
        settings.wifiConnected = StatusDetector.wifiReachable()
        settings.listeningAddress = LANAddressResolver.primaryIPv4()

        // "Displays have separate Spaces" off → any fullscreen app blanks the
        // virtual display (#50). Nothing we can do about it from capture side;
        // surface it so the user knows why the tablet went black.
        let separateSpaces = NSScreen.screensHaveSeparateSpaces
        if separateSpaces != settings.displaysHaveSeparateSpaces {
            settings.displaysHaveSeparateSpaces = separateSpaces
            if !separateSpaces {
                debugLog("WARNING: 'Displays have separate Spaces' is OFF — fullscreen apps on the Mac will blank the tablet (#50)")
            }
        }

        // While a wireless client is actively streaming, keep its lastConnected
        // rolling forward so the UI shows "just now". On disconnect, the
        // onClientDisconnected handler clears currentWirelessDevice — from that
        // point lastConnected stays frozen at the disconnect moment, so the
        // "X minutes ago" label counts up correctly.
        if let name = currentWirelessDevice {
            pairedDeviceStore.upsert(name: name, lastConnected: Date())
        }

        let port = Int(settings.port)
        Task.detached { [weak self] in
            let devices = StatusDetector.usbDevices()
            // Every attached device needs its own reverse (see setupADBReverse).
            let reverseOK = !devices.isEmpty
                && devices.allSatisfy { StatusDetector.adbReverseConfigured(port: port, serial: $0) }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                
                let isConnected = !devices.isEmpty

                self.settings.usbDeviceConnected = isConnected
                self.settings.adbReverseConfigured = reverseOK

                // Self-healing USB bridge (level-triggered, not edge-triggered):
                // whenever we are in USB mode with the server running and a
                // device present but adb reverse missing, (re)establish it.
                // Covers replug, adb-server restart, etc. The server lifecycle
                // is NOT tied to device events — it stays up and the tablet
                // reconnects via its own connect button.
                if self.settings.connectionMode == .usb
                    && isConnected
                    && self.settings.isRunning
                    && !reverseOK {
                    debugLog("🔌 USB bridge missing while running — (re)establishing adb reverse")
                    Task { await self.setupADBReverse() }
                }
            }
        }

        storeMacStatusJSON(macStatusData())
    }

    @MainActor
    private func handleConnectionModeChange(
        to mode: ConnectionMode,
        showPermissionPrompt: Bool = true
    ) async {
        debugLog("Connection mode changed to: \(mode.rawValue)")
        // Disconnect any active client immediately (per spec §6 / fix #2).
        let wasRunning = settings.isRunning
        if wasRunning {
            stopServer()
        }
        if mode == .wireless {
            // Generate token if missing; the QR will reflect it.
            _ = WirelessAuth.loadOrCreate()
        }
        if wasRunning {
            // A remote switch is blind-safe: no modal can be answered on a
            // screenless Mac, so errors go to the health snapshot instead.
            await startServer(showPermissionPrompt: showPermissionPrompt)
        }
    }

    /// Check permissions on demand (called when settings window opens or manually)
    func refreshPermissions() {
        Task {
            await checkPermissions()
        }
    }

    func setupSettingsObservers() {
        // Observer cho gaming boost changes
        settings.$gamingBoost
            .dropFirst() // Skip initial value
            .sink { [weak self] gamingBoost in
                guard let self = self, self.settings.isRunning else { return }
                print("🎮 Gaming Boost \(gamingBoost ? "ENABLED" : "DISABLED")")
                self.screenCapture?.updateEncoderSettings(
                    bitrateMbps: self.settings.effectiveBitrate,
                    quality: self.settings.effectiveQuality,
                    gamingBoost: gamingBoost
                )
            }
            .store(in: &cancellables)

        // Observer cho bitrate/quality changes (chỉ khi không gaming boost)
        Publishers.CombineLatest(settings.$bitrate, settings.$quality)
            .dropFirst()
            .sink { [weak self] bitrate, quality in
                guard let self = self, self.settings.isRunning, !self.settings.gamingBoost else { return }
                print("⚙️ Settings updated: \(bitrate)Mbps, \(quality)")
                self.screenCapture?.updateEncoderSettings(
                    bitrateMbps: bitrate,
                    quality: quality,
                    gamingBoost: false
                )
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(settings.$rotation, settings.$flipHorizontal, settings.$flipVertical)
            .dropFirst()
            .sink { [weak self] rotation, flipHorizontal, flipVertical in
                // A profile switch sends the config itself, once the codec is known.
                guard let self = self, self.settings.isRunning, !self.isSwitchingProfile,
                      !self.isApplyingTabletOrientation else { return }
                print("🔄 Display transform changed: \(rotation)°, h=\(flipHorizontal), v=\(flipVertical)")
                self.streamingServer?.updateDisplayTransform(rotation: rotation, flipHorizontal: flipHorizontal, flipVertical: flipVertical)
            }
            .store(in: &cancellables)

        // Opt-in flag only: the tablet needs to know it may follow its sensor.
        // No display rebuild here — the next physical turn is what restarts.
        settings.$dynamicOrientation
            .dropFirst()
            .sink { [weak self] enabled in
                self?.streamingServer?.setDynamicOrientation(enabled)
            }
            .store(in: &cancellables)

        // Observer cho touch enable/disable - propagate to streaming server so
        // incoming touch frames from the client are dropped early when off.
        settings.$touchEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                self?.streamingServer?.touchEnabled = enabled
            }
            .store(in: &cancellables)

        // Observer cho connection mode changes — restart server with new auth/ADB policy.
        settings.$connectionMode
            .dropFirst()
            .sink { [weak self] mode in
                guard let self = self, !self.isSwitchingProfile else { return }
                Task { @MainActor in
                    await self.handleConnectionModeChange(to: mode)
                }
            }
            .store(in: &cancellables)

        // Observer cho resolution changes — the virtual display is created at
        // server start, so a new resolution (list row or custom Apply) needs a
        // stop/start cycle to take effect, same as a connection-mode change.
        // Without this, changing resolution mid-run silently did nothing.
        settings.$resolution
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] resolution in
                guard let self = self, !self.isSwitchingProfile else { return }
                self.restartRunningServer(reason: "Resolution changed to \(resolution)")
            }
            .store(in: &cancellables)

        // Refresh rate shapes the virtual display mode AND the capture
        // interval, so it needs the same rebuild as a resolution change.
        // Debounced: the custom-FPS slider (issue #41) emits continuously
        // while dragging — restart once the value settles. The effective-rate
        // guard skips no-op restarts (drag ends back on the applied value, or
        // Gaming Boost is pinning the rate to 120).
        settings.$refreshRate
            .dropFirst()
            .removeDuplicates()
            .debounce(for: .seconds(1.2), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, !self.isSwitchingProfile else { return }
                Task { @MainActor in
                    let effective = self.settings.effectiveRefreshRate
                    guard effective != self.lastAppliedRefreshRate else { return }
                    self.restartRunningServer(reason: "Refresh rate changed to \(effective) Hz")
                }
            }
            .store(in: &cancellables)

        // Switching between Extend and Mirror changes the display topology,
        // so it needs a full server restart. Moving the main slot within
        // Extend is only a layout change and is applied live instead.
        settings.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.settings.isRunning, !self.isSwitchingProfile else { return }
                guard let running = self.runningMirrorMode,
                      running != self.settings.displayMode.isMirror else { return }
                self.restartRunningServer(reason: "Display mode changed to \(self.settings.displayMode.label)")
            }
            .store(in: &cancellables)

        // Every settings change lands in the profile it belongs to (see
        // syncCurrentProfile). objectWillChange fires before the new value is
        // stored; the debounce reads it after.
        settings.objectWillChange
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncCurrentProfile()
            }
            .store(in: &cancellables)
    }

    /// Stop-and-restart the server to rebuild the virtual display and capture
    /// pipeline. No-op while stopped.
    private func restartRunningServer(reason: String) {
        Task { @MainActor in
            guard self.settings.isRunning else { return }
            debugLog("\(reason) — restarting server to rebuild virtual display")
            self.stopServer()
            await self.startServer(showPermissionPrompt: false)
        }
    }

    /// Build one JSON snapshot for the tablet's Mac page. Always called on
    /// the main actor so @Published state is read from the right thread.
    @MainActor
    private func macStatusData() -> Data? {
        var launchAtLogin = false
        var wake = MacStatusReporter.WakeState(installed: false, port: 54_322, token: nil)
        if #available(macOS 13.0, *) {
            launchAtLogin = DaemonManager.shared.isEnabled
            let info = WakeHelperManager.shared.info()
            wake = MacStatusReporter.WakeState(
                installed: info.installed,
                port: info.port,
                token: info.token
            )
        }
        return MacStatusReporter.data(
            settings: settings,
            server: streamingServer,
            capture: screenCapture,
            audioCapture: audioCapture,
            launchAtLogin: launchAtLogin,
            wake: wake,
            lastError: lastRuntimeError
        )
    }

    private func storeMacStatusJSON(_ data: Data?) {
        statusCacheLock.lock()
        cachedMacStatusJSON = data
        statusCacheLock.unlock()
    }

    private func currentMacStatusJSON() -> Data? {
        statusCacheLock.lock()
        defer { statusCacheLock.unlock() }
        return cachedMacStatusJSON
    }

    /// Save the live settings into the profile of the tablet whose settings
    /// we are currently editing. Shared by rescue and the remote editor.
    @MainActor
    private func persistCurrentProfile() {
        let profile = settings.profileSettings
        if let key = activeProfileKey {
            deviceProfileStore.updateSettings(profile, for: key)
        } else if let key = deviceProfileStore.mostRecent()?.id {
            deviceProfileStore.updateSettings(profile, for: key)
        } else {
            let key = DeviceProfileStore.fallbackKey(deviceName: nil) ?? "headless-rescue"
            deviceProfileStore.save(
                DeviceProfile(id: key, name: "Tablet", lastConnected: Date(), settings: profile)
            )
        }
    }

    /// Apply a validated subset of settings from the tablet. Port and pairing
    /// token are deliberately excluded. Connection mode is applied last: the
    /// health snapshot is flushed first, then the server restarts, so the
    /// control connection drops only after the tablet has the acknowledged
    /// state and can auto-reconnect in the new mode.
    @MainActor
    private func applyMacSettingsCommand(_ json: String) async {
        debugLog("Mac settings JSON from tablet: \(json)")
        guard let data = json.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let body = root["settings"] as? [String: Any] else {
            lastRuntimeError = "Invalid settings received from tablet"
            debugLog("Rejected Mac settings JSON from tablet")
            storeMacStatusJSON(macStatusData())
            streamingServer?.refreshMacStatusSnapshot()
            return
        }

        func bool(_ key: String) -> Bool? { body[key] as? Bool }
        func int(_ key: String) -> Int? { (body[key] as? NSNumber)?.intValue }
        func string(_ key: String) -> String? { body[key] as? String }

        // A remote switch to wireless needs at least one already-paired tablet;
        // otherwise neither side has a token and the tablet would be stranded.
        var requestedMode: ConnectionMode?
        var modeSwitchError: String?
        if let raw = string("connectionMode"), let mode = ConnectionMode(rawValue: raw) {
            if mode == .wireless, PairedDeviceStore().all().isEmpty {
                modeSwitchError = "Pair a tablet in Wireless mode before switching remotely"
                debugLog("Rejected remote wireless switch: no paired device")
            } else {
                requestedMode = mode
            }
        }

        debugLog("Applying Mac settings from tablet")
        isSwitchingProfile = true
        defer { isSwitchingProfile = false }

        let beforeShape = settings.profileSettings.displayShape
        let beforeMirrorMode = settings.mirrorMode
        let beforeRotation = settings.rotation
        let beforeFlipH = settings.flipHorizontal
        let beforeFlipV = settings.flipVertical
        let beforeAutoStart = settings.autoStartStreamingOnLaunch
        let beforeTabletAsMain = settings.tabletAsMain
        let beforeConnectionMode = settings.connectionMode

        if let presetRaw = string("preset"), let preset = QuickPreset(rawValue: presetRaw) {
            settings.applyQuickPreset(preset)
        }
        if let resolution = string("resolution"),
           DisplaySettings.allResolutions.contains(resolution) ||
            DisplaySettings.isValidCustomResolution(
                width: Int(resolution.split(separator: "x").first ?? "") ?? 0,
                height: Int(resolution.split(separator: "x").last ?? "") ?? 0
            ) {
            settings.resolution = resolution
        }
        if let rotation = int("rotation"), [0, 90, 180, 270].contains(rotation) {
            settings.rotation = rotation
        }
        if let rate = int("refreshRate"), [30, 60, 90, 120].contains(rate) {
            settings.refreshRate = rate
        }
        if let bitrate = int("bitrate"), (50...5000).contains(bitrate) {
            settings.bitrate = bitrate
        }
        if let quality = string("quality"), ["ultralow", "low", "medium", "high"].contains(quality) {
            settings.quality = quality
        }
        if let mode = string("audioMode"), let audioMode = AudioOutputMode(rawValue: mode) {
            settings.audioOutputMode = audioMode
        }
        if let mode = string("startupMode"), let startupMode = ConnectionMode(rawValue: mode) {
            settings.startupMode = startupMode
        }
        if let mode = requestedMode {
            // Keep the active mode and the next-launch mode in sync so a
            // reboot does not silently fall back to the previous transport.
            settings.connectionMode = mode
            settings.startupMode = mode
        }
        if let autoStart = bool("autoStart") {
            settings.autoStartStreamingOnLaunch = autoStart
        }
        if let value = bool("hiDPI") { settings.hiDPI = value }
        if let value = bool("gamingBoost") { settings.gamingBoost = value }
        if let value = bool("dynamicOrientation") { settings.dynamicOrientation = value }
        if let value = bool("flipHorizontal") { settings.flipHorizontal = value }
        if let value = bool("flipVertical") { settings.flipVertical = value }
        if let value = bool("touchEnabled") { settings.touchEnabled = value }
        if let value = bool("tabletAsMain") { settings.tabletAsMain = value }
        if let value = bool("mirrorMode") { settings.mirrorMode = value }
        if let value = bool("rememberLayout") { settings.rememberLayout = value }

        do {
            if #available(macOS 13.0, *) {
                if settings.autoStartStreamingOnLaunch {
                    try DaemonManager.shared.enable()
                } else {
                    try DaemonManager.shared.disable()
                }
            }
            lastRuntimeError = nil
        } catch {
            lastRuntimeError = "Launch at Login: \(error.localizedDescription)"
        }
        if let modeSwitchError { lastRuntimeError = modeSwitchError }

        persistCurrentProfile()

        let shapeChanged = settings.profileSettings.displayShape != beforeShape
        let layoutChanged = settings.mirrorMode != beforeMirrorMode
        let tabletAsMainChanged = settings.tabletAsMain != beforeTabletAsMain
        let connectionModeChanged = settings.connectionMode != beforeConnectionMode
        let transformChanged = settings.rotation != beforeRotation ||
            settings.flipHorizontal != beforeFlipH ||
            settings.flipVertical != beforeFlipV

        if settings.isRunning && (shapeChanged || layoutChanged) && !connectionModeChanged {
            restartRunningServer(reason: "Settings changed from tablet")
        } else {
            if transformChanged {
                streamingServer?.updateDisplayTransform(
                    rotation: settings.rotation,
                    flipHorizontal: settings.flipHorizontal,
                    flipVertical: settings.flipVertical
                )
            }
            screenCapture?.updateEncoderSettings(
                bitrateMbps: settings.effectiveBitrate,
                quality: settings.effectiveQuality,
                gamingBoost: settings.gamingBoost
            )
        }

        // A remote tabletAsMain edit is a layout intent, not a display rebuild.
        // Apply it through the same client-aware path so it cannot strand the
        // main slot when the tablet later disconnects.
        if tabletAsMainChanged && !(settings.isRunning && (shapeChanged || layoutChanged || connectionModeChanged)) {
            virtualDisplayManager?.restoreLayout(layoutForCurrentClient())
        }

        if settings.autoStartStreamingOnLaunch && !beforeAutoStart && !settings.isRunning {
            await startServer(showPermissionPrompt: false)
        }

        // The observer is intentionally suppressed while `isSwitchingProfile`
        // is true, so acknowledge the new mode in the health snapshot BEFORE
        // the connection is dropped by the restart. The tablet can then auto
        // reconnect in the new transport without guessing what happened.
        storeMacStatusJSON(macStatusData())
        await streamingServer?.flushMacStatusSnapshot()

        if connectionModeChanged {
            await handleConnectionModeChange(
                to: settings.connectionMode,
                showPermissionPrompt: false
            )
        }

        storeMacStatusJSON(macStatusData())
        streamingServer?.refreshMacStatusSnapshot()
    }

    /// One-command rescue setup requested from the tablet. This is the path a
    /// screenless Mac needs: no dialog, no waiting for a click — write the
    /// safe defaults, persist them for this tablet, install launch-at-login,
    /// and bring the server up silently.
    @MainActor
    private func applyHeadlessRescuePreset() async {
        debugLog("Applying headless rescue preset from tablet")
        isSwitchingProfile = true
        defer { isSwitchingProfile = false }

        settings.connectionMode = .usb
        settings.startupMode = .usb
        settings.autoStartStreamingOnLaunch = true
        settings.tabletAsMain = true
        settings.rememberLayout = true
        settings.dynamicOrientation = true
        settings.touchEnabled = true
        settings.audioOutputMode = .tabletOnly
        settings.applyQuickPreset(.sharpText)

        persistCurrentProfile()

        do {
            if #available(macOS 13.0, *) {
                try DaemonManager.shared.enable()
                try WakeHelperManager.shared.install()
                debugLog("Headless rescue: wake helper installed")
            }
            lastRuntimeError = nil
        } catch {
            lastRuntimeError = "Headless setup: \(error.localizedDescription)"
            debugLog("Headless rescue: could not install wake helper — \(error.localizedDescription)")
        }

        if settings.isRunning {
            restartRunningServer(reason: "Headless rescue preset applied")
        } else {
            await startServer(showPermissionPrompt: false)
        }
        storeMacStatusJSON(macStatusData())
        streamingServer?.refreshMacStatusSnapshot()
    }

    /// Wire type 19 from the tablet: it was turned in the user's hand. The
    /// Mac owns the display shape, so it installs the matching rotation and
    /// does the same stop/start it uses for a resolution change. The Android
    /// auto-reconnect loop then comes back to the new shape on its own.
    @MainActor
    private func handleTabletOrientation(steps: Int) {
        guard settings.dynamicOrientation, settings.isRunning else { return }
        let rotation = (steps % 4) * 90
        guard rotation != settings.rotation else {
            debugLog("Tablet orientation \(rotation)° matches running display — no restart")
            return
        }

        // The profile is authoritative on the next connect. Write the new
        // rotation there before the restart, otherwise prepareProfile would
        // restore the old shape and the tablet would snap back.
        isApplyingTabletOrientation = true
        settings.rotation = rotation
        isApplyingTabletOrientation = false
        if let key = activeProfileKey {
            deviceProfileStore.updateSettings(settings.profileSettings, for: key)
        }
        restartRunningServer(reason: "Tablet turned to \(rotation)°")
    }

    func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem?.button {
            button.image = NSImage(systemSymbolName: "display.2", accessibilityDescription: "Kyi Mal")
        }

        // Items are rebuilt on every open (menuNeedsUpdate) so the menu always
        // reflects live server/connection state.
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem?.menu = menu

        // Dim the menu bar icon while the server is stopped — at-a-glance
        // state without opening the menu.
        settings.$isRunning
            .receive(on: DispatchQueue.main)
            .sink { [weak self] running in
                self?.statusItem?.button?.appearsDisabled = !running
            }
            .store(in: &cancellables)
    }

    @objc private func toggleServerFromMenu() {
        if settings.isRunning {
            stopServer()
        } else {
            Task { [weak self] in
                await self?.startServer()
            }
        }
    }

    @objc private func selectUSBMode() {
        guard settings.connectionMode != .usb else { return }
        settings.connectionMode = .usb
    }

    @objc private func selectWirelessMode() {
        guard settings.connectionMode != .wireless else { return }
        settings.connectionMode = .wireless
    }

    func setupSettingsWindow() {
        settingsWindow = SettingsWindowController(settings: settings)

        settings.onToggleServer = { [weak self] in
            guard let self else { return }
            if self.settings.isRunning {
                self.stopServer()
            } else {
                Task { [weak self] in
                    await self?.startServer()
                }
            }
        }
        settings.onAudioOutputModeChanged = { [weak self] mode in
            guard let self else { return }
            Task { @MainActor in
                guard self.settings.isRunning else { return }
                self.applyAudioOutputMode(mode)
            }
        }
        settings.onApplyLayout = { [weak self] in
            guard let self, self.settings.isRunning else { return }

            // A mode switch needs a different startup path; the observer below
            // normally handles it, this covers a click racing the debounce.
            if self.runningMirrorMode != self.settings.displayMode.isMirror {
                self.restartRunningServer(reason: "Display mode changed to \(self.settings.displayMode.label)")
                return
            }

            let wasMirrored = self.virtualDisplayManager?.isMirrored() ?? false
            let previousTarget = self.virtualDisplayManager?.mirrorTarget
            let resolvedTarget = MirrorTarget.resolve(id: self.settings.mirrorTargetID)
            self.virtualDisplayManager?.mirrorTarget = resolvedTarget
            self.virtualDisplayManager?.restoreLayout(self.layoutForCurrentClient())
            self.captureAndSaveLayout()
            // Already mirrored, so restoreLayout leaves the set alone — moving
            // to another display needs the mirror re-applied explicitly.
            if self.settings.mirrorMode, previousTarget != resolvedTarget {
                try? self.virtualDisplayManager?.setMirrorMode(true)
            }
            // Mirroring changes which display is shareable, so the capture has
            // to look its target up again — otherwise it keeps streaming the
            // display it was bound to before the switch.
            let isMirrored = self.virtualDisplayManager?.isMirrored() ?? false
            if wasMirrored != isMirrored || (isMirrored && previousTarget != resolvedTarget) {
                self.screenCapture?.refreshCaptureTarget()
            }
        }
        settings.onEnableHeadless = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                self.settings.connectionMode = self.settings.startupMode
                self.settings.autoStartStreamingOnLaunch = true
                self.settings.tabletAsMain = true
                self.settings.rememberLayout = true
                do {
                    if #available(macOS 13.0, *) {
                        try DaemonManager.shared.enable()
                    }
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Could not enable Launch at Login"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.runModal()
                }
                if !self.settings.isRunning && !self.isStartingServer {
                    await self.startServer()
                }
            }
        }
    }

    @objc func showSettings() {
        settingsWindow?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func checkPermissions(requestPrompt: Bool = true) async {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        debugLog("checkPermissions — macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")

        // Check Screen Recording permission using CoreGraphics API
        let hasScreenCapture = CGPreflightScreenCaptureAccess()
        await MainActor.run {
            settings.hasScreenRecordingPermission = hasScreenCapture
        }
        if hasScreenCapture {
            debugLog("Screen recording permission granted (CGPreflight)")

            // On macOS 26+, also verify ScreenCaptureKit is actually functional
            if version.majorVersion >= 26 {
                do {
                    let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                    debugLog("SCShareableContent verification OK — \(content.displays.count) displays found")
                } catch {
                    debugLog("WARNING: CGPreflight OK but SCShareableContent failed on macOS 26: \(error.localizedDescription)")
                    debugLog("CGDisplayStream fallback will likely activate at capture time")
                }
            }
        } else {
            debugLog("Screen recording permission not granted yet")
            if requestPrompt {
                CGRequestScreenCaptureAccess()
            } else {
                lastRuntimeError = "Screen Recording permission is not granted on the Mac"
            }
        }

        // Check Accessibility permission (required for touch/mouse injection)
        await checkAccessibilityPermission()
    }

    func checkAccessibilityPermission() async {
        let trusted = AXIsProcessTrusted()
        await MainActor.run {
            settings.hasAccessibilityPermission = trusted
        }
        if trusted {
            print("✅ Accessibility permission granted")
        } else {
            print("⚠️  Accessibility permission not granted - touch control will not work")
        }
    }

    @MainActor
    func promptAccessibilityPermission() {
        // This will show the system prompt to grant Accessibility permission
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        settings.hasAccessibilityPermission = trusted

        if !trusted {
            print("⚠️  User needs to grant Accessibility permission in System Settings")
        }
    }

    /// Setup ADB reverse port forwarding for USB connection
    func setupADBReverse() async {
        let port = settings.port
        print("🔌 Setting up ADB reverse for port \(port)...")
        debugLog("🔌 setupADBReverse() invoked for port \(port)...")

        await Task.detached(priority: .utility) {
            guard let adbPath = StatusDetector.adbExecutablePath() else {
                print("⚠️  ADB not found - USB connection may not work")
                print("💡 Install Android SDK or run manually: adb reverse tcp:\(port) tcp:\(port)")
                return
            }
            print("📱 Found ADB at: \(adbPath)")

            // One reverse per attached device: a bare `adb reverse` fails with
            // "more than one device" as soon as a second tablet is plugged in.
            // Devices still waiting for USB-debugging authorization are not
            // listed yet; refreshStatusIndicators re-runs this once they are.
            let serials = StatusDetector.usbDevices()
            guard !serials.isEmpty else {
                print("💡 No authorized Android device found — plug in via USB and allow debugging")
                return
            }
            for serial in serials {
                if StatusDetector.adbReverseConfigured(port: Int(port), serial: serial) {
                    debugLog("ADB reverse already configured for \(serial)")
                } else {
                    await Self.reverseWithRetry(adbPath: adbPath, serial: serial, port: port)
                }

                // The wake helper only listens on loopback. Its reverse rule is
                // installed once per app launch and survives app quit, so the
                // helper itself never has to spawn adb (which contended with
                // these status probes and stalled server startup).
                if #available(macOS 13.0, *) {
                    let wakePort = WakeHelperManager.shared.info().port
                    if !StatusDetector.adbReverseConfigured(port: wakePort, serial: serial) {
                        await Self.reverseWithRetry(adbPath: adbPath, serial: serial, port: UInt16(wakePort))
                    }
                }
            }
        }.value
    }

    /// `adb -s <serial> reverse tcp:P tcp:P`, retried up to 3 times — handles
    /// the first-install authorization delay.
    private static func reverseWithRetry(adbPath: String, serial: String, port: UInt16) async {
        for attempt in 1...3 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: adbPath)
            process.arguments = ["-s", serial, "reverse", "tcp:\(port)", "tcp:\(port)"]

            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe

            do {
                try process.run()
                process.waitUntilExit()

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""

                if process.terminationStatus == 0 {
                    print("✅ ADB reverse setup successful for \(serial): tcp:\(port) -> tcp:\(port)")
                    return
                } else {
                    print("⚠️  ADB reverse attempt \(attempt)/3 failed for \(serial): \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
                    if attempt < 3 {
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
            } catch {
                print("⚠️  Failed to run ADB (attempt \(attempt)/3): \(error.localizedDescription)")
                if attempt < 3 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }

        print("💡 Make sure Android device \(serial) is connected via USB with debugging enabled")
    }

    @MainActor
    func showPermissionAlert() {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let isMacOS26 = version.majorVersion >= 26

        let alert = NSAlert()
        if isMacOS26 {
            alert.messageText = "Screen & System Audio Recording Permission Required"
            alert.informativeText = "Please grant Screen & System Audio Recording permission in System Settings > Privacy & Security."
        } else {
            alert.messageText = "Screen Recording Permission Required"
            alert.informativeText = "Please grant Screen Recording permission in System Settings > Privacy & Security."
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")

        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }

    func startServer(showPermissionPrompt: Bool = true) async {
        let canStart = await MainActor.run { () -> Bool in
            guard !isStartingServer, !settings.isRunning else { return false }
            isStartingServer = true
            return true
        }
        guard canStart else {
            debugLog("startServer() ignored — already starting or already running")
            return
        }
        defer {
            Task { @MainActor [weak self] in self?.isStartingServer = false }
        }
        debugLog("🚀 startServer() invoked. Check permission: \(settings.hasScreenRecordingPermission)")
        guard settings.hasScreenRecordingPermission else {
            debugLog("❌ startServer aborted: Missing Screen Recording permission")
            lastRuntimeError = "Screen Recording permission is not granted on the Mac"
            if showPermissionPrompt {
                await showPermissionAlert()
            }
            return
        }

        do {
            // Settings changed while stopped belong to the last-used tablet.
            // Flush them before the display is built from those values.
            await MainActor.run { self.syncCurrentProfile() }

            // Both modes use a virtual display: in extend mode it is a second
            // desktop (main or beside the Mac); in mirror mode it is a clone of
            // the chosen physical panel. Touch works the same in both.
            let manager = VirtualDisplayManager()
            manager.onArrangementChanged = { [weak self] in
                Task { @MainActor in self?.captureAndSaveLayout() }
            }
            virtualDisplayManager = manager
            try createVirtualDisplay(on: manager)
            runningMirrorMode = settings.displayMode.isMirror

            await MainActor.run {
                settings.displayCreated = true
            }

            // Run ADB setup (USB only) and display init wait in parallel.
            // For wireless mode, skip ADB entirely — the auth handshake gates LAN connections instead.
            await withTaskGroup(of: Void.self) { group in
                if settings.connectionMode == .usb {
                    group.addTask { await self.setupADBReverse() }
                } else {
                    debugLog("Wireless mode: skipping ADB setup")
                }
                group.addTask { try? await Task.sleep(nanoseconds: 500_000_000) }
            }

            manager.restoreLayout(layoutForCurrentClient())
            screenCapture = try await makeCapture(for: manager)

            // Setup server
            streamingServer = StreamingServer(port: settings.port)
            streamingServer?.touchEnabled = settings.touchEnabled
            if settings.connectionMode == .wireless {
                streamingServer?.expectedAuthToken = WirelessAuth.loadOrCreate()
                configurePairingCode(on: streamingServer)
                streamingServer?.onWirelessClientPaired = { [weak self] deviceName in
                    guard let self = self else { return }
                    Task { @MainActor in
                        self.currentWirelessDevice = deviceName
                        self.settings.currentWirelessDevice = deviceName
                        self.pairedDeviceStore.upsert(name: deviceName, lastConnected: Date())
                    }
                }
            }
            configureDisplayGeometry(on: streamingServer, displayID: manager.displayID)
            streamingServer?.onPrepareForClient = { [weak self] key, name in
                guard let self = self, let key = key else { return true }
                Task { @MainActor in await self.prepareProfile(key: key, name: name) }
                return false
            }
            streamingServer?.onClientConnected = { [weak self] in
                guard let self = self else { return }
                self.screenCapture?.requestKeyframeOrReplayCachedFrame(force: true)
                // A fresh client means a fresh keyboard session; a stale anchor
                // would make its first keystroke overwrite earlier text.
                self.lastInjectedKeyboardText = ""
                self.lastClientKeyboardText = ""
                self.keyboardAnchorUnknown = false
                Task { @MainActor in
                    self.settings.clientConnected = true
                    // Only now is there a tablet that can actually see this
                    // display, so the saved main-slot choice is safe to apply.
                    self.virtualDisplayManager?.restoreLayout(self.settings.currentLayout)
                    debugLog("Tablet connected — applying saved layout (tabletAsMain=\(self.settings.tabletAsMain))")
                }
            }
            // The Mac speakers are muted only while a tablet that can play
            // streamed audio is connected. Screen-only tablets, and a running
            // server with no tablet, leave the Mac output alone.
            streamingServer?.onAudioClientChanged = { [weak self] active in
                guard let self else { return }
                Task { @MainActor in
                    self.audioCapture?.setOutputMuted(
                        active && self.settings.audioOutputMode == .tabletOnly
                    )
                }
            }
            // Health snapshots are refreshed on the main actor every status
            // tick; the server simply forwards the last cached JSON to the
            // opt-in tablet without crossing actors.
            streamingServer?.macStatusJSON = { [weak self] in
                self?.currentMacStatusJSON()
            }
            streamingServer?.onHeadlessRescueRequested = { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    await self.applyHeadlessRescuePreset()
                }
            }
            streamingServer?.onMacSettingsRequested = { [weak self] json in
                guard let self else { return }
                Task { @MainActor in
                    await self.applyMacSettingsCommand(json)
                }
            }
            streamingServer?.onStartServerRequested = { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    guard !self.settings.isRunning else { return }
                    self.lastRuntimeError = nil
                    await self.startServer(showPermissionPrompt: false)
                    self.storeMacStatusJSON(self.macStatusData())
                    self.streamingServer?.refreshMacStatusSnapshot()
                }
            }
            // Runs synchronously on the server's network queue BEFORE the
            // display config is sent, so the config below carries the right
            // dimensions for the negotiated codec.
            streamingServer?.onCodecNegotiated = { [weak self] codec in
                guard let self = self, let capture = self.screenCapture else { return }
                capture.negotiate(
                    codec: codec,
                    clientLimit: self.streamingServer?.clientDecodeLimits,
                    clientLimitTable: self.streamingServer?.clientDecodeLimitTable
                )
                let enc = capture.encodeSize(for: codec)
                // Whatever the codec negotiation settled on, this is what the
                // stream's SPS will carry, so it is what the client must size
                // its decoder for.
                let desktop = self.visibleDesktopSize
                self.streamingServer?.setDesktopSize(width: desktop.width, height: desktop.height)
                self.streamingServer?.setDisplaySize(width: enc.width, height: enc.height, rotation: self.settings.rotation, flipHorizontal: self.settings.flipHorizontal, flipVertical: self.settings.flipVertical, dynamicOrientation: self.settings.dynamicOrientation)
            }
            streamingServer?.onKeyframeRequested = { [weak self] force in
                self?.screenCapture?.requestKeyframeOrReplayCachedFrame(force: force)
            }

            streamingServer?.onClientDisconnected = { [weak self] in
                guard let self = self else { return }
                Task { @MainActor in
                    // Save the arrangement the user actually saw while the
                    // tablet was connected, BEFORE parking it. Parking is a
                    // runtime-only waiting state and must never become the
                    // remembered layout.
                    self.closeActiveProfile()
                    self.settings.clientConnected = false
                    // Give the main slot back to a physical screen while the
                    // server keeps waiting; the saved choice stays untouched.
                    self.virtualDisplayManager?.restoreLayout(self.layoutForCurrentClient())
                    // Final lastConnected snapshot at the disconnect moment, then
                    // freeze (currentWirelessDevice = nil stops the rolling update
                    // in refreshStatusIndicators).
                    if let name = self.currentWirelessDevice {
                        self.pairedDeviceStore.upsert(name: name, lastConnected: Date())
                        self.currentWirelessDevice = nil
                        self.settings.currentWirelessDevice = nil
                    }
                }
            }

            streamingServer?.onTouchEvent = { [weak self] x, y, action, pointerCount, x2, y2 in
                self?.handleTouch(x: x, y: y, action: action, pointerCount: pointerCount, x2: x2, y2: y2)
            }
            streamingServer?.onKeyboardInput = { [weak self] command in
                self?.handleKeyboardInput(command)
            }
            streamingServer?.onOrientationChanged = { [weak self] steps in
                guard let self else { return }
                Task { @MainActor in
                    self.handleTabletOrientation(steps: steps)
                }
            }

            streamingServer?.onStats = { [weak self] fps, mbps in
                let captured = self
                Task { @MainActor in
                    captured?.settings.currentFPS = fps
                    captured?.settings.currentBitrate = mbps
                }
            }

            guard let server = streamingServer else {
                throw NSError(
                    domain: "SideScreen.Startup",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "The streaming server could not be created."]
                )
            }
            try await server.start()
            startStreaming(to: server)
            startAudioCaptureIfNeeded()

            await MainActor.run {
                settings.isRunning = true
                storeMacStatusJSON(macStatusData())
                lastRuntimeError = nil
            }

            print("✅ Server started on port \(settings.port)")
        } catch {
            print("❌ Failed to start: \(error)")
            let message = error.localizedDescription
            await MainActor.run {
                self.lastRuntimeError = message
                self.tearDownServerResources(saveLayout: false)
                guard showPermissionPrompt else { return }

                let alert = NSAlert()
                alert.messageText = "Failed to Start Server"
                alert.informativeText = message
                alert.alertStyle = .critical
                alert.runModal()
            }
        }
    }

    /// Create the virtual display from the current settings, in extend mode.
    private func createVirtualDisplay(on manager: VirtualDisplayManager) throws {
        let size = settings.resolutionSize
        try manager.createDisplay(
            width: size.width,
            height: size.height,
            refreshRate: settings.refreshRate,
            hiDPI: settings.hiDPI,
            name: "SideScreen"
        )

        // Which physical display the tablet copies, resolved from the stored
        // UUID because display IDs do not survive a reboot.
        manager.mirrorTarget = MirrorTarget.resolve(id: settings.mirrorTargetID)

        // Disable mirror mode (may fail if already in extend mode)
        do {
            try manager.disableMirrorMode()
        } catch {
            // Not critical - continue anyway
        }
        // Install the user's intent before the topology observer can fire,
        // so a hot-plug in this window cannot flip the main display.
        manager.setDesiredLayout(settings.currentLayout)
    }

    /// Capture for `manager`'s display, already positioned.
    private func makeCapture(for manager: VirtualDisplayManager) async throws -> ScreenCapture {
        // Verify display is registered in the system
        if !manager.verifyDisplayRegistered() {
            debugLog("WARNING: Virtual display not found in online display list — capture may fail")
        }

        guard let displayID = manager.displayID else {
            throw NSError(
                domain: "SideScreen.Startup",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The virtual display was created without a display ID."]
            )
        }
        let capture = try await ScreenCapture()
        configureCaptureCallback(capture)
        lastAppliedRefreshRate = settings.effectiveRefreshRate
        try await capture.setupForVirtualDisplay(displayID, refreshRate: settings.effectiveRefreshRate)
        return capture
    }

    private func configureCaptureCallback(_ capture: ScreenCapture) {
        capture.onCaptureMethodChanged = { [weak self] method in
            guard let self = self else { return }
            debugLog("Capture method: \(method)")
            Task { @MainActor in
                self.settings.captureMethod = method
            }
        }
    }

    /// Logical size of the desktop the tablet is looking at. In mirror mode
    /// that is the physical master, which macOS may have resized to match the
    /// virtual display, so `resolutionSize` would be a lie.
    private var visibleDesktopSize: (width: Int, height: Int) {
        if let captured = screenCapture?.capturedDisplayID,
           captured != virtualDisplayManager?.displayID {
            let bounds = CGDisplayBounds(captured)
            if bounds.width > 0, bounds.height > 0 {
                return (Int(bounds.width), Int(bounds.height))
            }
        }
        return settings.resolutionSize
    }

    private func configureDisplayGeometry(on server: StreamingServer?, displayID: CGDirectDisplayID?) {
        guard let displayID else { return }
        // displayConfig carries the ENCODED size, always. The client sizes and
        // selects its decoder from it, so a friendlier number here makes it
        // check capabilities against a resolution it will never receive. The
        // logical desktop travels separately, for display only.
        let size = visibleDesktopSize
        // Mirror mode captures the physical master, so the advertised size must
        // follow the display being captured, not the virtual one.
        let initialEncode = ScreenCapture.physicalSize(for: screenCapture?.capturedDisplayID ?? displayID)
        server?.setDesktopSize(width: size.width, height: size.height)
        server?.setDisplaySize(width: initialEncode.width, height: initialEncode.height, rotation: settings.rotation, flipHorizontal: settings.flipHorizontal, flipVertical: settings.flipVertical, dynamicOrientation: settings.dynamicOrientation)
    }

    private func startStreaming(to server: StreamingServer) {
        screenCapture?.startStreaming(
            to: server,
            bitrateMbps: settings.effectiveBitrate,
            quality: settings.effectiveQuality,
            gamingBoost: settings.gamingBoost,
            frameRate: settings.effectiveRefreshRate
        )
    }

    /// Apply a new output choice without touching video. Mac-only tears the
    /// audio stream down completely; the other two modes share one capture
    /// stream and differ only in whether the Mac speakers are muted.
    @MainActor
    private func applyAudioOutputMode(_ mode: AudioOutputMode) {
        switch mode {
        case .macOnly:
            audioCapture?.stop()
            audioCapture = nil
            debugLog("Audio output: Mac only — session is screen-only")
        case .tabletOnly, .both:
            startAudioCaptureIfNeeded()
            let shouldMute = mode == .tabletOnly && (streamingServer?.isAudioClientConnected ?? false)
            audioCapture?.setOutputMuted(shouldMute)
            debugLog("Audio output: \(mode.rawValue)")
        }
    }

    /// Audio is a completely separate stream. In Mac-only mode this returns
    /// immediately: no SCStream, no PCM conversion, no packets.
    private func startAudioCaptureIfNeeded() {
        guard settings.streamSystemAudio, audioCapture == nil else { return }

        let capture = AudioCapture()
        capture.onPCM = { [weak self] pcm, timestamp in
            self?.streamingServer?.sendAudioPCM(pcm, timestamp: timestamp)
        }
        audioCapture = capture

        let displayID = screenCapture?.capturedDisplayID ?? virtualDisplayManager?.displayID
        Task { [weak self] in
            do {
                try await capture.start(displayID: displayID)
                guard let self else { return }
                // The client may have opted in while startCapture() was in
                // flight. Apply the latest state instead of waiting for
                // another capability message that will never arrive.
                if self.audioCapture === capture {
                    let shouldMute = self.settings.audioOutputMode == .tabletOnly
                        && (self.streamingServer?.isAudioClientConnected ?? false)
                    capture.setOutputMuted(shouldMute)
                }
            } catch {
                guard let self else { return }
                if self.audioCapture === capture { self.audioCapture = nil }
                debugLog("❌ Audio capture failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Per-tablet profiles

    /// A tablet identified itself and its stream is held until this returns
    /// it to the server. Its profile is applied first: nothing to do when it
    /// matches what is running, the display just moves when only the position
    /// differs, and the display and capture are rebuilt — with the client
    /// still connected — when anything that shapes them differs. A tablet
    /// without a profile starts from the current settings, i.e. the last
    /// profile used.
    @MainActor
    private func prepareProfile(key: String, name: String) async {
        guard let server = streamingServer else { return }
        defer { server.resumeProtocolStartup() }

        // Flush whatever the current settings belong to (the last tablet, or
        // one that never disconnected cleanly) before they are replaced.
        captureAndSaveLayout()

        let current = settings.profileSettings
        let stored = deviceProfileStore.profile(id: key)
        let displayName = name.isEmpty ? (stored?.name ?? "Tablet") : name
        activeProfileKey = key
        deviceProfileStore.save(DeviceProfile(id: key, name: displayName, lastConnected: Date(), settings: stored?.settings ?? current))

        guard let target = stored?.settings, target != current else {
            debugLog("Profile \(displayName): \(stored == nil ? "new tablet, starting from the last profile" : "matches, nothing to apply")")
            return
        }

        isSwitchingProfile = true
        defer { isSwitchingProfile = false }
        settings.apply(target)

        if target.displayShape != current.displayShape {
            debugLog("Profile \(displayName): rebuilding display for \(target.resolution) @ \(target.refreshRate)Hz")
            lastAppliedRefreshRate = settings.effectiveRefreshRate
            do {
                try await rebuildDisplay(for: server)
            } catch {
                debugLog("❌ Profile switch failed: \(error) — stopping server")
                stopServer()
            }
        } else {
            debugLog("Profile \(displayName): applied live")
            if target.positionX != current.positionX || target.positionY != current.positionY
                || target.tabletAsMain != current.tabletAsMain
                || target.mirrorMode != current.mirrorMode
                || target.rememberLayout != current.rememberLayout {
                virtualDisplayManager?.restoreLayout(layoutForCurrentClient())
                // A mirror switch moves the shareable display, so the running
                // capture has to re-resolve its target.
                if target.mirrorMode != current.mirrorMode {
                    screenCapture?.refreshCaptureTarget()
                }
            }
        }
    }

    /// Swap the virtual display and capture for ones built from the current
    /// settings while `server` and its client stay up.
    @MainActor
    private func rebuildDisplay(for server: StreamingServer) async throws {
        guard let manager = virtualDisplayManager else { return }
        screenCapture?.stopStreaming()
        screenCapture = nil

        try createVirtualDisplay(on: manager)
        try? await Task.sleep(nanoseconds: 500_000_000)
        manager.restoreLayout(layoutForCurrentClient())
        let capture = try await makeCapture(for: manager)
        guard streamingServer === server else { return }
        screenCapture = capture
        configureDisplayGeometry(on: server, displayID: manager.displayID)
        startStreaming(to: server)
    }

    /// The streaming tablet went away: keep where its display ended up and
    /// what it was set to, then stop tracking it.
    private func closeActiveProfile() {
        guard activeProfileKey != nil else { return }
        // Mid-switch the display is a fresh one not yet moved into place.
        if !isSwitchingProfile {
            captureAndSaveLayout()
        } else {
            syncCurrentProfile()
        }
        activeProfileKey = nil
    }

    /// Copy the current settings into the profile they belong to: the
    /// streaming tablet, or — while none is — the one used last, so a change
    /// made between sessions is not undone when that tablet comes back.
    private func syncCurrentProfile() {
        guard let key = activeProfileKey ?? deviceProfileStore.mostRecent()?.id else { return }
        deviceProfileStore.updateSettings(settings.profileSettings, for: key)
    }

    /// Code pairing (issue #35): issue a fresh one-time code for this wireless
    /// session. The server consumes/invalidates the code atomically on its
    /// network queue (one-time use, 5-attempt budget); these callbacks only
    /// install the replacement.
    private func configurePairingCode(on server: StreamingServer?) {
        guard let server = server else { return }
        rotatePairingCode(on: server)
        server.pairingMacName = Host.current().localizedName ?? "Mac"
        server.onPairingSuccess = { [weak self, weak server] deviceName in
            guard let self = self else { return }
            self.rotatePairingCode(on: server)
            Task { @MainActor in
                self.pairedDeviceStore.upsert(name: deviceName, lastConnected: Date())
            }
        }
        server.onPairingCodeExhausted = { [weak self, weak server] in
            debugLog("Pairing attempt budget exhausted — rotating code")
            self?.rotatePairingCode(on: server)
        }
    }

    private func rotatePairingCode(on server: StreamingServer?) {
        let code = PairingCode.generate()
        server?.expectedPairingCode = code
        Task { @MainActor in
            // A rotation queued just before Stop must not resurrect the code
            // in the UI after stopServer() cleared it.
            guard self.settings.isRunning || self.isStartingServer else { return }
            self.settings.pairingCode = code
        }
    }

    /// The saved layout describes what should happen while a tablet is
    /// streaming. Before the first real client — and after the last one leaves
    /// — apply a parked copy instead, so the virtual display cannot take the
    /// main slot while nobody can see it. Mirror/Extend is unchanged, and the
    /// saved choice is never overwritten with this runtime-only variation.
    private func layoutForCurrentClient() -> DisplayLayout {
        let layout = settings.currentLayout
        guard settings.clientConnected else {
            debugLog("No tablet streaming — parking virtual display beside the main display")
            return layout.parkedWhileWaitingForClient
        }
        return layout
    }

    /// Capture what macOS shows right now and store it both globally and in
    /// the active tablet's profile, so the next connect starts from here.
    ///
    /// Only a connected tablet's arrangement is real user layout. While the
    /// server is merely waiting, the virtual display is parked beside a
    /// physical screen; persisting that would silently replace the remembered
    /// arrangement with a runtime-only waiting position.
    private func captureAndSaveLayout() {
        guard let manager = virtualDisplayManager else { return }
        if settings.clientConnected, var layout = manager.currentLayout() {
            // The flags are what the user chose in Settings; only the origin
            // is observed from macOS. Keeping them separate avoids losing an
            // intent WindowServer has not had time to apply yet.
            layout.tabletAsMain = settings.tabletAsMain
            layout.mirrorMode = settings.mirrorMode
            layout.rememberLayout = settings.rememberLayout
            settings.applyLayout(layout)
        }
        syncCurrentProfile()
    }

    private func tearDownServerResources(saveLayout: Bool) {
        if saveLayout {
            captureAndSaveLayout()
        }
        settings.pairingCode = nil
        streamingServer?.expectedPairingCode = nil

        screenCapture?.stopStreaming()
        audioCapture?.stop()
        streamingServer?.stop()
        virtualDisplayManager?.destroyDisplay()

        screenCapture = nil
        audioCapture = nil
        streamingServer = nil
        virtualDisplayManager = nil
        runningMirrorMode = nil
        currentWirelessDevice = nil

        settings.isRunning = false
        settings.displayCreated = false
        settings.clientConnected = false
        settings.currentWirelessDevice = nil
        settings.currentFPS = 0
        settings.currentBitrate = 0
    }

    func stopServer() {
        // captureAndSaveLayout inside teardown already synced the profile
        // while activeProfileKey still pointed at the right tablet.
        tearDownServerResources(saveLayout: true)
        activeProfileKey = nil

        print("⏹️ Server stopped")
    }

    // MARK: - Gesture Properties

    private let eventSource = CGEventSource(stateID: .hidSystemState)
    private var accessibilityWarningShown = false
    private var keyboardAccessibilityWarningShown = false

    /// Exact UTF-16 text this app last typed into the Mac's focused control.
    /// The tablet sends the full desired value each time, so this is the only
    /// state needed to replace it precisely instead of guessing at backspaces.
    private var lastInjectedKeyboardText = ""
    /// The tablet's own mirror of the field. It survives a lost anchor so a
    /// same-length change (Burmese composing merges into one cluster) can still
    /// be located and applied.
    private var lastClientKeyboardText = ""
    /// Set once an arrow/Home/End/Return moved the caret: what we injected is
    /// no longer the text sitting just before the caret, so the next change has
    /// to be applied as a difference instead of a full replace.
    private var keyboardAnchorUnknown = false
    /// Per-keystroke tracing to /tmp/kyimal-kb.log. Only the debug variant
    /// writes it, so the shipped build does no file I/O while typing.
    private let keyboardDebugLogging =
        Bundle.main.bundleIdentifier?.hasSuffix(".debug") ?? false
    private var gestureState: GestureState = .idle
    private var lastTouchTime: UInt64 = 0

    // Touch tracking
    private var touchStartPosition: CGPoint = .zero
    private var touchLastPosition: CGPoint = .zero
    private var touchStartTime: UInt64 = 0
    private var touchLastMoveTime: UInt64 = 0
    private var lastScrollDeltaX: CGFloat = 0
    private var lastScrollDeltaY: CGFloat = 0

    // Double tap tracking
    private var lastTapTime: UInt64 = 0
    private var lastTapPosition: CGPoint = .zero

    // Long press timer
    private var longPressTimer: DispatchWorkItem?

    // 2-finger tracking
    private var initialPinchDistance: CGFloat = 0
    private var lastPinchDistance: CGFloat = 0

    // Momentum scrolling
    private var momentumTimer: Timer?
    private var momentumVelocityX: CGFloat = 0
    private var momentumVelocityY: CGFloat = 0
    private var lastMomentumPosition: CGPoint = .zero

    // MARK: - Touch Entry Point

    func handleTouch(x: Float, y: Float, action: Int, pointerCount: Int = 1, x2: Float = 0, y2: Float = 0) {
        guard settings.touchEnabled else { return }

        if !AXIsProcessTrusted() {
            if !accessibilityWarningShown {
                accessibilityWarningShown = true
                print("⚠️  Accessibility not granted - touch ignored")
                Task { @MainActor in
                    settings.hasAccessibilityPermission = false
                }
            }
            return
        }

        // Map onto the display the tablet is actually showing: in mirror mode
        // that is the physical master, not our virtual clone.
        guard let displayID = screenCapture?.capturedDisplayID ?? virtualDisplayManager?.displayID else { return }
        let bounds = CGDisplayBounds(displayID)

        let p1 = CGPoint(
            x: bounds.origin.x + CGFloat(x) * bounds.width,
            y: bounds.origin.y + CGFloat(y) * bounds.height
        )
        let p2 = CGPoint(
            x: bounds.origin.x + CGFloat(x2) * bounds.width,
            y: bounds.origin.y + CGFloat(y2) * bounds.height
        )

        if pointerCount >= 2 {
            handleTwoFingerTouch(p1: p1, p2: p2, action: action)
        } else {
            handleOneFingerTouch(at: p1, action: action)
        }
    }

    // MARK: - 1-Finger Gesture State Machine

    private func handleOneFingerTouch(at point: CGPoint, action: Int) {
        switch action {
        case 0: oneFingerDown(at: point)
        case 1: oneFingerMove(to: point)
        case 2: oneFingerUp(at: point)
        default: break
        }
    }

    private func oneFingerDown(at point: CGPoint) {
        stopMomentumScroll()
        cancelLongPressTimer()

        touchStartPosition = point
        touchLastPosition = point
        touchStartTime = DispatchTime.now().uptimeNanoseconds
        touchLastMoveTime = touchStartTime
        gestureState = .pending

        // Move cursor to touch position (absolute)
        moveCursor(to: point)

        // Start long press timer
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.gestureState == .pending else { return }
            self.gestureState = .longPressReady
        }
        longPressTimer = timer
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .nanoseconds(Int(GestureThresholds.longPressTime)),
            execute: timer
        )
    }

    private func oneFingerMove(to point: CGPoint) {
        let now = DispatchTime.now().uptimeNanoseconds
        if now - lastTouchTime < GestureThresholds.minTouchInterval { return }
        lastTouchTime = now

        let deltaX = point.x - touchLastPosition.x
        let deltaY = point.y - touchLastPosition.y
        let totalDistance = hypot(point.x - touchStartPosition.x, point.y - touchStartPosition.y)

        switch gestureState {
        case .pending:
            if totalDistance > GestureThresholds.tapMaxDistance {
                cancelLongPressTimer()
                gestureState = .scrolling
                let sx = deltaX * GestureThresholds.scrollSensitivity
                let sy = deltaY * GestureThresholds.scrollSensitivity
                injectScrollEvent(deltaX: sx, deltaY: sy, at: point)
                lastScrollDeltaX = sx
                lastScrollDeltaY = sy
            }

        case .longPressReady:
            if totalDistance > GestureThresholds.tapMaxDistance {
                // Long press + drag → left mouse drag
                gestureState = .dragging
                injectMouseDown(at: touchStartPosition)
                injectMouseDragged(to: point)
            }

        case .scrolling:
            let sx = deltaX * GestureThresholds.scrollSensitivity
            let sy = deltaY * GestureThresholds.scrollSensitivity
            injectScrollEvent(deltaX: sx, deltaY: sy, at: point)
            let timeDelta = now - touchLastMoveTime
            if timeDelta > 0 && timeDelta < 100_000_000 {
                lastScrollDeltaX = sx
                lastScrollDeltaY = sy
            }

        case .dragging:
            injectMouseDragged(to: point)

        default:
            break
        }

        touchLastPosition = point
        touchLastMoveTime = now
    }

    private func oneFingerUp(at point: CGPoint) {
        cancelLongPressTimer()
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = now - touchStartTime
        let distance = hypot(point.x - touchStartPosition.x, point.y - touchStartPosition.y)

        switch gestureState {
        case .pending:
            // Quick release, no movement → tap or double tap
            if distance < GestureThresholds.tapMaxDistance && elapsed < GestureThresholds.tapMaxTime {
                // Check double tap
                let timeSinceLastTap = now - lastTapTime
                let distFromLastTap = hypot(point.x - lastTapPosition.x, point.y - lastTapPosition.y)

                if timeSinceLastTap < GestureThresholds.doubleTapMaxTime
                    && distFromLastTap < GestureThresholds.doubleTapMaxDistance {
                    performDoubleClick(at: point)
                    lastTapTime = 0  // Reset so triple tap doesn't trigger
                } else {
                    performClick(at: point)
                    lastTapTime = now
                    lastTapPosition = point
                }
            }

        case .longPressReady:
            // Held long but didn't drag → right click
            performRightClick(at: point)

        case .scrolling:
            // Check momentum
            let timeSinceLastMove = now - touchLastMoveTime
            if timeSinceLastMove < 50_000_000 {
                let threshold: CGFloat = 2.0
                if abs(lastScrollDeltaX) > threshold || abs(lastScrollDeltaY) > threshold {
                    startMomentumScroll(
                        velocityX: lastScrollDeltaX * 6.0,
                        velocityY: lastScrollDeltaY * 6.0,
                        at: point
                    )
                }
            }

        case .dragging:
            injectMouseUp(at: point)

        default:
            break
        }

        gestureState = .idle
    }

    // MARK: - 2-Finger Gestures

    private func handleTwoFingerTouch(p1: CGPoint, p2: CGPoint, action: Int) {
        let distance = hypot(p2.x - p1.x, p2.y - p1.y)
        let midpoint = CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)

        switch action {
        case 0: // Down
            cancelLongPressTimer()
            stopMomentumScroll()
            gestureState = .idle  // Reset so 2-finger detection starts fresh
            initialPinchDistance = distance
            lastPinchDistance = distance
            touchLastPosition = midpoint

        case 1: // Move
            let distanceChange = abs(distance - initialPinchDistance)
            let midDelta = hypot(midpoint.x - touchLastPosition.x, midpoint.y - touchLastPosition.y)

            // Determine mode if not yet decided
            if gestureState != .twoFingerScroll && gestureState != .pinching {
                if distanceChange > GestureThresholds.pinchMinDistance {
                    gestureState = .pinching
                } else if midDelta > GestureThresholds.tapMaxDistance {
                    gestureState = .twoFingerScroll
                }
            }

            switch gestureState {
            case .twoFingerScroll:
                let dx = (midpoint.x - touchLastPosition.x) * GestureThresholds.scrollSensitivity
                let dy = (midpoint.y - touchLastPosition.y) * GestureThresholds.scrollSensitivity
                injectScrollEvent(deltaX: dx, deltaY: dy, at: midpoint)

            case .pinching:
                let scaleDelta = distance - lastPinchDistance
                // Cmd + scroll = zoom in most Mac apps
                let zoomAmount = Int32(scaleDelta * 0.5)
                if zoomAmount != 0 {
                    injectZoomEvent(delta: zoomAmount, at: midpoint)
                }
                lastPinchDistance = distance

            default:
                break
            }

            touchLastPosition = midpoint

        case 2: // Up
            gestureState = .idle
            // Reset 1-finger tracking so leftover moves don't trigger scroll
            touchStartPosition = .zero
            touchLastPosition = .zero

        default:
            break
        }
    }

    // MARK: - Event Injection

    /// Tablet IME operations. Mouse injection already requires Accessibility;
    /// keyboard injection reuses the same trust check rather than adding a new prompt.
    private func handleKeyboardInput(_ command: KeyboardInputCommand) {
        guard AXIsProcessTrusted() else {
            if !keyboardAccessibilityWarningShown {
                keyboardAccessibilityWarningShown = true
                print("⚠️ Accessibility not granted - tablet keyboard ignored")
                settings.hasAccessibilityPermission = false
            }
            return
        }

        switch command {
        case let .text(deleteBefore, text):
            // The tablet always sends the complete new value, so the reliable
            // primitive is "select exactly what we typed last time, then type
            // the new value". Counting backspaces cannot work: Android counts
            // graphemes, the Mac deletes characters, and Burmese clusters make
            // the two disagree — which left duplicated prefixes behind.
            replaceInjectedKeyboardText(with: text, hintedDelete: deleteBefore)
        case let .key(code, modifiers):
            kbLog("key code=\(code) mods=\(modifiers)")
            // Anything that moves the caret invalidates our tail model.
            if Self.caretMovingKeyCodes.contains(code) {
                lastInjectedKeyboardText = ""
                keyboardAnchorUnknown = true
            }
            injectKeyboardKey(code, modifiers: modifiers)
        }
    }

    /// Virtual key codes that move the insertion point or leave the field.
    private static let caretMovingKeyCodes: Set<UInt8> = [
        36, 48, 53, 115, 119, 123, 124, 125, 126
    ]

    /// Debug-only proof that the field really ends with what we meant to type.
    private func verifyInjectedKeyboardText(_ text: String) {
        guard keyboardDebugLogging else { return }
        // The target app processes the posted event on its own thread, so give
        // it a moment before reading the field back.
        Thread.sleep(forTimeInterval: 0.03)
        guard let snapshot = focusedTextField() else {
            kbLog("verify=no-ax")
            return
        }
        let value = snapshot.value as NSString
        let caret = snapshot.caretUTF16 ?? value.length
        let length = text.utf16.count
        let ok: Bool
        if caret >= length, caret <= value.length {
            ok = value.substring(with: NSRange(location: caret - length, length: length)) == text
        } else {
            ok = false
        }
        kbLog("verify match=\(ok) valueLen=\(value.length) caret=\(caret) want=\(length)")
    }

    private func replaceInjectedKeyboardText(with text: String, hintedDelete: Int) {
        let previous = lastInjectedKeyboardText
        let clientPrevious = lastClientKeyboardText
        lastClientKeyboardText = text
        kbLog("recv del=\(hintedDelete) len=\(text.utf16.count) sig=\(Self.signature(text))")

        // An empty value with nothing to delete is the tablet's "new typing
        // session" marker: forget the anchor so the next keystroke appends
        // instead of overwriting the previous session's text.
        if text.isEmpty, hintedDelete == 0 {
            kbLog("reset-anchor prevLen=\(previous.utf16.count)")
            lastInjectedKeyboardText = ""
            keyboardAnchorUnknown = false
            return
        }

        // The caret was moved by an arrow/Home/End, so what we typed is no
        // longer the text just before it. Typing the whole mirror again would
        // duplicate the word, so only the difference is applied.
        if keyboardAnchorUnknown {
            applyKeyboardDelta(text, deletedGraphemes: hintedDelete, clientPrevious: clientPrevious)
            return
        }

        if let snapshot = focusedTextField() {
            let value = snapshot.value as NSString
            let caret = snapshot.caretUTF16 ?? value.length
            let selectionLength = snapshot.selectionLength
            let previousLength = previous.utf16.count

            var start = -1
            if selectionLength == 0 {
                if previousLength == 0 {
                    start = caret
                } else if caret >= previousLength, caret <= value.length {
                    let candidate = NSRange(location: caret - previousLength, length: previousLength)
                    if value.substring(with: candidate) == previous {
                        start = caret - previousLength
                    }
                }
                // The anchor can be stale after the user clicks elsewhere on the
                // Mac. Look for our text just before the caret instead of
                // blindly deleting characters that may not be ours.
                if start < 0, previousLength > 0, caret > 0 {
                    let found = value.range(
                        of: previous,
                        options: .backwards,
                        range: NSRange(location: 0, length: min(caret, value.length))
                    )
                    if found.location != NSNotFound {
                        start = found.location
                        kbLog("anchor=search hit=\(found.location) len=\(found.length)")
                    }
                }
            }

            if start >= 0 {
                let length = caret - start
                let selected =
                    length == 0 || setSelectedRange(snapshot.element, location: start, length: length)
                if selected {
                    kbLog(
                        "mode=select role=\(snapshot.role) valueLen=\(value.length) "
                            + "caret=\(caret) prevLen=\(previousLength) sel=\(length)"
                    )
                    if text.isEmpty {
                        // Typing nothing does not remove a selection; one
                        // backspace does, and it works in every text view.
                        injectKeyboardKey(51, modifiers: 0)
                    } else {
                        injectUnicodeText(text)
                    }
                    lastInjectedKeyboardText = text
                    verifyInjectedKeyboardText(text)
                    return
                }
            }

            // Accessibility gave us the field but no anchor we can trust. Typing
            // without deleting can duplicate a tail, but deleting text we cannot
            // identify is worse: it destroys the user's own content.
            kbLog(
                "mode=insert-only role=\(snapshot.role) valueLen=\(value.length) "
                    + "caret=\(caret) prevLen=\(previousLength) selLen=\(selectionLength)"
            )
            injectUnicodeText(text)
            lastInjectedKeyboardText = text
            return
        }

        // No Accessibility text value at all (Electron, some web views). Fall
        // back to the blind path, which is correct whenever the tablet's
        // grapheme count matches the Mac's character count.
        kbLog("mode=backspace-fallback reason=no-ax del=\(hintedDelete)")
        for _ in 0..<min(hintedDelete, 1_024) {
            injectKeyboardKey(51, modifiers: 0) // Backspace
            Thread.sleep(forTimeInterval: 0.003)
        }
        injectUnicodeText(text)
        lastInjectedKeyboardText = text
    }

    /// Apply a tablet text change when the caret has moved since we last typed.
    ///
    /// The tablet always sends "delete the whole mirror, insert the whole new
    /// value", so the new value begins with the mirror it just asked us to
    /// remove. Only the part beyond that is genuinely new — inserting it at the
    /// caret is exactly what the user typed. A shorter value means the client
    /// removed characters, which becomes that many backspaces.
    private func applyKeyboardDelta(
        _ text: String,
        deletedGraphemes: Int,
        clientPrevious: String
    ) {
        let graphemes = Array(text)

        if deletedGraphemes > 0, graphemes.count > deletedGraphemes {
            let appended = String(graphemes[deletedGraphemes...])
            kbLog("mode=delta-append del=\(deletedGraphemes) len=\(appended.utf16.count)")
            injectUnicodeText(appended)
            lastInjectedKeyboardText = ""
            verifyInjectedKeyboardText(appended)
            return
        }

        if deletedGraphemes > graphemes.count {
            let count = min(deletedGraphemes - graphemes.count, 1_024)
            kbLog("mode=delta-delete count=\(count)")
            for _ in 0..<count {
                injectKeyboardKey(51, modifiers: 0) // Backspace
                Thread.sleep(forTimeInterval: 0.003)
            }
            lastInjectedKeyboardText = ""
            return
        }

        // Same length: the change happened inside the mirror. Burmese composing
        // does this constantly (က → ကြ is still one cluster), so the old mirror
        // is located in the field and replaced instead of being skipped.
        if !clientPrevious.isEmpty, let snapshot = focusedTextField() {
            let value = snapshot.value as NSString
            let caret = snapshot.caretUTF16 ?? value.length
            let found = value.range(
                of: clientPrevious,
                options: .backwards,
                range: NSRange(location: 0, length: min(caret, value.length))
            )
            if found.location != NSNotFound,
               setSelectedRange(snapshot.element, location: found.location, length: found.length) {
                kbLog("mode=delta-reselect at=\(found.location) len=\(found.length)")
                if text.isEmpty {
                    injectKeyboardKey(51, modifiers: 0)
                } else {
                    injectUnicodeText(text)
                }
                lastInjectedKeyboardText = ""
                verifyInjectedKeyboardText(text)
                return
            }
        }

        kbLog("mode=delta-skip del=\(deletedGraphemes) len=\(text.utf16.count)")
    }

    private struct FocusedTextField {
        let element: AXUIElement
        let role: String
        let value: String
        let caretUTF16: Int?
        let selectionLength: Int
    }

    /// Best-effort read of the focused control. Returns nil for apps that do not
    /// publish a text value through Accessibility (some Electron/web views).
    private func focusedTextField() -> FocusedTextField? {
        let system = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            system,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success, let focusedRef else { return nil }
        let element = focusedRef as! AXUIElement

        var roleRef: CFTypeRef?
        let role =
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef) == .success
            ? (roleRef as? String ?? "") : ""

        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let value = valueRef as? String else { return nil }

        var caret: Int?
        var selectionLength = 0
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        ) == .success, let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) {
                selectionLength = range.length
                caret = range.location + range.length
            }
        }
        return FocusedTextField(
            element: element,
            role: role,
            value: value,
            caretUTF16: caret,
            selectionLength: selectionLength
        )
    }

    private func setSelectedRange(_ element: AXUIElement, location: Int, length: Int) -> Bool {
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &settable
        ) == .success, settable.boolValue else { return false }
        var range = CFRange(location: location, length: length)
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            value
        ) == .success
    }

    /// FNV-1a over UTF-16 units, mirrored on the tablet so both logs can be
    /// lined up when the wire path is in doubt.
    private static func signature(_ value: String) -> String {
        var hash: UInt32 = 2_166_136_261
        for unit in value.utf16 {
            hash ^= UInt32(unit)
            hash = hash &* 16_777_619
        }
        return String(format: "%08x", hash)
    }

    private func kbLog(_ message: String) {
        guard keyboardDebugLogging else { return }
        let line = "\(Date().timeIntervalSince1970) \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/kyimal-kb.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func injectKeyboardKey(_ code: UInt8, modifiers: UInt8) {
        var flags: CGEventFlags = []
        if modifiers & 0x01 != 0 { flags.insert(.maskShift) }
        if modifiers & 0x02 != 0 { flags.insert(.maskControl) }
        if modifiers & 0x04 != 0 { flags.insert(.maskAlternate) }
        if modifiers & 0x08 != 0 { flags.insert(.maskCommand) }

        // Modifiers are pressed and released for real, not just carried as
        // flags. Stateful UI needs the transition: the ⌘Tab switcher opens on
        // Command+Tab and only closes when Command is let go, which a flags-only
        // event never reports.
        let held = Self.modifierKeyCodes.filter { modifiers & $0.bit != 0 }
        for modifier in held {
            postKeyEvent(modifier.code, keyDown: true, flags: flags)
        }

        postKeyEvent(CGKeyCode(code), keyDown: true, flags: flags)
        postKeyEvent(CGKeyCode(code), keyDown: false, flags: flags)

        for modifier in held.reversed() {
            postKeyEvent(modifier.code, keyDown: false, flags: [])
        }
    }

    /// One modifier bit, the virtual key code that produces it, and the
    /// CGEventFlags bit it maps to. A named struct instead of a three-element
    /// tuple so the mapping stays self-describing.
    private struct ModifierKey {
        let bit: UInt8
        let code: CGKeyCode
        let flag: CGEventFlags
    }

    /// Modifier bits, in the order a real keyboard presses them, with their
    /// virtual key codes.
    private static let modifierKeyCodes: [ModifierKey] = [
        ModifierKey(bit: 0x01, code: 56, flag: .maskShift),
        ModifierKey(bit: 0x02, code: 59, flag: .maskControl),
        ModifierKey(bit: 0x04, code: 58, flag: .maskAlternate),
        ModifierKey(bit: 0x08, code: 55, flag: .maskCommand)
    ]

    private func postKeyEvent(
        _ keyCode: CGKeyCode,
        keyDown: Bool,
        flags: CGEventFlags
    ) {
        guard let event = CGEvent(keyboardEventSource: eventSource, virtualKey: keyCode, keyDown: keyDown) else {
            return
        }
        event.flags = flags
        event.post(tap: .cghidEventTap)
    }

    /// Unicode string injection is what makes Burmese possible: key codes only
    /// describe the Mac's active layout, while these UTF-16 units go straight
    /// into the focused text control.
    private func injectUnicodeText(_ text: String) {
        guard !text.isEmpty else { return }
        var chunk = ""
        var unitCount = 0

        func flush() {
            guard !chunk.isEmpty else { return }
            postUnicodeChunk(chunk)
            chunk = ""
            unitCount = 0
        }

        for character in text {
            let width = Array(String(character).utf16).count
            if unitCount + width > 32 { flush() }
            chunk.append(character)
            unitCount += width
        }
        flush()
    }

    private func postUnicodeChunk(_ chunk: String) {
        let units: [UniChar] = Array(chunk.utf16)
        guard !units.isEmpty,
              let event = CGEvent(keyboardEventSource: eventSource, virtualKey: 0, keyDown: true) else { return }
        event.flags = []
        units.withUnsafeBufferPointer { buffer in
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: buffer.baseAddress)
        }
        event.post(tap: .cghidEventTap)
    }

    private func moveCursor(to point: CGPoint) {
        if let event = CGEvent(mouseEventSource: eventSource, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left) {
            event.post(tap: .cghidEventTap)
        }
    }

    private func performClick(at point: CGPoint) {
        if let down = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left) {
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            up.post(tap: .cghidEventTap)
        }
    }

    private func performDoubleClick(at point: CGPoint) {
        if let down = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left) {
            down.setIntegerValueField(.mouseEventClickState, value: 2)
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
            up.setIntegerValueField(.mouseEventClickState, value: 2)
            up.post(tap: .cghidEventTap)
        }
    }

    private func performRightClick(at point: CGPoint) {
        if let down = CGEvent(mouseEventSource: eventSource, mouseType: .rightMouseDown, mouseCursorPosition: point, mouseButton: .right) {
            down.post(tap: .cghidEventTap)
        }
        if let up = CGEvent(mouseEventSource: eventSource, mouseType: .rightMouseUp, mouseCursorPosition: point, mouseButton: .right) {
            up.post(tap: .cghidEventTap)
        }
    }

    private func injectMouseDown(at point: CGPoint) {
        if let event = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left) {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
    }

    private func injectMouseDragged(to point: CGPoint) {
        if let event = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left) {
            event.post(tap: .cghidEventTap)
        }
    }

    private func injectMouseUp(at point: CGPoint) {
        if let event = CGEvent(mouseEventSource: eventSource, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) {
            event.post(tap: .cghidEventTap)
        }
    }

    private func injectScrollEvent(deltaX: CGFloat, deltaY: CGFloat, at position: CGPoint) {
        guard let scrollEvent = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(deltaY),
            wheel2: Int32(deltaX),
            wheel3: 0
        ) else { return }
        scrollEvent.location = position
        scrollEvent.post(tap: .cghidEventTap)
    }

    private func injectZoomEvent(delta: Int32, at position: CGPoint) {
        guard let scrollEvent = CGEvent(
            scrollWheelEvent2Source: eventSource,
            units: .pixel,
            wheelCount: 1,
            wheel1: delta,
            wheel2: 0,
            wheel3: 0
        ) else { return }
        scrollEvent.location = position
        // Set Cmd flag for zoom
        scrollEvent.flags = .maskCommand
        scrollEvent.post(tap: .cghidEventTap)
    }

    // MARK: - Long Press Timer

    private func cancelLongPressTimer() {
        longPressTimer?.cancel()
        longPressTimer = nil
    }

    // MARK: - Momentum Scrolling

    private func startMomentumScroll(velocityX: CGFloat, velocityY: CGFloat, at position: CGPoint) {
        stopMomentumScroll()
        momentumVelocityX = velocityX
        momentumVelocityY = velocityY
        lastMomentumPosition = position
        momentumTimer = Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { [weak self] _ in
            self?.momentumTick()
        }
    }

    private func momentumTick() {
        let decay: CGFloat = 0.92
        let minVelocity: CGFloat = 0.5

        if abs(momentumVelocityX) < minVelocity && abs(momentumVelocityY) < minVelocity {
            stopMomentumScroll()
            return
        }

        injectScrollEvent(deltaX: momentumVelocityX, deltaY: momentumVelocityY, at: lastMomentumPosition)
        momentumVelocityX *= decay
        momentumVelocityY *= decay
    }

    private func stopMomentumScroll() {
        momentumTimer?.invalidate()
        momentumTimer = nil
        momentumVelocityX = 0
        momentumVelocityY = 0
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop momentum scrolling
        stopMomentumScroll()

        // Stop server and cleanup
        stopServer()

        // Cancel all combine subscriptions
        cancellables.removeAll()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }
}

// MARK: - Menu bar quick actions

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        // Live status line (not clickable)
        let statusTitle: String
        if settings.isRunning {
            if settings.clientConnected {
                let device = settings.currentWirelessDevice ?? "tablet"
                statusTitle = "🟢 Connected — \(device)"
            } else {
                statusTitle = "🟡 Waiting for tablet on port \(settings.port)"
            }
        } else {
            statusTitle = "⚪️ Server stopped"
        }
        let statusLine = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())

        // Start / Stop
        let toggle = NSMenuItem(
            title: settings.isRunning ? "Stop Streaming" : "Start Streaming",
            action: #selector(toggleServerFromMenu),
            keyEquivalent: "t"
        )
        toggle.target = self
        // Mirror the settings-window Start button: starting needs the Screen
        // Recording permission, stopping is always allowed.
        toggle.isEnabled = settings.isRunning || settings.hasScreenRecordingPermission
        menu.addItem(toggle)

        // Connection mode (switching while running restarts the server, same
        // as changing it in the settings window)
        let modeMenu = NSMenu()
        modeMenu.autoenablesItems = false
        let usb = NSMenuItem(title: "USB", action: #selector(selectUSBMode), keyEquivalent: "")
        usb.target = self
        usb.state = settings.connectionMode == .usb ? .on : .off
        modeMenu.addItem(usb)
        let wireless = NSMenuItem(title: "Wireless", action: #selector(selectWirelessMode), keyEquivalent: "")
        wireless.target = self
        wireless.state = settings.connectionMode == .wireless ? .on : .off
        modeMenu.addItem(wireless)
        let modeItem = NSMenuItem(title: "Connection Mode", action: nil, keyEquivalent: "")
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: "s")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Kyi Mal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}
