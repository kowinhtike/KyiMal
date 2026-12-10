package com.sidescreen.app

import android.content.Context
import android.util.AttributeSet
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import androidx.cardview.widget.CardView
import kotlin.math.hypot

/**
 * A floating card that can be dragged anywhere inside its parent while its
 * children stay tappable.
 *
 * The gesture is stolen only after the finger travels past the touch slop, so
 * a child button still receives a plain tap; once the drag starts the child is
 * cancelled and the card follows the finger. The card is kept on-screen with
 * [OverlayBounds] and its final position is reported through [onDrop] so the
 * caller can persist it.
 */
class DraggableCardView
    @JvmOverloads
    constructor(
        context: Context,
        attrs: AttributeSet? = null,
    ) : CardView(context, attrs) {
        /** Fired for a press that never became a drag, with the local x. */
        var onTap: ((x: Float) -> Unit)? = null

        /** Fired with the final position after a drag. */
        var onDrop: ((x: Float, y: Float) -> Unit)? = null

        private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
        private var dragging = false
        private var moved = 0f
        private var startX = 0f
        private var startY = 0f
        private var offsetX = 0f
        private var offsetY = 0f

        override fun onInterceptTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> beginGesture(event)
                MotionEvent.ACTION_MOVE -> trackMove(event)
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> dragging = false
            }
            return dragging
        }

        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                // The card only reaches this method when no child took the
                // press (padding, gaps between chips). A ViewGroup stops
                // calling onInterceptTouchEvent once it has no touch target,
                // so the drag has to be tracked here as well — otherwise the
                // container could only be moved by grabbing a key.
                MotionEvent.ACTION_DOWN -> beginGesture(event)

                MotionEvent.ACTION_MOVE -> {
                    if (trackMove(event)) {
                        val parent = parent as? View
                        if (parent != null) {
                            x = OverlayBounds.clamp(event.rawX + offsetX, parent.width, width)
                            y = OverlayBounds.clamp(event.rawY + offsetY, parent.height, height)
                        }
                    }
                }

                MotionEvent.ACTION_UP -> {
                    if (dragging) {
                        onDrop?.invoke(x, y)
                        dragging = false
                    } else {
                        onTap?.invoke(event.x)
                    }
                }

                MotionEvent.ACTION_CANCEL -> dragging = false
            }
            return true
        }

        /** Remember where the finger landed relative to the card. */
        private fun beginGesture(event: MotionEvent) {
            offsetX = x - event.rawX
            offsetY = y - event.rawY
            startX = event.rawX
            startY = event.rawY
            moved = 0f
            dragging = false
        }

        /** Promote the gesture to a drag once it passes the touch slop. */
        private fun trackMove(event: MotionEvent): Boolean {
            moved = maxOf(moved, hypot(event.rawX - startX, event.rawY - startY))
            if (!dragging && moved > touchSlop) dragging = true
            return dragging
        }
    }
