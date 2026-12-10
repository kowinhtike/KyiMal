package com.sidescreen.app

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.os.Build
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * The floating Mac keyboard drawn from [MacKeyboardLayout].
 *
 * Every key is a real type-28 key press, so this works on the lock screen and
 * in password fields where the Accessibility text path has no value to read.
 * Modifiers are held like a physical keyboard (no tap-to-latch), Caps Lock is
 * the Mac's real HID toggle with a small green LED drawn on the key, and the
 * lower-right grip resizes the whole keyboard proportionally.
 */
class MacKeyboardView
    @JvmOverloads
    constructor(
        context: Context,
        attrs: AttributeSet? = null,
    ) : View(context, attrs) {
        /** Final modifier set for a normal key press. */
        var onKey: ((keyCode: Int, modifiers: Int) -> Unit)? = null

        /** Hold/tap of a modifier key on this keyboard. */
        var onModifierSet: ((bit: Int, enabled: Boolean) -> Unit)? = null

        /** Absolute Caps Lock state requested from this keyboard. */
        var onCapsLockToggled: ((enabled: Boolean) -> Unit)? = null
        var onHide: (() -> Unit)? = null
        var onScaleChanged: ((scale: Float) -> Unit)? = null
        var onCardDragFinished: ((x: Float, y: Float) -> Unit)? = null

        private data class Hit(
            val key: MacKeyboardLayout.Key,
            val stackTop: Boolean?,
        )

        private data class ModifierHold(
            val bit: Int,
            val previousOn: Boolean,
        )

        private val density = resources.displayMetrics.density
        private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        private val baseUnit = 36f * density
        private val padding = 6f * density
        private val gripSize = 24f * density

        // Keep the grip well away from the screen edge. HyperOS/MIUI treats a
        // touch starting at the very edge as a Back swipe before the app sees
        // it, which made shrinking a full-screen keyboard almost impossible.
        private val gripEdgeInset = 16f * density

        private val normalFill = Color.parseColor("#1C1C1E")
        private val pressedFill = Color.parseColor("#5A5A5E")
        private val latchedFill = Color.parseColor("#0A84FF")
        private val keyBorder = Color.parseColor("#3A3A3C")
        private val legendColor = Color.WHITE
        private val dimLegendColor = Color.parseColor("#C7C7CC")
        private val ledGreen = Color.parseColor("#32D74B")

        private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val borderPaint =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = max(1f, density)
                color = keyBorder
            }
        private val textPaint =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = legendColor
                textAlign = Paint.Align.CENTER
            }
        private val gripPaint =
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                style = Paint.Style.STROKE
                strokeWidth = max(1.5f, density)
                color = Color.parseColor("#C7C7CC")
            }

        private var requestedScale = 1f
        private var renderScale = 1f
        private var modifiers = 0

        /** Fn is a local modifier: it changes which key we send, never a wire bit. */
        private var fnHeld = false

        /** One authoritative Caps Lock state, always mirroring the Mac. */
        private var capsEnabled = false

        /** Every finger gets its own pressed key, so chords work like a real keyboard. */
        private val pressedPointers = mutableMapOf<Int, Hit>()
        private val pointerStartRawX = mutableMapOf<Int, Float>()
        private val pointerStartRawY = mutableMapOf<Int, Float>()
        private val modifierHolds = mutableMapOf<Int, ModifierHold>()

        private var resizing = false
        private var resizePointerId = -1
        private var resizeStartX = 0f
        private var resizeStartY = 0f
        private var resizeStartScale = 1f

        private var draggingCard = false
        private var dragPointerId = -1
        private var dragOffsetX = 0f
        private var dragOffsetY = 0f

        private val unit: Float
            get() = baseUnit * renderScale

        private val contentWidth: Float
            get() = MacKeyboardLayout.TOTAL_UNITS * unit

        private val contentHeight: Float
            get() = MacKeyboardLayout.ROW_COUNT * unit

        init {
            isClickable = true
            // This is a keyboard, not a text surface: never take focus or
            // start a text-selection gesture.
            isFocusable = false
            isFocusableInTouchMode = false
            isLongClickable = false
        }

        fun scale(): Float = renderScale

        fun setScale(value: Float) {
            requestedScale = value.coerceIn(MIN_SCALE, MAX_SCALE)
            renderScale = requestedScale
            requestLayout()
            invalidate()
        }

        fun setModifiers(value: Int) {
            if (modifiers == value) return
            modifiers = value
            invalidate()
        }

        /** Mirror the Mac's real Caps Lock latch, whether it came from either keyboard. */
        fun setMacCapsLock(enabled: Boolean) {
            if (capsEnabled == enabled) return
            capsEnabled = enabled
            invalidate()
        }

        /** Forget latches when a typing session ends or changes mode. Caps stays with the Mac. */
        fun reset() {
            modifiers = 0
            fnHeld = false
            pressedPointers.clear()
            modifierHolds.clear()
            resizing = false
            draggingCard = false
            invalidate()
        }

        override fun onMeasure(
            widthMeasureSpec: Int,
            heightMeasureSpec: Int,
        ) {
            // wrap_content inside the draggable card, but do not let a resize
            // gesture grow the keyboard past the tablet's visible area.
            val widthMode = MeasureSpec.getMode(widthMeasureSpec)
            val heightMode = MeasureSpec.getMode(heightMeasureSpec)
            var allowed = requestedScale

            if (widthMode != MeasureSpec.UNSPECIFIED) {
                val available =
                    MeasureSpec.getSize(widthMeasureSpec).toFloat() - padding * 2 - gripSize - gripEdgeInset
                if (available > 0f) {
                    allowed = min(allowed, max(MIN_SCALE, available / (MacKeyboardLayout.TOTAL_UNITS * baseUnit)))
                }
            }
            if (heightMode != MeasureSpec.UNSPECIFIED) {
                val available =
                    MeasureSpec.getSize(heightMeasureSpec).toFloat() - padding * 2 - gripSize - gripEdgeInset
                if (available > 0f) {
                    allowed = min(allowed, max(MIN_SCALE, available / (MacKeyboardLayout.ROW_COUNT * baseUnit)))
                }
            }

            renderScale = allowed
            requestedScale = allowed
            val width = (contentWidth + padding * 2 + gripSize + gripEdgeInset).toInt()
            val height = (contentHeight + padding * 2 + gripSize + gripEdgeInset).toInt()
            setMeasuredDimension(width, height)
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            MacKeyboardLayout.keys.forEach { key -> drawKey(canvas, key) }
            drawResizeGrip(canvas)
        }

        private fun keyRect(key: MacKeyboardLayout.Key): RectF {
            val gap = unit * MacKeyboardLayout.KEY_INSET * 0.5f
            return RectF(
                padding + key.x * unit + gap,
                padding + key.row * unit + gap,
                padding + (key.x + key.width) * unit - gap,
                padding + (key.row + 1) * unit - gap,
            )
        }

        private fun gripRect(): RectF {
            val right = width - padding - gripEdgeInset
            val bottom = height - padding - gripEdgeInset
            return RectF(right - gripSize, bottom - gripSize, right, bottom)
        }

        override fun onLayout(
            changed: Boolean,
            left: Int,
            top: Int,
            right: Int,
            bottom: Int,
        ) {
            super.onLayout(changed, left, top, right, bottom)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val r = gripRect()
                val margin = 16f * density
                systemGestureExclusionRects =
                    listOf(
                        Rect(
                            (r.left - margin).toInt(),
                            (r.top - margin).toInt(),
                            (r.right + margin).toInt(),
                            (r.bottom + margin).toInt(),
                        ),
                    )
            }
        }

        private fun isLatched(key: MacKeyboardLayout.Key): Boolean =
            when (key.special) {
                MacKeyboardLayout.Special.CAPS_LOCK -> capsEnabled
                MacKeyboardLayout.Special.SHIFT -> modifiers and MacKeycodes.MODIFIER_SHIFT != 0
                MacKeyboardLayout.Special.CONTROL -> modifiers and MacKeycodes.MODIFIER_CONTROL != 0
                MacKeyboardLayout.Special.OPTION -> modifiers and MacKeycodes.MODIFIER_OPTION != 0
                MacKeyboardLayout.Special.COMMAND -> modifiers and MacKeycodes.MODIFIER_COMMAND != 0
                MacKeyboardLayout.Special.FN -> fnHeld
                else -> false
            }

        private fun drawKey(
            canvas: Canvas,
            key: MacKeyboardLayout.Key,
        ) {
            val rect = keyRect(key)
            val latched = isLatched(key)
            val isPressed = pressedPointers.values.any { it.key.id == key.id }

            fillPaint.color =
                when {
                    isPressed -> pressedFill
                    latched -> latchedFill
                    else -> normalFill
                }
            val radius = unit * 0.11f
            canvas.drawRoundRect(rect, radius, radius, fillPaint)
            canvas.drawRoundRect(rect, radius, radius, borderPaint)

            val stack = key.stack
            if (stack != null) {
                val half = rect.height() / 2f
                val top = RectF(rect.left, rect.top, rect.right, rect.top + half - density)
                val bottom = RectF(rect.left, rect.top + half + density, rect.right, rect.bottom)
                val topPressed = pressedPointers.values.any { it.key.id == key.id && it.stackTop == true }
                val bottomPressed = pressedPointers.values.any { it.key.id == key.id && it.stackTop == false }
                fillPaint.color = if (topPressed) pressedFill else normalFill
                canvas.drawRoundRect(top, radius * 0.6f, radius * 0.6f, fillPaint)
                fillPaint.color = if (bottomPressed) pressedFill else normalFill
                canvas.drawRoundRect(bottom, radius * 0.6f, radius * 0.6f, fillPaint)
                drawCentered(canvas, stack.topLabel, top, unit * 0.24f)
                drawCentered(canvas, stack.bottomLabel, bottom, unit * 0.24f)
            } else if (key.shiftedLabel != null) {
                drawCentered(
                    canvas,
                    key.shiftedLabel,
                    RectF(rect.left, rect.top, rect.right, rect.centerY()),
                    unit * 0.19f,
                    dimLegendColor,
                )
                drawCentered(
                    canvas,
                    key.label,
                    RectF(rect.left, rect.centerY(), rect.right, rect.bottom),
                    unit * 0.22f,
                    legendColor,
                )
            } else {
                val size =
                    when {
                        key.isLetter -> unit * 0.30f
                        key.label.length > 2 -> unit * 0.15f
                        key.label.length == 2 -> unit * 0.19f
                        else -> unit * 0.25f
                    }
                drawCentered(canvas, key.label, rect, size)
            }

            if (MacKeyboardLayout.hasCapsLockLed(key)) drawCapsLockLed(canvas, rect)
        }

        /** The small green light on the Caps Lock key, on when latched. */
        private fun drawCapsLockLed(
            canvas: Canvas,
            rect: RectF,
        ) {
            val radius = unit * 0.055f
            val cx = rect.right - unit * 0.15f
            val cy = rect.top + unit * 0.15f
            if (capsEnabled) {
                fillPaint.color = Color.argb(70, 50, 215, 75)
                canvas.drawCircle(cx, cy, radius * 2.1f, fillPaint)
                fillPaint.color = ledGreen
            } else {
                fillPaint.color = Color.parseColor("#2E5A38")
            }
            canvas.drawCircle(cx, cy, radius, fillPaint)
        }

        private fun drawCentered(
            canvas: Canvas,
            text: String,
            rect: RectF,
            requestedSize: Float,
            color: Int = legendColor,
        ) {
            if (text.isEmpty()) return
            var size = requestedSize
            textPaint.color = color
            textPaint.textSize = size
            val maxWidth = rect.width() - density * 4f
            while (textPaint.measureText(text) > maxWidth && size > 7f) {
                size *= 0.9f
                textPaint.textSize = size
            }
            val metrics: Paint.FontMetrics = textPaint.fontMetrics
            val baseline = rect.centerY() - (metrics.ascent + metrics.descent) / 2f
            canvas.drawText(text, rect.centerX(), baseline, textPaint)
        }

        private fun drawResizeGrip(canvas: Canvas) {
            val r = gripRect()
            val inset = r.width() * 0.24f
            for (offset in listOf(0f, r.width() * 0.3f, r.width() * 0.6f)) {
                canvas.drawLine(
                    r.left + inset + offset,
                    r.bottom - inset,
                    r.right - inset,
                    r.top + inset + offset,
                    gripPaint,
                )
            }
        }

        private fun hitTest(
            x: Float,
            y: Float,
        ): Hit? {
            MacKeyboardLayout.keys.forEach { key ->
                val rect = keyRect(key)
                if (rect.contains(x, y)) {
                    return Hit(key, if (key.stack != null) y < rect.centerY() else null)
                }
            }
            return null
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            val action = event.actionMasked
            val index = event.actionIndex
            val pointerId = event.getPointerId(index)
            val x = event.getX(index)
            val y = event.getY(index)

            when (action) {
                MotionEvent.ACTION_DOWN -> {
                    pointerStartRawX[pointerId] = event.getRawX(index)
                    pointerStartRawY[pointerId] = event.getRawY(index)
                    if (pressedPointers.isEmpty()) {
                        // The first finger owns the drag gesture; every later
                        // finger is another key. Reset on every DOWN so a
                        // previous drag cannot swallow the next key's UP.
                        dragPointerId = pointerId
                        val card = parent as? View
                        dragOffsetX = (card?.x ?: 0f) - event.getRawX(index)
                        dragOffsetY = (card?.y ?: 0f) - event.getRawY(index)
                        draggingCard = false
                    }
                    if (gripRect().contains(x, y)) {
                        resizing = true
                        resizePointerId = pointerId
                        resizeStartX = x
                        resizeStartY = y
                        resizeStartScale = renderScale
                        parent?.requestDisallowInterceptTouchEvent(true)
                    } else {
                        val hit = hitTest(x, y)
                        if (hit != null) {
                            pressedPointers[pointerId] = hit
                            beginKey(pointerId, hit)
                        }
                    }
                    invalidate()
                    return true
                }

                MotionEvent.ACTION_POINTER_DOWN -> {
                    // A second finger is another key, not another gesture.
                    pointerStartRawX[pointerId] = event.getRawX(index)
                    pointerStartRawY[pointerId] = event.getRawY(index)
                    val hit = hitTest(x, y)
                    if (hit != null) {
                        pressedPointers[pointerId] = hit
                        beginKey(pointerId, hit)
                    }
                    invalidate()
                    return true
                }

                MotionEvent.ACTION_MOVE -> {
                    for (i in 0 until event.pointerCount) {
                        val id = event.getPointerId(i)
                        val startX = pointerStartRawX[id] ?: continue
                        val startY = pointerStartRawY[id] ?: continue
                        if (hypot(event.getRawX(i) - startX, event.getRawY(i) - startY) <= touchSlop) continue

                        // Moving a finger off its key cancels that key, so a
                        // chord is never sent by an accidental slide.
                        if (pressedPointers.remove(id) != null) releaseModifierHold(id)
                        if (id == dragPointerId && !resizing && !draggingCard) {
                            draggingCard = true
                            parent?.requestDisallowInterceptTouchEvent(true)
                        }
                    }

                    if (resizing) {
                        val resizeIndex = event.findPointerIndex(resizePointerId)
                        if (resizeIndex >= 0) {
                            val baseWidth = MacKeyboardLayout.TOTAL_UNITS * baseUnit
                            val baseHeight = MacKeyboardLayout.ROW_COUNT * baseUnit
                            val dx = event.getX(resizeIndex) - resizeStartX
                            val dy = event.getY(resizeIndex) - resizeStartY
                            val projection =
                                (dx * baseWidth + dy * baseHeight) /
                                    (baseWidth * baseWidth + baseHeight * baseHeight)
                            val next = (resizeStartScale + projection).coerceIn(MIN_SCALE, MAX_SCALE)
                            if (next != renderScale) {
                                setScale(next)
                                onScaleChanged?.invoke(renderScale)
                            }
                        }
                    } else if (draggingCard) {
                        val dragIndex = event.findPointerIndex(dragPointerId)
                        if (dragIndex >= 0) moveCard(event, dragIndex)
                    }
                    invalidate()
                    return true
                }

                MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                    pointerStartRawX.remove(pointerId)
                    pointerStartRawY.remove(pointerId)
                    val start = pressedPointers.remove(pointerId)

                    if (pointerId == resizePointerId) {
                        resizing = false
                        resizePointerId = -1
                        parent?.requestDisallowInterceptTouchEvent(false)
                        onScaleChanged?.invoke(renderScale)
                        invalidate()
                        return true
                    }
                    if (pointerId == dragPointerId) {
                        val wasDragging = draggingCard
                        draggingCard = false
                        dragPointerId = -1
                        parent?.requestDisallowInterceptTouchEvent(false)
                        if (wasDragging) {
                            val card = parent as? View
                            onCardDragFinished?.invoke(card?.x ?: x, card?.y ?: y)
                            invalidate()
                            return true
                        }
                    }

                    val end = hitTest(x, y)
                    if (start != null && end != null && start.key.id == end.key.id && start.stackTop == end.stackTop) {
                        perform(start)
                    }
                    // Modifier keys are applied on DOWN and released here.
                    // perform() intentionally does nothing for them, so this
                    // must run for a normal in-key tap too — otherwise Fn,
                    // Shift, Option and Command stay stuck down.
                    releaseModifierHold(pointerId)
                    invalidate()
                    return true
                }

                MotionEvent.ACTION_CANCEL -> {
                    val ids = pressedPointers.keys.toList()
                    pressedPointers.clear()
                    ids.forEach { releaseModifierHold(it) }
                    pointerStartRawX.clear()
                    pointerStartRawY.clear()
                    resizing = false
                    resizePointerId = -1
                    draggingCard = false
                    dragPointerId = -1
                    parent?.requestDisallowInterceptTouchEvent(false)
                    invalidate()
                    return true
                }
            }
            return super.onTouchEvent(event)
        }

        private fun modifierBit(special: MacKeyboardLayout.Special?): Int? =
            when (special) {
                MacKeyboardLayout.Special.SHIFT -> MacKeycodes.MODIFIER_SHIFT
                MacKeyboardLayout.Special.CONTROL -> MacKeycodes.MODIFIER_CONTROL
                MacKeyboardLayout.Special.OPTION -> MacKeycodes.MODIFIER_OPTION
                MacKeyboardLayout.Special.COMMAND -> MacKeycodes.MODIFIER_COMMAND
                MacKeyboardLayout.Special.FN -> FN_LOCAL_BIT
                else -> null
            }

        /** Modifier goes down with the finger and up when that finger lifts. */
        private fun beginKey(
            pointerId: Int,
            hit: Hit,
        ) {
            val bit = modifierBit(hit.key.special)
            if (bit != null) {
                val previousOn = if (bit == FN_LOCAL_BIT) fnHeld else modifiers and bit != 0
                modifierHolds[pointerId] = ModifierHold(bit, previousOn)
                if (bit == FN_LOCAL_BIT) {
                    fnHeld = true
                    invalidate()
                } else {
                    onModifierSet?.invoke(bit, true)
                }
            } else if (hit.key.special == MacKeyboardLayout.Special.CAPS_LOCK) {
                // Toggle the Mac's real latch, then let type 30 confirm the LED.
                val requested = !capsEnabled
                capsEnabled = requested
                onCapsLockToggled?.invoke(requested)
                invalidate()
            }
        }

        /**
         * A modifier is down only while its finger is down, exactly like a
         * physical keyboard. Lifting it always restores the previous state;
         * there is no tap-to-latch, so Fn/Shift cannot leave a stuck selection.
         */
        private fun releaseModifierHold(pointerId: Int) {
            val hold = modifierHolds.remove(pointerId) ?: return
            if (hold.bit == FN_LOCAL_BIT) {
                fnHeld = hold.previousOn
                invalidate()
            } else {
                onModifierSet?.invoke(hold.bit, hold.previousOn)
            }
        }

        private fun moveCard(
            event: MotionEvent,
            pointerIndex: Int,
        ) {
            val card = parent as? View ?: return
            val container = card.parent as? View ?: return
            card.x = OverlayBounds.clamp(event.getRawX(pointerIndex) + dragOffsetX, container.width, card.width)
            card.y = OverlayBounds.clamp(event.getRawY(pointerIndex) + dragOffsetY, container.height, card.height)
        }

        private fun perform(hit: Hit) {
            val key = hit.key
            when {
                key.special != null -> {
                    when (key.special) {
                        MacKeyboardLayout.Special.CAPS_LOCK -> Unit // toggled on key-down
                        MacKeyboardLayout.Special.HIDE -> onHide?.invoke()
                        else -> Unit // Modifiers were applied on key-down.
                    }
                }
                key.stack != null -> {
                    val stack = key.stack
                    val code = if (hit.stackTop == true) stack.topCode else stack.bottomCode
                    onKey?.invoke(code, modifiers)
                }
                else -> {
                    // The MacBook "delete" key is Backspace in normal use;
                    // Fn+delete is the forward-delete key from the same cap.
                    val code =
                        if (key.id == "delete" && fnHeld) {
                            MacKeycodes.KEY_FORWARD_DELETE
                        } else {
                            key.physicalCode ?: return
                        }
                    // Caps Lock is now the Mac's real HID latch, so the Mac
                    // applies it to letters itself. Only send the user's Shift
                    // latch; symbols need Shift explicitly for their shifted legend.
                    val shiftLatched = modifiers and MacKeycodes.MODIFIER_SHIFT != 0
                    val effectiveShift =
                        if (key.isLetter) {
                            shiftLatched
                        } else {
                            shiftLatched && key.shiftedLabel != null
                        }
                    val finalModifiers =
                        (modifiers and MacKeycodes.MODIFIER_SHIFT.inv()) or
                            if (effectiveShift) MacKeycodes.MODIFIER_SHIFT else 0
                    onKey?.invoke(code, finalModifiers)
                }
            }
        }

        companion object {
            /** Above the four wire modifier bits; never sent to the Mac. */
            private const val FN_LOCAL_BIT = 0x10
            const val MIN_SCALE = 0.65f

            // No artificial upper limit: the grip can grow the keyboard until
            // it fills the tablet display. onMeasure() clamps to the available
            // screen space, which is the only real boundary.
            const val MAX_SCALE = Float.MAX_VALUE
        }
    }
