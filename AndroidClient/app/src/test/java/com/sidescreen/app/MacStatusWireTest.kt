package com.sidescreen.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MacStatusWireTest {
    @Test
    fun rescueCommandUsesType24AndSevenBitSafePayload() {
        val bytes = MacStatusWire.encodeHeadlessRescueCommand()
        assertEquals(MacStatusWire.APPLY_HEADLESS_PRESET.toByte(), bytes.first())
        assertTrue(bytes.size > 1)
        assertTrue(bytes.drop(1).all { it.toInt() and 0x80 != 0 })

        val decoded =
            bytes
                .drop(1)
                .map { (it.toInt() and 0x7F).toByte() }
                .toByteArray()
                .toString(Charsets.US_ASCII)
        assertEquals("{\"cmd\":\"headless_rescue\",\"v\":1}", decoded)
    }

    @Test
    fun wireTypesDoNotCollideWithAudioOrOrientation() {
        assertEquals(22, MacStatusWire.CLIENT_SUPPORTS_MAC_STATUS)
        assertEquals(23, MacStatusWire.MAC_STATUS_SNAPSHOT)
        assertEquals(24, MacStatusWire.APPLY_HEADLESS_PRESET)
        assertEquals(25, MacStatusWire.APPLY_MAC_SETTINGS)
        assertEquals(26, MacStatusWire.START_MAC_SERVER)
    }

    @Test
    fun wakeCommandsUseTheExpectedFormats() {
        val start = MacStatusWire.encodeStartServerCommand()
        assertEquals(MacStatusWire.START_MAC_SERVER.toByte(), start[0])
        assertEquals(0x81.toByte(), start[1])

        val token = "a".repeat(64)
        val line = MacStatusWire.encodeWakeLine(token).toString(Charsets.US_ASCII)
        assertEquals("KYML1 $token\n", line)
    }

    @Test
    fun settingsCommandCarriesTheEditableValuesSevenBitSafe() {
        val bytes =
            MacStatusWire.encodeMacSettingsCommand(
                MacStatusWire.MacSettings(
                    preset = "sharpText",
                    resolution = "1920x1200",
                    rotation = 0,
                    dynamicOrientation = true,
                    flipHorizontal = false,
                    flipVertical = false,
                    hiDPI = false,
                    refreshRate = 60,
                    bitrate = 1000,
                    quality = "medium",
                    gamingBoost = false,
                    touchEnabled = true,
                    tabletAsMain = true,
                    mirrorMode = false,
                    rememberLayout = true,
                    audioMode = "tabletOnly",
                    autoStart = true,
                    startupMode = "usb",
                    connectionMode = "usb",
                ),
            )
        assertEquals(MacStatusWire.APPLY_MAC_SETTINGS.toByte(), bytes.first())
        assertTrue(bytes.drop(1).all { it.toInt() and 0x80 != 0 })
        val length =
            bytes
                .copyOfRange(1, 5)
                .fold(0) { acc, value -> (acc shl 7) or (value.toInt() and 0x7F) }
        assertEquals(length, bytes.size - 5)
        val json =
            bytes
                .copyOfRange(5, bytes.size)
                .map { (it.toInt() and 0x7F).toByte() }
                .toByteArray()
                .toString(Charsets.US_ASCII)
        assertTrue(json.contains("\"cmd\":\"set_mac_settings\""))
        assertTrue(json.contains("\"resolution\":\"1920x1200\""))
        assertTrue(json.contains("\"autoStart\":true"))
        assertTrue(json.contains("\"startupMode\":\"usb\""))
        assertTrue(json.contains("\"connectionMode\":\"usb\""))
    }
}
