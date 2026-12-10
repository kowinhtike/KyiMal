package com.sidescreen.app

import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Client→server keyboard frames.
 *
 * Both payloads are high-bit encoded exactly like type 25: four 7-bit length
 * bytes, then ASCII hex whose every byte has bit 7 set. That matters here more
 * than anywhere else — UTF-8 Burmese text contains ASCII bytes, which an older
 * host would otherwise mistake for new message types and lose stream sync.
 */
object KeyboardInputWire {
    const val CLIENT_KEYBOARD_TEXT = 27
    const val CLIENT_KEYBOARD_KEY = 28

    /** Body limit before hex expansion (2× on the wire). */
    const val MAX_BODY_BYTES = 16_384

    // Virtual key codes shared with the Mac host. Keep in sync with
    // KeyboardInputCodec / AppDelegate keyboard injection.
    const val KEY_BACKSPACE = 51
    const val KEY_DELETE = 117
    const val KEY_RETURN = 36
    const val KEY_TAB = 48
    const val KEY_ESCAPE = 53
    const val KEY_LEFT = 123
    const val KEY_RIGHT = 124
    const val KEY_DOWN = 125
    const val KEY_UP = 126
    const val KEY_HOME = 115
    const val KEY_END = 119

    private const val HEX = "0123456789abcdef"

    /**
     * Replace [deleteBefore] characters immediately before the Mac cursor with
     * [text]. [deleteBefore] counts Unicode grapheme clusters, not UTF-16 units,
     * so emoji surrogate pairs need one backspace rather than two.
     */
    fun encodeText(
        deleteBefore: Int,
        text: String,
    ): ByteArray? {
        val utf8 = text.toByteArray(Charsets.UTF_8)
        if (utf8.size + 2 > MAX_BODY_BYTES) return null
        val body =
            ByteBuffer
                .allocate(2 + utf8.size)
                .order(ByteOrder.BIG_ENDIAN)
                .putShort(deleteBefore.coerceIn(0, 65_535).toShort())
                .put(utf8)
                .array()
        return encode(CLIENT_KEYBOARD_TEXT, body)
    }

    /** Send a control key (Backspace, Return, arrows, …) with optional modifiers. */
    fun encodeKey(
        keyCode: Int,
        modifiers: Int = 0,
    ): ByteArray? = encode(CLIENT_KEYBOARD_KEY, byteArrayOf((keyCode and 0xFF).toByte(), (modifiers and 0xFF).toByte()))

    private fun encode(
        type: Int,
        body: ByteArray,
    ): ByteArray {
        val hex = ByteArray(body.size * 2)
        for (i in hex.indices) {
            val value = body[i / 2].toInt() and 0xFF
            val nibble = if (i % 2 == 0) value shr 4 else value and 0x0F
            hex[i] = (0x80 or HEX[nibble].code).toByte()
        }
        val out = ByteBuffer.allocate(5 + hex.size)
        out.put(type.toByte())
        // 4 × 7 bits = 28-bit length, exactly the type-25 convention.
        for (shift in intArrayOf(21, 14, 7, 0)) {
            out.put((0x80 or ((hex.size shr shift) and 0x7F)).toByte())
        }
        out.put(hex)
        return out.array()
    }
}
