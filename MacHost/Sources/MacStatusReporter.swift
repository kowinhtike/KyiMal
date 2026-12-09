import Foundation

/// A read-only health snapshot the Mac sends to a status-capable tablet.
///
/// The tablet is the only usable screen on a headless Mac, so this payload is
/// deliberately self-describing and tolerant: every field is a plain JSON
/// value, and the client renders missing/unknown values as "unknown" instead
/// of disconnecting. Nothing here changes Mac settings — commands are a
/// separate, capability-gated message.
enum MacStatusReporter {
    static let schemaVersion = 1

    struct Snapshot: Encodable {
        let schema: Int
        let app: AppState
        let permissions: PermissionState
        let server: ServerState
        let client: ClientState
        let display: DisplayState
        let pipeline: PipelineState
        let audio: AudioState
        /// Loopback helper that can launch the app when the server is down.
        let wake: WakeState
        /// Editable settings for the tablet's remote settings page. Excludes
        /// port and pairing tokens, which would break the control connection.
        let settings: SettingsState
        let lastError: String?
        let updatedAt: String
    }

    struct SettingsState: Encodable {
        let preset: String
        let resolution: String
        let rotation: Int
        let dynamicOrientation: Bool
        let flipHorizontal: Bool
        let flipVertical: Bool
        let hiDPI: Bool
        let refreshRate: Int
        let bitrate: Int
        let quality: String
        let gamingBoost: Bool
        let touchEnabled: Bool
        let tabletAsMain: Bool
        let mirrorMode: Bool
        let rememberLayout: Bool
        let audioMode: String
        let autoStart: Bool
        let startupMode: String
        let connectionMode: String
    }

    struct WakeState: Encodable {
        let installed: Bool
        let port: Int
        let token: String?
    }

    struct AppState: Encodable {
        let name: String
        let running: Bool
        let launchAtLogin: Bool
    }

    struct PermissionState: Encodable {
        let screenRecording: Bool
        let accessibility: Bool
    }

    struct ServerState: Encodable {
        let running: Bool
        let listening: Bool
        let port: Int
        let mode: String
        let adbInstalled: Bool
        let usbDeviceConnected: Bool
        let adbReverseConfigured: Bool
        let listeningAddress: String?
    }

    struct ClientState: Encodable {
        let connected: Bool
        let name: String?
        let statusCapable: Bool
        let audioCapable: Bool
    }

    struct DisplayState: Encodable {
        let created: Bool
        let width: Int
        let height: Int
        let rotation: Int
        let dynamicOrientation: Bool
        let preset: String
        let tabletAsMain: Bool
    }

    struct PipelineState: Encodable {
        let captureMethod: String
        let fps: Double
        let bitrateMbps: Double
        let droppedFrames: UInt64
    }

    struct AudioState: Encodable {
        let mode: String
        let capturing: Bool
        let muted: Bool
        let outputMuted: Bool
    }

    static func make(
        settings: DisplaySettings,
        server: StreamingServer?,
        capture: ScreenCapture?,
        audioCapture: AudioCapture?,
        launchAtLogin: Bool,
        wake: WakeState,
        lastError: String?,
        now: Date = Date()
    ) -> Snapshot {
        let size = settings.resolutionSize
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]

        return Snapshot(
            schema: Self.schemaVersion,
            app: AppState(
                name: "Kyi Mal",
                running: true,
                launchAtLogin: launchAtLogin
            ),
            permissions: PermissionState(
                screenRecording: settings.hasScreenRecordingPermission,
                accessibility: settings.hasAccessibilityPermission
            ),
            server: ServerState(
                running: settings.isRunning,
                listening: server?.boundPort != nil,
                port: Int(settings.port),
                mode: settings.connectionMode.rawValue,
                adbInstalled: settings.adbInstalled,
                usbDeviceConnected: settings.usbDeviceConnected,
                adbReverseConfigured: settings.adbReverseConfigured,
                listeningAddress: settings.listeningAddress
            ),
            client: ClientState(
                connected: server?.isClientConnected ?? false,
                name: server?.connectedClientName,
                statusCapable: server?.isStatusClientConnected ?? false,
                audioCapable: server?.isAudioClientConnected ?? false
            ),
            display: DisplayState(
                created: settings.displayCreated,
                width: size.width,
                height: size.height,
                rotation: settings.rotation,
                dynamicOrientation: settings.dynamicOrientation,
                preset: settings.activePreset,
                tabletAsMain: settings.tabletAsMain
            ),
            pipeline: PipelineState(
                captureMethod: settings.captureMethod,
                fps: settings.currentFPS,
                bitrateMbps: settings.currentBitrate,
                droppedFrames: server?.droppedFrames ?? 0
            ),
            audio: AudioState(
                mode: settings.audioOutputMode.rawValue,
                capturing: audioCapture != nil,
                muted: settings.audioOutputMode != .tabletOnly,
                outputMuted: SystemOutputMuter.shared.isCurrentlyMuted
            ),
            wake: wake,
            settings: SettingsState(
                preset: settings.activePreset,
                resolution: settings.resolution,
                rotation: settings.rotation,
                dynamicOrientation: settings.dynamicOrientation,
                flipHorizontal: settings.flipHorizontal,
                flipVertical: settings.flipVertical,
                hiDPI: settings.hiDPI,
                refreshRate: settings.refreshRate,
                bitrate: settings.bitrate,
                quality: settings.quality,
                gamingBoost: settings.gamingBoost,
                touchEnabled: settings.touchEnabled,
                tabletAsMain: settings.tabletAsMain,
                mirrorMode: settings.mirrorMode,
                rememberLayout: settings.rememberLayout,
                audioMode: settings.audioOutputMode.rawValue,
                autoStart: settings.autoStartStreamingOnLaunch,
                startupMode: settings.startupMode.rawValue,
                connectionMode: settings.connectionMode.rawValue
            ),
            lastError: lastError.flatMap { $0.isEmpty ? nil : $0 },
            updatedAt: formatter.string(from: now)
        )
    }

    static func data(
        settings: DisplaySettings,
        server: StreamingServer?,
        capture: ScreenCapture?,
        audioCapture: AudioCapture?,
        launchAtLogin: Bool,
        wake: WakeState,
        lastError: String?
    ) -> Data? {
        let snapshot = make(
            settings: settings,
            server: server,
            capture: capture,
            audioCapture: audioCapture,
            launchAtLogin: launchAtLogin,
            wake: wake,
            lastError: lastError
        )
        return try? JSONEncoder().encode(snapshot)
    }
}
