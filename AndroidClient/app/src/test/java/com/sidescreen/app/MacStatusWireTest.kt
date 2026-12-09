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
    }
}
