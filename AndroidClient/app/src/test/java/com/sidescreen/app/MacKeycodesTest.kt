package com.sidescreen.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class MacKeycodesTest {
    @Test
    fun lettersUseAnsiPhysicalPositions() {
        // Not alphabetical: the Mac key code is the physical key position.
        assertEquals(0, MacKeycodes.keyCodeFor('a'))
        assertEquals(8, MacKeycodes.keyCodeFor('c'))
        assertEquals(9, MacKeycodes.keyCodeFor('v'))
        assertEquals(6, MacKeycodes.keyCodeFor('z'))
        assertEquals(13, MacKeycodes.keyCodeFor('w'))
        assertEquals(48, MacKeycodes.KEY_TAB)
    }

    @Test
    fun uppercaseLettersMapToTheSameKey() {
        assertEquals(MacKeycodes.keyCodeFor('c'), MacKeycodes.keyCodeFor('C'))
        assertEquals(MacKeycodes.keyCodeFor('q'), MacKeycodes.keyCodeFor('Q'))
    }

    @Test
    fun digitsUseTheNumberRow() {
        assertEquals(18, MacKeycodes.keyCodeFor('1'))
        assertEquals(29, MacKeycodes.keyCodeFor('0'))
        assertEquals(23, MacKeycodes.keyCodeFor('5'))
    }

    @Test
    fun unmappedCharactersAreNotShortcuts() {
        // Burmese has no Mac key equivalent, so it must be sent as text.
        assertNull(MacKeycodes.keyCodeFor('က'))
        assertNull(MacKeycodes.keyCodeFor('?'), )
    }

    @Test
    fun modifierBitsMatchTheMacDecoder() {
        // AppDelegate.injectKeyboardKey reads exactly these bits.
        assertEquals(0x01, MacKeycodes.MODIFIER_SHIFT)
        assertEquals(0x02, MacKeycodes.MODIFIER_CONTROL)
        assertEquals(0x04, MacKeycodes.MODIFIER_OPTION)
        assertEquals(0x08, MacKeycodes.MODIFIER_COMMAND)
    }

    @Test
    fun arrowKeysUseTheAnsiCaretCodes() {
        // Left/Right/Down/Up are 123-126 and the host treats them as caret
        // movers, so its text anchor is dropped after each one.
        assertEquals(123, MacKeycodes.KEY_LEFT)
        assertEquals(124, MacKeycodes.KEY_RIGHT)
        assertEquals(125, MacKeycodes.KEY_DOWN)
        assertEquals(126, MacKeycodes.KEY_UP)
        assertEquals(53, MacKeycodes.KEY_ESCAPE)
    }

    @Test
    fun appendedCharacterDetectsOnlyASingleAddition() {
        assertEquals('c', KeyboardTextDiff.appendedCharacter("", "c"))
        assertEquals('c', KeyboardTextDiff.appendedCharacter("ab", "abc"))
        assertNull(KeyboardTextDiff.appendedCharacter("ab", "ab"))
        assertNull(KeyboardTextDiff.appendedCharacter("ab", "abcd"))
        assertNull(KeyboardTextDiff.appendedCharacter("abc", "ab"))
        assertNull(KeyboardTextDiff.appendedCharacter("ab", "axb"))
    }
}
