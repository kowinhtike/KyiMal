package com.sidescreen.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MacKeyboardLayoutTest {
    @Test
    fun fiveRowsMatchThePhotoWithoutAFunctionRow() {
        assertEquals(5, MacKeyboardLayout.rows.size)
        assertEquals(listOf(14, 14, 13, 12, 10), MacKeyboardLayout.rows.map { it.keys.size })
        assertNull(MacKeyboardLayout.keyById("function_f1"))
    }

    @Test
    fun everyRowIsExactlyFourteenAndAHalfUnits() {
        MacKeyboardLayout.rows.forEach { row ->
            assertEquals(
                "row ${row.index}",
                MacKeyboardLayout.TOTAL_UNITS,
                row.keys.sumOf { it.width.toDouble() }.toFloat(),
                0.001f,
            )
        }
    }

    @Test
    fun keysDoNotOverlapAndStayInsideTheKeyboard() {
        MacKeyboardLayout.rows.forEach { row ->
            var cursor = 0f
            row.keys.forEach { key ->
                assertEquals("row ${row.index} ${key.id}", cursor, key.x, 0.001f)
                cursor += key.width
                assertTrue(key.width > 0f)
            }
            assertTrue(cursor <= MacKeyboardLayout.TOTAL_UNITS + 0.001f)
        }
    }

    @Test
    fun wideKeysMatchTheMeasuredPhoto() {
        assertEquals(MacKeycodes.KEY_BACKSPACE, MacKeyboardLayout.keyById("delete")!!.physicalCode)
        assertEquals(1.5f, MacKeyboardLayout.keyById("tab")!!.width)
        assertEquals(1.75f, MacKeyboardLayout.keyById("caps_lock")!!.width)
        assertEquals(2.25f, MacKeyboardLayout.keyById("left_shift")!!.width)
        assertEquals(2.25f, MacKeyboardLayout.keyById("right_shift")!!.width)
        assertEquals(1.75f, MacKeyboardLayout.keyById("return")!!.width)
        assertEquals(5f, MacKeyboardLayout.keyById("space")!!.width)
        assertEquals(1.25f, MacKeyboardLayout.keyById("left_command")!!.width)
        assertEquals(1.25f, MacKeyboardLayout.keyById("right_command")!!.width)
    }

    @Test
    fun shiftedLegendsSendRealPhysicalKeys() {
        // The upper legend never changes the physical key: ! is the 1 key,
        // ( is the 9 key, ? is / and { is [.
        assertEquals(MacKeycodes.keyCodeFor('1'), MacKeycodes.keyCodeFor('!'))
        assertEquals(MacKeycodes.keyCodeFor('9'), MacKeycodes.keyCodeFor('('))
        assertEquals(MacKeycodes.keyCodeFor('/'), MacKeycodes.keyCodeFor('?'))
        assertEquals(MacKeycodes.keyCodeFor('['), MacKeycodes.keyCodeFor('{'))
        assertEquals(18, MacKeycodes.keyCodeFor('!'))
    }

    @Test
    fun capsLockKeyHasAnIndicatorAndSendsTheRealCapsKey() {
        val caps = MacKeyboardLayout.keyById("caps_lock")!!
        assertEquals(MacKeyboardLayout.Special.CAPS_LOCK, caps.special)
        assertTrue(MacKeyboardLayout.hasCapsLockLed(caps))
        // The Mac owns the real Caps Lock state; the tablet only sends key 57
        // and mirrors the flag the Mac reports back.
        assertEquals(MacKeycodes.KEY_CAPS_LOCK, caps.physicalCode)
    }

    @Test
    fun arrowClusterHasAStackedUpDownKey() {
        val stack = MacKeyboardLayout.keyById("arrow_vertical")!!.stack!!
        assertEquals(MacKeycodes.KEY_UP, stack.topCode)
        assertEquals(MacKeycodes.KEY_DOWN, stack.bottomCode)
        assertEquals(MacKeycodes.KEY_LEFT, MacKeyboardLayout.keyById("arrow_left")!!.physicalCode)
        assertEquals(MacKeycodes.KEY_RIGHT, MacKeyboardLayout.keyById("arrow_right")!!.physicalCode)
    }

    @Test
    fun everyCharacterKeyHasAMacKeyCode() {
        MacKeyboardLayout.keys.forEach { key ->
            if (key.stack == null && key.special == null) {
                assertNotNull("${key.id} has no key code", key.physicalCode)
                assertFalse("${key.id} should not be marked letter by accident", key.isLetter && key.label.length != 1)
            }
        }
    }
}
