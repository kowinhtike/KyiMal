package com.sidescreen.app

import org.json.JSONObject

/**
 * Wire additions for the headless-rescue P0 flow.
 *
 * Type 22 is a payload-free capability opt-in sent before type 8. Type 23 is a
 * JSON snapshot from the Mac, sent only after that opt-in. Type 24 is a
 * high-bit-encoded ASCII command; old hosts skip its payload byte-by-byte.
 */
object MacStatusWire {
    const val CLIENT_SUPPORTS_MAC_STATUS: Int = 22
    const val MAC_STATUS_SNAPSHOT: Int = 23
    const val APPLY_HEADLESS_PRESET: Int = 24
    const val APPLY_MAC_SETTINGS: Int = 25
    const val START_MAC_SERVER: Int = 26

    private const val RESCUE_COMMAND_JSON = "{\"cmd\":\"headless_rescue\",\"v\":1}"
    private const val SETTINGS_COMMAND = "set_mac_settings"

    /** Editable Mac settings mirrored from the snapshot's `settings` object. */
    data class MacSettings(
        val preset: String,
        val resolution: String,
        val rotation: Int,
        val dynamicOrientation: Boolean,
        val flipHorizontal: Boolean,
        val flipVertical: Boolean,
        val hiDPI: Boolean,
        val refreshRate: Int,
        val bitrate: Int,
        val quality: String,
        val gamingBoost: Boolean,
        val touchEnabled: Boolean,
        val tabletAsMain: Boolean,
        val mirrorMode: Boolean,
        val rememberLayout: Boolean,
        val audioMode: String,
        val autoStart: Boolean,
        val startupMode: String,
        val connectionMode: String,
    )

    /** Loopback wake helper details advertised in the health snapshot. */
    data class WakeTarget(val port: Int, val token: String)

    /** Type 24 packet: `{"cmd":"headless_rescue","v":1}` in 7-bit safe bytes. */
    fun encodeHeadlessRescueCommand(): ByteArray = encodeCommand(APPLY_HEADLESS_PRESET, RESCUE_COMMAND_JSON)

    /** Type 26: one high-bit padding byte so old hosts skip it harmlessly. */
    fun encodeStartServerCommand(): ByteArray = byteArrayOf(START_MAC_SERVER.toByte(), 0x81.toByte())

    /** One-line command understood by the Mac's loopback wake helper. */
    fun encodeWakeLine(token: String): ByteArray = "KYML1 $token\n".toByteArray(Charsets.US_ASCII)

    /** Type 25 packet carrying the full editable settings object. */
    fun encodeMacSettingsCommand(settings: MacSettings): ByteArray {
        // Built by hand instead of JSONObject so the wire encoding can be
        // unit-tested on the local JVM (android.jar stubs throw on org.json).
        val body =
            "{\"cmd\":\"$SETTINGS_COMMAND\",\"v\":1,\"settings\":{" +
                "\"preset\":${jsonString(settings.preset)}," +
                "\"resolution\":${jsonString(settings.resolution)}," +
                "\"rotation\":${settings.rotation}," +
                "\"dynamicOrientation\":${settings.dynamicOrientation}," +
                "\"flipHorizontal\":${settings.flipHorizontal}," +
                "\"flipVertical\":${settings.flipVertical}," +
                "\"hiDPI\":${settings.hiDPI}," +
                "\"refreshRate\":${settings.refreshRate}," +
                "\"bitrate\":${settings.bitrate}," +
                "\"quality\":${jsonString(settings.quality)}," +
                "\"gamingBoost\":${settings.gamingBoost}," +
                "\"touchEnabled\":${settings.touchEnabled}," +
                "\"tabletAsMain\":${settings.tabletAsMain}," +
                "\"mirrorMode\":${settings.mirrorMode}," +
                "\"rememberLayout\":${settings.rememberLayout}," +
                "\"audioMode\":${jsonString(settings.audioMode)}," +
                "\"autoStart\":${settings.autoStart}," +
                "\"startupMode\":${jsonString(settings.startupMode)}," +
                "\"connectionMode\":${jsonString(settings.connectionMode)}" +
                "}}"
        return encodeCommandWithLength(APPLY_MAC_SETTINGS, body)
    }

    /** High-bit length prefix so the host can wait for a full TCP payload. */
    private fun encodeCommandWithLength(
        type: Int,
        json: String,
    ): ByteArray {
        val payload =
            json
                .toByteArray(Charsets.US_ASCII)
                .map { (0x80 or (it.toInt() and 0x7F)).toByte() }
                .toByteArray()
        // Four 7-bit groups encode 28 bits; the first group starts at bit 21,
        // not bit 24 (that would need five groups and overflow a 4-byte
        // prefix by 8x once decoded).
        val length =
            ByteArray(4) { i ->
                (0x80 or ((payload.size shr (21 - 7 * i)) and 0x7F)).toByte()
            }
        return byteArrayOf(type.toByte()) + length + payload
    }

