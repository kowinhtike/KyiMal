package com.sidescreen.app

import android.content.Context
import android.util.AttributeSet
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.widget.EditText

/**
 * Hidden IME target. Text itself is read by [KeyboardInputBridge] through a
 * TextWatcher; this wrapper only catches control keys that never change the
 * local field (Backspace on an empty field, Enter, Tab, arrows).
 */
class KeyboardEditText
    @JvmOverloads
    constructor(
        context: Context,
        attrs: AttributeSet? = null,
    ) : EditText(context, attrs) {
        var onControlKey: ((KeyEvent) -> Unit)? = null
        var onDeleteSurrounding: ((before: Int, after: Int) -> Unit)? = null

        private inner class BridgeInputConnection(target: InputConnection?) : InputConnectionWrapper(target, true) {
            override fun sendKeyEvent(event: KeyEvent): Boolean {
                onControlKey?.invoke(event)
                return super.sendKeyEvent(event)
            }

            override fun deleteSurroundingText(
                beforeLength: Int,
                afterLength: Int,
            ): Boolean {
                onDeleteSurrounding?.invoke(beforeLength, afterLength)
                return super.deleteSurroundingText(beforeLength, afterLength)
            }
        }

        override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
            val base = super.onCreateInputConnection(outAttrs) ?: return null
            outAttrs.imeOptions =
                outAttrs.imeOptions or EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            return BridgeInputConnection(base)
        }
    }
