package com.sidescreen.app

import android.content.Context
import android.text.Editable
import android.text.TextWatcher
import android.view.KeyEvent
import android.view.inputmethod.InputMethodManager

/**
 * Bridges the tablet's system keyboard to the Mac's focused text field.
 *
 * The local EditText holds exactly the text we have injected so far. A
 * TextWatcher turns every IME change (including composing updates, autocorrect
 * and paste) into a full shadow replace: delete all previously injected
 * graphemes, then insert the current value. Burmese Gboard's composing callbacks
 * make `start/before/count` unreliable, so the full replace is deliberate.
 * Control keys that produce no local text are forwarded separately.
 */
class KeyboardInputBridge(
    private val field: KeyboardEditText,
    private val sendText: (deleteBefore: Int, text: String) -> Unit,
    private val sendKey: (keyCode: Int, modifiers: Int) -> Unit,
) {
    var isTyping: Boolean = false
        private set

    /** Called whenever the latched modifier set changes, for button highlighting. */
    var onModifierStateChanged: ((Int) -> Unit)? = null

    /** Latched modifier bits, ready to combine with the next key. */
    var modifiers: Int = 0
        private set

    private val imm =
        field.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
    private var lastText = ""
    private var suppressChanges = false

    fun toggleModifier(bit: Int) {
        if (!isTyping) return
        modifiers = modifiers xor bit
        onModifierStateChanged?.invoke(modifiers)
    }

    fun clearModifiers() {
        if (modifiers == 0) return
        modifiers = 0
        onModifierStateChanged?.invoke(modifiers)
    }

    /** Press or release one modifier without disturbing the others. */
    fun setModifier(
        bit: Int,
        enabled: Boolean,
    ) {
        val alreadyOn = modifiers and bit != 0
        if (enabled == alreadyOn) return
        toggleModifier(bit)
    }

    /**
     * One-tap shortcut such as ⌘C. Any latched modifier is consumed first, so
     * latching ⌥ and then tapping the copy button sends ⌥⌘C rather than ⌘C.
     */
    fun sendShortcut(
        keyCode: Int,
        extraModifiers: Int = 0,
    ) {
        if (!isTyping) return
        val combined = modifiers or extraModifiers
        DiagLog.log("KEY", "shortcut code=$keyCode mods=$combined")
        sendKey(keyCode, combined)
        clearModifiers()
    }

    /**
     * Send one key with an exact modifier set from the full Mac keyboard.
     * Modifiers are held by their own fingers, so they must survive this key:
     * clearing them here would drop Shift/Command after the first key of a
     * held chord. The matching key-up releases the modifier.
     */
    fun sendKeyWithModifiers(
        keyCode: Int,
        finalModifiers: Int,
    ) {
        if (!isTyping) return
        DiagLog.log("KEY", "virtual key code=$keyCode mods=$finalModifiers")
        sendKey(keyCode, finalModifiers)
    }

    init {
        field.addTextChangedListener(
            object : TextWatcher {
                override fun beforeTextChanged(
                    s: CharSequence?,
                    start: Int,
                    count: Int,
                    after: Int,
                ) = Unit

                override fun onTextChanged(
                    s: CharSequence?,
                    start: Int,
                    before: Int,
                    count: Int,
                ) {
                    if (!isTyping || suppressChanges || s == null) return
                    val after = s.toString()
                    if (after == lastText) return

                    // A latched modifier turns the next single character into a
                    // real Mac key press. Anything else (autocorrect, paste,
                    // a composed script) is still sent as text.
                    if (modifiers != 0) {
                        val typed = KeyboardTextDiff.appendedCharacter(lastText, after)
                        val keyCode = typed?.let { MacKeycodes.keyCodeFor(it) }
                        if (keyCode != null) {
                            DiagLog.log("KEY", "latch shortcut code=$keyCode mods=$modifiers")
                            sendKey(keyCode, modifiers)
                            clearModifiers()
                            dropShadowCharacter()
                            return
                        }
                        clearModifiers()
                    }

                    // A plain ASCII keystroke goes out as a physical key press,
                    // not as text. That works even where the Mac exposes no
                    // Accessibility text value (lock screen, password fields).
                    // Burmese/emoji/autocorrect are never single mapped chars.
                    val asciiKey = KeyboardTextDiff.appendedAsciiKeyCode(lastText, after)
                    if (asciiKey != null) {
                        DiagLog.log("KEY", "ascii key code=$asciiKey")
                        sendKey(asciiKey, 0)
                        dropShadowCharacter()
                        return
                    }

                    val (deleteCount, insert) = KeyboardTextDiff.replaceOperation(lastText, after)
                    DiagLog.log(
                        "KEY",
                        "op del=$deleteCount oldLen=${lastText.length} " +
                            "oldSig=${KeyboardTextDiff.signature(lastText)} " +
                            "newLen=${after.length} newSig=${KeyboardTextDiff.signature(after)}",
                    )
                    sendText(deleteCount, insert)
                    lastText = after
                }

                override fun afterTextChanged(s: Editable?) = Unit
            },
        )

        field.onControlKey = controlKeyHandler@{ event ->
            if (!isTyping || event.action != KeyEvent.ACTION_DOWN) return@controlKeyHandler
            DiagLog.log("KEY", "sendKeyEvent code=${event.keyCode} fieldLen=${field.text.length}")
            when (event.keyCode) {
                KeyEvent.KEYCODE_DEL -> if (field.text.isEmpty()) sendKey(KeyboardInputWire.KEY_BACKSPACE, 0)
                KeyEvent.KEYCODE_FORWARD_DEL -> if (field.text.isEmpty()) sendKey(KeyboardInputWire.KEY_DELETE, 0)
                KeyEvent.KEYCODE_ENTER -> sendKey(KeyboardInputWire.KEY_RETURN, 0)
                KeyEvent.KEYCODE_TAB -> sendKey(KeyboardInputWire.KEY_TAB, 0)
                KeyEvent.KEYCODE_DPAD_LEFT -> sendKey(KeyboardInputWire.KEY_LEFT, 0)
                KeyEvent.KEYCODE_DPAD_RIGHT -> sendKey(KeyboardInputWire.KEY_RIGHT, 0)
                KeyEvent.KEYCODE_DPAD_UP -> sendKey(KeyboardInputWire.KEY_UP, 0)
                KeyEvent.KEYCODE_DPAD_DOWN -> sendKey(KeyboardInputWire.KEY_DOWN, 0)
                KeyEvent.KEYCODE_MOVE_HOME -> sendKey(KeyboardInputWire.KEY_HOME, 0)
                KeyEvent.KEYCODE_MOVE_END -> sendKey(KeyboardInputWire.KEY_END, 0)
            }
        }

        field.onDeleteSurrounding = deleteHandler@{ before, after ->
            DiagLog.log("KEY", "deleteSurrounding before=$before after=$after fieldLen=${field.text.length}")
            if (!isTyping || field.text.isNotEmpty()) return@deleteHandler
            repeat(before.coerceIn(0, 64)) { sendKey(KeyboardInputWire.KEY_BACKSPACE, 0) }
            repeat(after.coerceIn(0, 64)) { sendKey(KeyboardInputWire.KEY_DELETE, 0) }
        }
    }

    /**
     * @param showIme false for the floating-keyboard modes: typing is active
     * but the tablet's own keyboard must stay closed.
     */
    fun start(showIme: Boolean = true) {
        if (isTyping) return
        isTyping = true
        clearField()
        clearModifiers()
        // Tell the Mac to forget the previous session's anchor so the first
        // keystroke appends instead of replacing what was typed last time.
        sendText(0, "")
        if (!showIme) return
        field.requestFocus()
        field.post {
            if (isTyping) imm.showSoftInput(field, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    fun stop() {
        if (!isTyping) return
        isTyping = false
        clearModifiers()
        imm.hideSoftInputFromWindow(field.windowToken, 0)
        field.clearFocus()
        clearField()
        sendText(0, "")
    }

    /**
     * The shortcut character was consumed as a key press, so it must not stay
     * in the shadow field — otherwise the next text replace would carry it.
     * Reverting happens on the next loop so the field is not edited from inside
     * its own TextWatcher.
     */
    private fun dropShadowCharacter() {
        field.post {
            suppressChanges = true
            val restored = lastText
            field.setText(restored)
            field.setSelection(restored.length.coerceAtMost(field.text.length))
            suppressChanges = false
        }
    }

    private fun clearField() {
        suppressChanges = true
        field.setText("")
        lastText = ""
        suppressChanges = false
    }
}
