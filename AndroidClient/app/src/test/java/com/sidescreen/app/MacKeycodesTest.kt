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
        // '?' does have one — it is the slash key with Shift — so it is tested
        // as a real physical key in MacKeyboardLayoutTest.
        assertNull(MacKeycodes.keyCodeFor('က'))
        assertNull(MacKeycodes.keyCodeFor('✓'))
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
    fun punctuationKeysAreMappedForShortcuts() {
        // ⌘, opens System Settings and ⌘⇧4 takes a screenshot.
        assertEquals(43, MacKeycodes.keyCodeFor(','))
        assertEquals(47, MacKeycodes.keyCodeFor('.'))
        assertEquals(21, MacKeycodes.keyCodeFor('4'))
    }

    @Test
    fun nonTextKeysUseTheMacKeyCodes() {
        assertEquals(36, MacKeycodes.KEY_RETURN)
        assertEquals(49, MacKeycodes.KEY_SPACE)
        assertEquals(51, MacKeycodes.KEY_BACKSPACE)
        assertEquals(117, MacKeycodes.KEY_FORWARD_DELETE)
        assertEquals(115, MacKeycodes.KEY_HOME)
        assertEquals(119, MacKeycodes.KEY_END)
    }

    @Test
    fun namedKeysCoverTheFullFloatingKeyboard() {
        assertEquals(53, MacKeycodes.keyCodeForSpecial("escape"))
        assertEquals(49, MacKeycodes.keyCodeForSpecial("space"))
        assertEquals(36, MacKeycodes.keyCodeForSpecial("return"))
        assertEquals(117, MacKeycodes.keyCodeForSpecial("delete"))
        assertEquals(123, MacKeycodes.keyCodeForSpecial("left"))
        assertNull(MacKeycodes.keyCodeForSpecial("unknown"))
    }

    @Test
    fun asciiCharactersBecomeKeyEvents() {
        assertEquals(49, MacKeycodes.keyCodeFor(' '))
        assertEquals(MacKeycodes.KEY_SPACE, KeyboardTextDiff.appendedAsciiKeyCode("", " "))
        assertEquals(8, KeyboardTextDiff.appendedAsciiKeyCode("ab", "abc"))
        assertEquals(43, KeyboardTextDiff.appendedAsciiKeyCode("", ","))
        // Burmese and multi-character changes must stay on the text path.
        assertNull(KeyboardTextDiff.appendedAsciiKeyCode("", "က"))
        assertNull(KeyboardTextDiff.appendedAsciiKeyCode("ab", "abcd"))
        assertNull(KeyboardTextDiff.appendedAsciiKeyCode("ab", "ba"))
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
