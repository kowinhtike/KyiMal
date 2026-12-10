package com.sidescreen.app

/**
 * macOS ANSI virtual key codes and the modifier bits used by wire type 28.
 *
 * An on-screen keyboard has no Command or Option key, so a latched modifier is
 * combined here with a single typed character and sent as a real key press
 * instead of text. That is what makes ⌘C, ⌘V, ⌘Tab and ⌘Q possible from the
 * tablet. The bits must stay in sync with `AppDelegate.injectKeyboardKey`.
 */
object MacKeycodes {
    const val MODIFIER_SHIFT = 0x01
    const val MODIFIER_CONTROL = 0x02
    const val MODIFIER_OPTION = 0x04
    const val MODIFIER_COMMAND = 0x08

    const val KEY_ESCAPE = 53
    const val KEY_TAB = 48

    // Arrows are caret movers on the Mac, so the host drops its text anchor
    // after one of these (see AppDelegate.caretMovingKeyCodes) and the next
    // typed character is inserted rather than replacing what we typed before.
    const val KEY_LEFT = 123
    const val KEY_RIGHT = 124
    const val KEY_DOWN = 125
    const val KEY_UP = 126

    // Not keys: they ask the Mac to bring the next/previous window on the
    // tablet's own display forward. Real key codes stop at 126.

    // ANSI layout: the codes are physical keys, not letters, which is why they
    // are not in alphabetical order.
    private val letterCodes =
        mapOf(
            'a' to 0, 's' to 1, 'd' to 2, 'f' to 3, 'h' to 4, 'g' to 5,
            'z' to 6, 'x' to 7, 'c' to 8, 'v' to 9, 'b' to 11,
            'q' to 12, 'w' to 13, 'e' to 14, 'r' to 15, 'y' to 16, 't' to 17,
            'o' to 31, 'u' to 32, 'i' to 34, 'p' to 35,
            'l' to 37, 'j' to 38, 'k' to 40, 'n' to 45, 'm' to 46,
        )

    private val digitCodes =
        mapOf(
            '1' to 18, '2' to 19, '3' to 20, '4' to 21, '6' to 22,
            '5' to 23, '9' to 25, '7' to 26, '8' to 28, '0' to 29,
        )

    /**
     * Key code for a character typed while a modifier is latched, or null when
     * the character has no Mac key equivalent (Burmese, emoji, punctuation we
     * do not map). A null result means "send it as text instead".
     */
    fun keyCodeFor(char: Char): Int? {
        val lower = char.lowercaseChar()
        return letterCodes[lower] ?: digitCodes[lower]
    }
}
