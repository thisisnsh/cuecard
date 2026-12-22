package com.thisisnsh.cuecard.android.models

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size

/**
 * Where the script or the card is on a reader's screen, inside the margins
 * set with the ruler. In pixels.
 *
 * The left and right margins are one, so the words stay centred on the screen
 * and on a teleprompter's glass. The top and bottom each have their own, kept
 * as shares of the height, to mean the same on any screen either way up.
 */
class ReaderArea private constructor(
    /** The whole room there is, with no margins. */
    val bounds: Rect,
    /** The least the margins leave. */
    val minimum: Size,
    /** How far in from each side of `bounds`. */
    val side: Float,
    val top: Float,
    val bottom: Float
) {
    enum class Edge { TOP, BOTTOM, LEFT, RIGHT }

    val rect: Rect
        get() = Rect(bounds.left + side, bounds.top + top, bounds.right - side, bounds.bottom - bottom)

    /** The top and bottom margins as they're saved. */
    val topShare: Float get() = if (bounds.height > 0) top / bounds.height else 0f
    val bottomShare: Float get() = if (bounds.height > 0) bottom / bounds.height else 0f

    /**
     * With one edge dragged across or down the screen by `distance`. It stops
     * at the edge of the room there is, and short of the edge across from it.
     */
    fun moving(edge: Edge, distance: Float): ReaderArea = when (edge) {
        Edge.TOP -> with(top = top + distance)
        Edge.BOTTOM -> with(bottom = bottom - distance)
        Edge.LEFT -> with(side = side + distance)
        Edge.RIGHT -> with(side = side - distance)
    }

    private fun with(side: Float = this.side, top: Float = this.top, bottom: Float = this.bottom): ReaderArea {
        val newSide = side.coerceIn(0f, maxOf((bounds.width - minimum.width) / 2, 0f))
        val newTop = top.coerceIn(0f, maxOf(bounds.height - minimum.height - this.bottom, 0f))
        val newBottom = bottom.coerceIn(0f, maxOf(bounds.height - minimum.height - newTop, 0f))
        return ReaderArea(bounds, minimum, newSide, newTop, newBottom)
    }

    override fun equals(other: Any?): Boolean =
        other is ReaderArea && other.bounds == bounds && other.side == side && other.top == top && other.bottom == bottom

    override fun hashCode(): Int = listOf(bounds, side, top, bottom).hashCode()

    companion object {
        /**
         * Margins too big for this screen are held to what it has room for, the
         * bottom one giving way first.
         */
        fun of(bounds: Rect, minimum: Size, side: Float, topShare: Float, bottomShare: Float): ReaderArea {
            val least = Size(minOf(minimum.width, bounds.width), minOf(minimum.height, bounds.height))
            return ReaderArea(bounds, least, 0f, 0f, 0f)
                .with(side = side)
                .with(top = topShare * bounds.height)
                .with(bottom = bottomShare * bounds.height)
        }
    }
}

/**
 * Where the teleprompter's reading line can be, between the top and bottom
 * margins. The margins push it along as they reach it, and where the reader
 * put it is kept, so it goes back as they're moved away.
 *
 * Measured down the script's view, as the reading guide is. With the script
 * turned upside down that's up from the bottom of the screen. In pixels.
 */
class ReadingSpan(
    area: ReaderArea,
    /** How tall the reader is. */
    height: Float,
    /** How far below the top the line has to stay. */
    headerClearance: Float,
    /** How far the script fades out below the area. */
    fade: Float,
    lineHeight: Float,
    isFlipped: Boolean,
    /** Between a margin's edge and the line nearest it. */
    gap: Float
) {
    val highest: Float
    val lowest: Float
    /** Where the line goes with the guide off: just above the middle. */
    val unguided: Float

    init {
        val rect = area.rect
        val end: Float
        val middle: Float
        if (isFlipped) {
            highest = height - rect.bottom + gap
            end = height - rect.top
            val start = height - rect.bottom - fade
            middle = start + (end - start) * UNGUIDED_SHARE
        } else {
            highest = maxOf(headerClearance, rect.top + gap)
            end = rect.bottom
            middle = rect.top + (rect.bottom + fade - rect.top) * UNGUIDED_SHARE
        }
        lowest = maxOf(highest, end - lineHeight)
        unguided = middle.coerceIn(highest, lowest)
    }

    fun clamp(line: Float): Float = line.coerceIn(highest, lowest)

    private companion object {
        /**
         * Just above centre: high enough to leave the next few lines in view,
         * low enough to read as the middle rather than the top.
         */
        const val UNGUIDED_SHARE = 0.45f
    }
}
