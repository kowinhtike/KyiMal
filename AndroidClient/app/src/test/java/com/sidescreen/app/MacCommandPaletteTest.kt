package com.sidescreen.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MacCommandPaletteTest {
    @Test
    fun catalogueHasValidType28KeyCodesAndModifiers() {
        assertTrue(MacCommandPalette.actions.isNotEmpty())
        assertEquals(
            MacCommandPalette.actions.size,
            MacCommandPalette.actions.map { it.label }.distinct().size,
        )
        MacCommandPalette.actions.forEach { action ->
            assertTrue("${action.label} keyCode=${action.keyCode}", action.keyCode in 0..127)
            assertTrue("${action.label} modifiers=${action.modifiers}", action.modifiers != 0)
            assertEquals(
                "${action.label} has an unknown modifier bit",
                action.modifiers,
                action.modifiers and 0x0f,
            )
        }
    }

    @Test
    fun searchMatchesLabelsAndShortcutHints() {
        assertEquals(MacCommandPalette.actions, MacCommandPalette.search(""))
        assertEquals("Spotlight", MacCommandPalette.search("spot").single().label)
        assertEquals("System settings", MacCommandPalette.search(",").single().label)
        assertTrue(MacCommandPalette.search("no-such-command").isEmpty())
    }

    @Test
    fun screenlessEssentialsArePresent() {
        val byLabel = MacCommandPalette.actions.associateBy { it.label }
        val spotlight = byLabel.getValue("Spotlight")
        assertEquals(MacKeycodes.KEY_SPACE, spotlight.keyCode)
        assertEquals(MacKeycodes.MODIFIER_COMMAND, spotlight.modifiers)

        val settings = byLabel.getValue("System settings")
        assertEquals(MacKeycodes.keyCodeFor(','), settings.keyCode)
        assertEquals(MacKeycodes.MODIFIER_COMMAND, settings.modifiers)

        val lock = byLabel.getValue("Lock screen")
        assertEquals(
            MacKeycodes.MODIFIER_COMMAND or MacKeycodes.MODIFIER_CONTROL,
            lock.modifiers,
        )
        assertEquals(MacKeycodes.keyCodeFor('q'), lock.keyCode)
    }
}
