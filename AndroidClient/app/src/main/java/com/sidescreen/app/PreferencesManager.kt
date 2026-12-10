package com.sidescreen.app

import android.content.Context
import android.content.SharedPreferences

class PreferencesManager(
    context: Context,
) {
    private val prefs: SharedPreferences = context.getSharedPreferences("app_prefs", Context.MODE_PRIVATE)

    var showStatsOverlay: Boolean
        get() = prefs.getBoolean("show_stats", true)
        set(value) = prefs.edit().putBoolean("show_stats", value).apply()

    var overlayOpacity: Float
        get() = prefs.getFloat("overlay_opacity", 0.8f)
        set(value) = prefs.edit().putFloat("overlay_opacity", value).apply()

    var overlayX: Float
        get() = prefs.getFloat("overlay_x", -1f)
        set(value) = prefs.edit().putFloat("overlay_x", value).apply()

    var overlayY: Float
        get() = prefs.getFloat("overlay_y", -1f)
        set(value) = prefs.edit().putFloat("overlay_y", value).apply()

    // Last dragged position of the floating keyboard button, in parent pixels.
    // Negative means "never dragged" — keep the layout default (top-left).
    var keyboardButtonX: Float
        get() = prefs.getFloat("keyboard_button_x", -1f)
        set(value) = prefs.edit().putFloat("keyboard_button_x", value).apply()

    var keyboardButtonY: Float
        get() = prefs.getFloat("keyboard_button_y", -1f)
        set(value) = prefs.edit().putFloat("keyboard_button_y", value).apply()

    // Same idea for the modifier row that appears while typing.
    var modifierRowX: Float
        get() = prefs.getFloat("modifier_row_x", -1f)
        set(value) = prefs.edit().putFloat("modifier_row_x", value).apply()

    var modifierRowY: Float
        get() = prefs.getFloat("modifier_row_y", -1f)
        set(value) = prefs.edit().putFloat("modifier_row_y", value).apply()

    // Saved position of the full floating ANSI keyboard.
    var physicalKeyboardX: Float
        get() = prefs.getFloat("physical_keyboard_x", -1f)
        set(value) = prefs.edit().putFloat("physical_keyboard_x", value).apply()

    var physicalKeyboardY: Float
        get() = prefs.getFloat("physical_keyboard_y", -1f)
        set(value) = prefs.edit().putFloat("physical_keyboard_y", value).apply()

    /** Proportional size of the custom Mac keyboard; 1f is the default. */
    var macKeyboardScale: Float
        get() = prefs.getFloat("mac_keyboard_scale", 1f)
        set(value) = prefs.edit().putFloat("mac_keyboard_scale", value).apply()

    // And for the floating app-switcher buttons.

    var settingsButtonX: Float
        get() = prefs.getFloat("settings_x", -1f)
        set(value) = prefs.edit().putFloat("settings_x", value).apply()

    var settingsButtonY: Float
        get() = prefs.getFloat("settings_y", -1f)
        set(value) = prefs.edit().putFloat("settings_y", value).apply()

    // Corner position: 0=bottom-right, 1=bottom-left, 2=top-right, 3=top-left
    var settingsButtonCorner: Int
        get() = prefs.getInt("settings_corner", 0)
        set(value) = prefs.edit().putInt("settings_corner", value).apply()

    var hideSettingsButton: Boolean
        get() = prefs.getBoolean("hide_settings_button", false)
        set(value) = prefs.edit().putBoolean("hide_settings_button", value).apply()

    var connectionMode: ConnectionMode
        get() = ConnectionMode.fromName(prefs.getString("connection_mode", null))
        set(value) = prefs.edit().putString("connection_mode", value.name).apply()

    /**
     * All-in-one automatic connection: connect on app open and keep retrying
     * every 3 seconds whenever the link drops (USB replug or Wi-Fi outage).
     * Default ON.
     */
    var autoReconnect: Boolean
        get() = prefs.getBoolean("auto_reconnect", true)
        set(value) = prefs.edit().putBoolean("auto_reconnect", value).apply()

    /**
     * Follow the tablet's physical position: report stable orientation changes
     * to the Mac so it reshapes the virtual display, restarts the server and
     * lets auto-reconnect bring the stream back. Opt-in, default OFF.
     */
    var dynamicOrientation: Boolean
        get() = prefs.getBoolean("dynamic_orientation", false)
        set(value) = prefs.edit().putBoolean("dynamic_orientation", value).apply()

    /** Token for the Mac's loopback wake helper, captured from health. */
    var wakeToken: String?
        get() = prefs.getString("wake_token", null)
        set(value) = prefs.edit().putString("wake_token", value).apply()

    /** Port of the Mac's loopback wake helper, captured from health. */
    var wakePort: Int
        get() = prefs.getInt("wake_port", 54322)
        set(value) = prefs.edit().putInt("wake_port", value).apply()

    /**
     * Stable identity sent to the Mac (wire type 18) so the host can bring back this tablet's
     * settings every time. Random, generated once; survives reconnects and
     * reboots, resets only with a reinstall or clearing app data.
     */
    val deviceId: String
        get() {
            prefs.getString("device_id", null)?.let { return it }
            val fresh = java.util.UUID.randomUUID().toString()
            prefs.edit().putString("device_id", fresh).apply()
            return fresh
        }
}
