package com.sidescreen.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class KeyboardInputWireTest {
    private fun bodyOf(packet: ByteArray): ByteArray {
        assertEquals(27.toByte(), packet[0])
        assertTrue(packet.drop(1).all { it.toInt() and 0x80 != 0 })
        val length =
            packet
                .copyOfRange(1, 5)
                .fold(0) { acc, value -> (acc shl 7) or (value.toInt() and 0x7F) }
        assertEquals(length, packet.size - 5)
        val hex = packet.copyOfRange(5, packet.size).map { (it.toInt() and 0x7F).toByte() }
        assertEquals(0, hex.size % 2)
        val digits = "0123456789abcdef"
        return ByteArray(hex.size / 2) { i ->
            val hi = digits.indexOf(hex[i * 2].toInt().toChar())
            val lo = digits.indexOf(hex[i * 2 + 1].toInt().toChar())
            assertTrue(hi >= 0 && lo >= 0)
            ((hi shl 4) or lo).toByte()
        }
    }

    @Test
    fun textIsSevenBitSafeAndCarriesBurmeseUtf8() {
        val text = "မင်္ဂလာပါ"
        val packet = KeyboardInputWire.encodeText(3, text)!!
        val body = bodyOf(packet)
        val deleteBefore = ((body[0].toInt() and 0xFF) shl 8) or (body[1].toInt() and 0xFF)
        assertEquals(3, deleteBefore)
        assertEquals(text, String(body.copyOfRange(2, body.size), Charsets.UTF_8))
    }

    @Test
    fun keyFrameUsesType28AndTwoByteBody() {
        val packet = KeyboardInputWire.encodeKey(KeyboardInputWire.KEY_BACKSPACE)!!
        assertEquals(KeyboardInputWire.CLIENT_KEYBOARD_KEY.toByte(), packet[0])
        assertTrue(packet.drop(1).all { it.toInt() and 0x80 != 0 })
        val length =
            packet
                .copyOfRange(1, 5)
                .fold(0) { acc, value -> (acc shl 7) or (value.toInt() and 0x7F) }
        assertEquals(4, length)
        val hex = packet.copyOfRange(5, packet.size).map { (it.toInt() and 0x7F).toByte() }
        assertEquals(listOf('3'.code, '3'.code, '0'.code, '0'.code), hex.map { it.toInt() })
    }

    @Test
    fun oversizedTextIsRejected() {
        assertNull(KeyboardInputWire.encodeText(0, "x".repeat(KeyboardInputWire.MAX_BODY_BYTES)))
    }
}
