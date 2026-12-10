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
    const val KEY_CAPS_LOCK = 57
    const val KEY_RETURN = 36
    const val KEY_SPACE = 49
    const val KEY_BACKSPACE = 51
    const val KEY_FORWARD_DELETE = 117
    const val KEY_HOME = 115
    const val KEY_END = 119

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

    // Unshifted ANSI punctuation. These matter for shortcuts such as ⌘,
    // (System Settings) and ⌘; the Mac presses the physical key with the
    // requested modifiers, so the character itself is never typed as text.
    private val punctuationCodes =
        mapOf(
            ',' to 43, '.' to 47, '/' to 44, ';' to 41, '\'' to 39,
            '[' to 33, ']' to 30, '\\' to 42, '-' to 27, '=' to 24, '`' to 10,
            ' ' to KEY_SPACE,
        )

    /**
     * The upper legend on an ANSI key is the same physical key as the lower
     * legend; the on-screen keyboard decides whether to add the Shift bit.
     * Mapping both legends is what makes ! @ # and ? real key presses instead
     * of text, which is required on the lock screen and in password fields.
     */
    private val shiftedPunctuationCodes =
        mapOf(
            '~' to 10, '!' to 18, '@' to 19, '#' to 20, '$' to 21,
            '%' to 23, '^' to 22, '&' to 26, '*' to 28, '(' to 25,
            ')' to 29, '_' to 27, '+' to 24, '{' to 33, '}' to 30,
            '|' to 42, ':' to 41, '"' to 39, '<' to 43, '>' to 47,
            '?' to 44,
        )

    /**
     * Physical key code for either legend on a Mac key, or null when the
     * character has no Mac key equivalent (Burmese, emoji). A null result
     * means "send it as text instead".
     */
    fun keyCodeFor(char: Char): Int? {
        val lower = char.lowercaseChar()
        return letterCodes[lower]
            ?: digitCodes[lower]
            ?: punctuationCodes[lower]
            ?: shiftedPunctuationCodes[char]
    }

    /** Named keys used by the full floating keyboard's XML tags. */
    fun keyCodeForSpecial(name: String): Int? =
        when (name) {
            "escape" -> KEY_ESCAPE
            "tab" -> KEY_TAB
            "return" -> KEY_RETURN
            "space" -> KEY_SPACE
            "backspace" -> KEY_BACKSPACE
            "delete" -> KEY_FORWARD_DELETE
            "home" -> KEY_HOME
            "end" -> KEY_END
            "left" -> KEY_LEFT
            "right" -> KEY_RIGHT
            "up" -> KEY_UP
            "down" -> KEY_DOWN
            else -> null
        }
}
