package com.sidescreen.app

import java.text.BreakIterator

/**
 * Turns an IME text change into one deterministic Mac operation.
 *
 * Burmese Gboard reports composing updates with unreliable `start/before/count`
 * values, so we never use them. Every change is expressed as "delete everything
 * we injected last time, then insert the new full value". The Mac cursor sits
 * at the end of the injected value, so this keeps both sides in sync.
 */
object KeyboardTextDiff {
    fun replaceOperation(
        old: String,
        new: String,
    ): Pair<Int, String> {
        if (old == new) return 0 to ""
        return graphemeCount(old) to new
    }

    /**
     * The single character a change appended to [old], or null when the change
     * is anything else. A latched modifier turns exactly that character into a
     * Mac key press, so a multi-character change (autocorrect, paste) must not
     * be treated as a shortcut.
     */
    fun appendedCharacter(
        old: String,
        new: String,
    ): Char? {
        if (new.length != old.length + 1) return null
        if (!new.startsWith(old)) return null
        return new[old.length]
    }

    /**
     * A single appended ASCII character that the Mac can press as a real key.
     * On the lock screen and in password fields Accessibility cannot read the
     * text value, so the text-replace path fails there; key events still work.
     * Burmese, emoji and multi-character changes stay on the text path.
     */
    fun appendedAsciiKeyCode(
        old: String,
        new: String,
    ): Int? {
        val char = appendedCharacter(old, new) ?: return null
        return MacKeycodes.keyCodeFor(char)
    }

    /**
     * FNV-1a over UTF-16 units. The Mac host computes the same value so both
     * logs can be lined up when the wire path is suspect.
     */
    fun signature(value: String): String {
        var hash = -2128831035 // 0x811C9DC5
        for (char in value) {
            hash = hash xor char.code
            hash *= 16777619
        }
        return String.format("%08x", hash)
    }

    private fun graphemeCount(value: String): Int {
        if (value.isEmpty()) return 0
        val iterator = BreakIterator.getCharacterInstance()
        iterator.setText(value)
        var count = 0
        while (iterator.next() != BreakIterator.DONE) count++
        return count
    }
}
