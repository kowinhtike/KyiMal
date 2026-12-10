package com.sidescreen.app

import org.junit.Assert.assertEquals
import org.junit.Test

class KeyboardTextDiffTest {
    private fun applySequence(vararg values: String): String {
        var shadow = ""
        for (value in values) {
            val (_, insert) = KeyboardTextDiff.replaceOperation(shadow, value)
            shadow = insert
        }
        return shadow
    }

    @Test
    fun burmeseComposingNeverDuplicatesThePrefix() {
        val result = applySequence("က", "ကခ", "ကခဂ", "ကခဂဃ")
        assertEquals("ကခဂဃ", result)
    }

    @Test
    fun eachStepDeletesTheWholePreviousShadow() {
        assertEquals(Pair(0, "က"), KeyboardTextDiff.replaceOperation("", "က"))
        assertEquals(Pair(1, "ကခ"), KeyboardTextDiff.replaceOperation("က", "ကခ"))
        assertEquals(Pair(2, "ကခဂ"), KeyboardTextDiff.replaceOperation("ကခ", "ကခဂ"))
        assertEquals(Pair(3, "ကခဂဃ"), KeyboardTextDiff.replaceOperation("ကခဂ", "ကခဂဃ"))
    }

    @Test
    fun backspaceAndEmojiUseGraphemeCounts() {
        assertEquals(Pair(3, "ab"), KeyboardTextDiff.replaceOperation("abc", "ab"))
        // One emoji is one grapheme even though it is two UTF-16 units.
        assertEquals(Pair(1, ""), KeyboardTextDiff.replaceOperation("😀", ""))
    }

    @Test
    fun unchangedTextIsANoOp() {
        assertEquals(Pair(0, ""), KeyboardTextDiff.replaceOperation("မင်္ဂလာပါ", "မင်္ဂလာပါ"))
    }
}
