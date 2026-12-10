package com.sidescreen.app

/**
 * Searchable Mac actions that can be sent from the tablet with wire type 28.
 *
 * This is not a new protocol: every entry is a real key code plus modifier
 * bits, exactly like the chips in the floating modifier panel. Keeping the
 * catalogue here (instead of inline in MainActivity) lets the shortcut list
 * be unit-tested and keeps the UI layer free of hard-coded key numbers.
 */
object MacCommandPalette {
    data class Action(
        val label: String,
        val hint: String,
        val keyCode: Int,
        val modifiers: Int,
    )

    private const val CMD = MacKeycodes.MODIFIER_COMMAND
    private const val SHIFT = MacKeycodes.MODIFIER_SHIFT
    private const val CONTROL = MacKeycodes.MODIFIER_CONTROL
    private const val OPTION = MacKeycodes.MODIFIER_OPTION

    private fun key(char: Char): Int = MacKeycodes.keyCodeFor(char) ?: error("No Mac key for '$char'")

    val actions: List<Action> =
        listOf(
            Action("Spotlight", "⌘Space", MacKeycodes.KEY_SPACE, CMD),
            Action("System settings", "⌘,", key(','), CMD),
            Action("Find", "⌘F", key('f'), CMD),
            Action("New window", "⌘N", key('n'), CMD),
            Action("Close window", "⌘W", key('w'), CMD),
            Action("Minimize window", "⌘M", key('m'), CMD),
            Action("Hide app", "⌘H", key('h'), CMD),
            Action("Quit app", "⌘Q", key('q'), CMD),
            Action("Screenshot", "⌘⇧4", key('4'), CMD or SHIFT),
            Action("Lock screen", "⌃⌘Q", key('q'), CMD or CONTROL),
            Action("Force quit", "⌥⌘Esc", MacKeycodes.KEY_ESCAPE, CMD or OPTION),
            Action("App switcher", "⌘Tab", MacKeycodes.KEY_TAB, CMD),
        )

    /** Case-insensitive search over both the action name and its shortcut hint. */
    fun search(query: String): List<Action> {
        val needle = query.trim().lowercase()
        if (needle.isEmpty()) return actions
        return actions.filter {
            it.label.lowercase().contains(needle) || it.hint.lowercase().contains(needle)
        }
    }
}
