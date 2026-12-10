package com.sidescreen.app

/**
 * Measured US ANSI geometry of the Mac keyboard in the supplied photo.
 *
 * The photo has a function row, which we deliberately leave out for now. Every
 * other row is 14.5 key units wide and uses a one-unit vertical pitch, so the
 * layout can be drawn from normalized positions instead of a stack of XML
 * LinearLayouts. Wide keys (Tab, Caps Lock, Shift, Return, Delete, Space and
 * the two Command keys) and the split arrow cluster are measured from the
 * photo rather than approximated.
 *
 * This object is pure data: no Android views, so the geometry can be unit
 * tested on the JVM.
 */
object MacKeyboardLayout {
    const val ROW_COUNT = 5
    const val TOTAL_UNITS = 14.5f

    /** Fraction of a unit left as the gap between two keycaps. */
    const val KEY_INSET = 0.09f

    enum class Special {
        CAPS_LOCK,
        SHIFT,
        CONTROL,
        OPTION,
        COMMAND,
        FN,
        HIDE,
    }

    data class StackKey(
        val topLabel: String,
        val topCode: Int,
        val bottomLabel: String,
        val bottomCode: Int,
    )

    data class Key(
        val id: String,
        val label: String,
        val shiftedLabel: String? = null,
        val width: Float = 1f,
        val row: Int,
        val x: Float,
        val isLetter: Boolean = false,
        val special: Special? = null,
        val keyCode: Int? = null,
        val stack: StackKey? = null,
    ) {
        /** Physical key to send. Legends such as `!` are resolved by the map. */
        val physicalCode: Int?
            get() = keyCode ?: if (special != null) null else MacKeycodes.keyCodeFor(label.first())
    }

    data class Row(
        val index: Int,
        val keys: List<Key>,
    )

    private data class Spec(
        val id: String,
        val label: String,
        val shiftedLabel: String? = null,
        val width: Float = 1f,
        val isLetter: Boolean = false,
        val special: Special? = null,
        val keyCode: Int? = null,
        val stack: StackKey? = null,
    )

    private fun spec(
        id: String,
        label: String,
        shifted: String? = null,
        width: Float = 1f,
        letter: Boolean = false,
        special: Special? = null,
        code: Int? = null,
        stack: StackKey? = null,
    ) = Spec(id, label, shifted, width, letter, special, code, stack)

    private fun buildRow(
        index: Int,
        specs: List<Spec>,
    ): Row {
        var x = 0f
        val keys =
            specs.map { s ->
                val key =
                    Key(
                        id = s.id,
                        label = s.label,
                        shiftedLabel = s.shiftedLabel,
                        width = s.width,
                        row = index,
                        x = x,
                        isLetter = s.isLetter,
                        special = s.special,
                        keyCode = s.keyCode,
                        stack = s.stack,
                    )
                x += s.width
                key
            }
        return Row(index, keys)
    }

    private val numberRow =
        buildRow(
            0,
            listOf(
                spec("grave", "`", "~"),
                spec("1", "1", "!"),
                spec("2", "2", "@"),
                spec("3", "3", "#"),
                spec("4", "4", "$"),
                spec("5", "5", "%"),
                spec("6", "6", "^"),
                spec("7", "7", "&"),
                spec("8", "8", "*"),
                spec("9", "9", "("),
                spec("0", "0", ")"),
                spec("minus", "-", "_"),
                spec("equal", "=", "+"),
                // MacBook labels this key "delete"; in daily use it is the
                // backspace key. Fn+delete still sends forward delete.
                spec("delete", "delete", width = 1.5f, code = MacKeycodes.KEY_BACKSPACE),
            ),
        )

    private val qwertyRow =
        buildRow(
            1,
            listOf(
                spec("tab", "tab", width = 1.5f, code = MacKeycodes.KEY_TAB),
                spec("q", "Q", letter = true),
                spec("w", "W", letter = true),
                spec("e", "E", letter = true),
                spec("r", "R", letter = true),
                spec("t", "T", letter = true),
                spec("y", "Y", letter = true),
                spec("u", "U", letter = true),
                spec("i", "I", letter = true),
                spec("o", "O", letter = true),
                spec("p", "P", letter = true),
                spec("left_bracket", "[", "{"),
                spec("right_bracket", "]", "}"),
                spec("backslash", "\\", "|"),
            ),
        )

    private val homeRow =
        buildRow(
            2,
            listOf(
                spec(
                    "caps_lock",
                    "caps lock",
                    width = 1.75f,
                    special = Special.CAPS_LOCK,
                    code = MacKeycodes.KEY_CAPS_LOCK,
                ),
                spec("a", "A", letter = true),
                spec("s", "S", letter = true),
                spec("d", "D", letter = true),
                spec("f", "F", letter = true),
                spec("g", "G", letter = true),
                spec("h", "H", letter = true),
                spec("j", "J", letter = true),
                spec("k", "K", letter = true),
                spec("l", "L", letter = true),
                spec("semicolon", ";", ":"),
                spec("quote", "'", "\""),
                spec("return", "return", width = 1.75f, code = MacKeycodes.KEY_RETURN),
            ),
        )

    private val shiftRow =
        buildRow(
            3,
            listOf(
                spec("left_shift", "shift", width = 2.25f, special = Special.SHIFT),
                spec("z", "Z", letter = true),
                spec("x", "X", letter = true),
                spec("c", "C", letter = true),
                spec("v", "V", letter = true),
                spec("b", "B", letter = true),
                spec("n", "N", letter = true),
                spec("m", "M", letter = true),
                spec("comma", ",", "<"),
                spec("period", ".", ">"),
                spec("slash", "/", "?"),
                spec("right_shift", "shift", width = 2.25f, special = Special.SHIFT),
            ),
        )

    private val bottomRow =
        buildRow(
            4,
            listOf(
                spec("fn", "fn", special = Special.FN),
                spec("control", "control", special = Special.CONTROL),
                spec("option", "option", special = Special.OPTION),
                spec("left_command", "command", width = 1.25f, special = Special.COMMAND),
                spec("space", "", width = 5f, code = MacKeycodes.KEY_SPACE),
                spec("right_command", "command", width = 1.25f, special = Special.COMMAND),
                spec("right_option", "option", special = Special.OPTION),
                spec(
                    "arrow_left",
                    "←",
                    code = MacKeycodes.KEY_LEFT,
                ),
                spec(
                    "arrow_vertical",
                    "",
                    stack =
                        StackKey(
                            "↑",
                            MacKeycodes.KEY_UP,
                            "↓",
                            MacKeycodes.KEY_DOWN,
                        ),
                ),
                spec(
                    "arrow_right",
                    "→",
                    code = MacKeycodes.KEY_RIGHT,
                ),
            ),
        )

    val rows: List<Row> = listOf(numberRow, qwertyRow, homeRow, shiftRow, bottomRow)

    val keys: List<Key> = rows.flatMap { it.keys }

    fun keyById(id: String): Key? = keys.firstOrNull { it.id == id }

    /** True when this key displays a Caps Lock LED. */
    fun hasCapsLockLed(key: Key): Boolean = key.special == Special.CAPS_LOCK
}