    private fun jsonString(value: String): String = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"") + "\""

    private fun encodeCommand(
        type: Int,
        json: String,
    ): ByteArray {
        val payload =
            json
                .toByteArray(Charsets.US_ASCII)
                .map { (0x80 or (it.toInt() and 0x7F)).toByte() }
                .toByteArray()
        return byteArrayOf(type.toByte()) + payload
    }

    data class Snapshot(
        val appRunning: Boolean,
        val launchAtLogin: Boolean,
        val screenRecording: Boolean,
        val accessibility: Boolean,
        val serverRunning: Boolean,
        val listening: Boolean,
        val port: Int,
        val mode: String,
        val adbInstalled: Boolean,
        val usbDeviceConnected: Boolean,
        val adbReverseConfigured: Boolean,
        val clientConnected: Boolean,
        val clientName: String?,
        val statusCapable: Boolean,
        val audioCapable: Boolean,
        val displayCreated: Boolean,
        val width: Int,
        val height: Int,
        val rotation: Int,
        val dynamicOrientation: Boolean,
        val preset: String,
        val tabletAsMain: Boolean,
        val captureMethod: String,
        val fps: Double,
        val bitrateMbps: Double,
        val droppedFrames: Int,
        val audioMode: String,
        val capturing: Boolean,
        val muted: Boolean,
        val outputMuted: Boolean,
        val settings: MacSettings?,
        val wake: WakeTarget?,
        val lastError: String?,
        val updatedAt: String,
    )

    fun parse(json: String): Snapshot? =
        runCatching {
            val root = JSONObject(json)
            val app = root.optJSONObject("app")
            val permissions = root.optJSONObject("permissions")
            val server = root.optJSONObject("server")
            val client = root.optJSONObject("client")
            val display = root.optJSONObject("display")
            val pipeline = root.optJSONObject("pipeline")
            val audio = root.optJSONObject("audio")
            val settingsObject = root.optJSONObject("settings")
            val wakeObject = root.optJSONObject("wake")
            val wakeTarget =
                wakeObject?.let { w ->
                    val token = w.optString("token", "")
                    if (w.optBoolean("installed", false) && token.length == 64) {
                        WakeTarget(port = w.optInt("port", 54322), token = token)
                    } else {
                        null
                    }
                }
            val editable =
                settingsObject?.let { s ->
                    MacSettings(
                        preset = s.optString("preset", "custom"),
                        resolution = s.optString("resolution", "1920x1200"),
                        rotation = s.optInt("rotation", 0),
                        dynamicOrientation = s.optBoolean("dynamicOrientation", false),
                        flipHorizontal = s.optBoolean("flipHorizontal", false),
                        flipVertical = s.optBoolean("flipVertical", false),
                        hiDPI = s.optBoolean("hiDPI", false),
                        refreshRate = s.optInt("refreshRate", 60),
                        bitrate = s.optInt("bitrate", 1000),
                        quality = s.optString("quality", "medium"),
                        gamingBoost = s.optBoolean("gamingBoost", false),
                        touchEnabled = s.optBoolean("touchEnabled", true),
                        tabletAsMain = s.optBoolean("tabletAsMain", false),
                        mirrorMode = s.optBoolean("mirrorMode", false),
                        rememberLayout = s.optBoolean("rememberLayout", true),
                        audioMode = s.optString("audioMode", "tabletOnly"),
                        autoStart = s.optBoolean("autoStart", false),
                        startupMode = s.optString("startupMode", "usb"),
                        connectionMode = s.optString("connectionMode", s.optString("startupMode", "usb")),
                    )
                }

            Snapshot(
                appRunning = app?.optBoolean("running", false) ?: false,
                launchAtLogin = app?.optBoolean("launchAtLogin", false) ?: false,
                screenRecording = permissions?.optBoolean("screenRecording", false) ?: false,
                accessibility = permissions?.optBoolean("accessibility", false) ?: false,
                serverRunning = server?.optBoolean("running", false) ?: false,
                listening = server?.optBoolean("listening", false) ?: false,
                port = server?.optInt("port", 0) ?: 0,
                mode = server?.optString("mode", "unknown") ?: "unknown",
                adbInstalled = server?.optBoolean("adbInstalled", false) ?: false,
                usbDeviceConnected = server?.optBoolean("usbDeviceConnected", false) ?: false,
                adbReverseConfigured = server?.optBoolean("adbReverseConfigured", false) ?: false,
                clientConnected = client?.optBoolean("connected", false) ?: false,
                clientName = nullableString(client?.opt("name")),
                statusCapable = client?.optBoolean("statusCapable", false) ?: false,
                audioCapable = client?.optBoolean("audioCapable", false) ?: false,
                displayCreated = display?.optBoolean("created", false) ?: false,
                width = display?.optInt("width", 0) ?: 0,
                height = display?.optInt("height", 0) ?: 0,
                rotation = display?.optInt("rotation", 0) ?: 0,
                dynamicOrientation = display?.optBoolean("dynamicOrientation", false) ?: false,
                preset = display?.optString("preset", "unknown") ?: "unknown",
                tabletAsMain = display?.optBoolean("tabletAsMain", false) ?: false,
                captureMethod = pipeline?.optString("captureMethod", "unknown") ?: "unknown",
                fps = pipeline?.optDouble("fps", 0.0) ?: 0.0,
                bitrateMbps = pipeline?.optDouble("bitrateMbps", 0.0) ?: 0.0,
                droppedFrames = pipeline?.optInt("droppedFrames", 0) ?: 0,
                audioMode = audio?.optString("mode", "unknown") ?: "unknown",
                capturing = audio?.optBoolean("capturing", false) ?: false,
                muted = audio?.optBoolean("muted", false) ?: false,
                outputMuted = audio?.optBoolean("outputMuted", false) ?: false,
                settings = editable,
                wake = wakeTarget,
                lastError = nullableString(root.opt("lastError")),
                updatedAt = root.optString("updatedAt", ""),
            )
        }.getOrNull()

    private fun nullableString(value: Any?): String? =
        if (value == null || value == JSONObject.NULL || value.toString().isEmpty()) null else value.toString()
}
