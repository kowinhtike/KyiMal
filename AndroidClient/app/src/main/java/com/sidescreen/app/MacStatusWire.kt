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

    private const val RESCUE_COMMAND_JSON = "{\"cmd\":\"headless_rescue\",\"v\":1}"

    /** Type 24 packet: `{"cmd":"headless_rescue","v":1}` in 7-bit safe bytes. */
    fun encodeHeadlessRescueCommand(): ByteArray {
        val payload =
            RESCUE_COMMAND_JSON
                .toByteArray(Charsets.US_ASCII)
                .map { (0x80 or (it.toInt() and 0x7F)).toByte() }
                .toByteArray()
        return byteArrayOf(APPLY_HEADLESS_PRESET.toByte()) + payload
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
                lastError = nullableString(root.opt("lastError")),
                updatedAt = root.optString("updatedAt", ""),
            )
        }.getOrNull()

    private fun nullableString(value: Any?): String? =
        if (value == null || value == JSONObject.NULL || value.toString().isEmpty()) null else value.toString()
}
