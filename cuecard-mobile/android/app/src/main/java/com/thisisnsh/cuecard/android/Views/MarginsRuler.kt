package com.thisisnsh.cuecard.android.views

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.ReaderArea
import com.thisisnsh.cuecard.android.models.ScriptMode
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface
import kotlin.math.roundToInt

/** Opens the ruler over the reader Settings came up from. */
class MarginsAdjuster(val mode: ScriptMode, val open: () -> Unit)

/** There only in Settings opened from a reader. */
val LocalMarginsAdjuster = compositionLocalOf<MarginsAdjuster?> { null }

/**
 * Opens the ruler that sets a reader's margins, over the reader itself. Away
 * from it there's nothing to measure, so it says where to go instead.
 */
@Composable
internal fun MarginsRow(mode: ScriptMode, screen: String, isDark: Boolean) {
    val adjuster = LocalMarginsAdjuster.current
    if (adjuster != null && adjuster.mode == mode) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickableWithoutRipple {
                    AnalyticsEvents.logButtonClick(if (mode == ScriptMode.CARDS) "settings_cards_margins" else "settings_margins", screen)
                    adjuster.open()
                }
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            SettingLabel(
                title = stringResource(R.string.margins),
                detail = stringResource(if (mode == ScriptMode.CARDS) R.string.margins_cards_detail else R.string.margins_script_detail),
                isDark = isDark,
                wraps = true,
                modifier = Modifier.weight(1f)
            )
            Spacer(modifier = Modifier.width(8.dp))
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = AppColors.textSecondary(isDark),
                modifier = Modifier.size(20.dp)
            )
        }
    } else {
        SettingLabel(
            title = stringResource(R.string.margins),
            detail = stringResource(if (mode == ScriptMode.CARDS) R.string.margins_cards_elsewhere else R.string.margins_script_elsewhere),
            isDark = isDark,
            wraps = true,
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp)
        )
    }
}

private val TOUCH_SIZE = 44.dp
private val HANDLE_LENGTH = 40.dp
/** How far one TalkBack step moves an edge. */
private val STEP = 12.dp

/**
 * Sets a reader's margins: an outline of where the script or card goes, with
 * a handle on each edge to drag. It covers the reader, so nothing under it
 * scrolls or turns meanwhile. In the reader's own coordinates, in pixels.
 */
@Composable
internal fun MarginsRuler(
    /** The margins as they're saved. */
    area: ReaderArea,
    /** The margins while an edge is being dragged, or null. */
    dragged: ReaderArea?,
    onDragged: (ReaderArea?) -> Unit,
    isDark: Boolean,
    /** An edge was let go of: keep its margin. */
    onChange: (ReaderArea, ReaderArea.Edge) -> Unit,
    modifier: Modifier = Modifier
) {
    val density = LocalDensity.current
    val rect = (dragged ?: area).rect
    val green = AppColors.green(isDark)
    val touchPx = with(density) { TOUCH_SIZE.toPx() }
    val stepPx = with(density) { STEP.toPx() }

    Box(
        modifier = modifier
            .fillMaxSize()
            // Nothing under it takes a touch while it's open.
            .pointerInput(Unit) { detectDragGestures { change, _ -> change.consume() } }
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            drawRect(
                color = green.copy(alpha = 0.7f),
                topLeft = Offset(rect.left, rect.top),
                size = rect.size,
                style = Stroke(width = 1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx())))
            )
        }

        for (edge in ReaderArea.Edge.entries) {
            val isAcross = edge == ReaderArea.Edge.TOP || edge == ReaderArea.Edge.BOTTOM
            val center = when (edge) {
                ReaderArea.Edge.TOP -> Offset(rect.center.x, rect.top)
                ReaderArea.Edge.BOTTOM -> Offset(rect.center.x, rect.bottom)
                ReaderArea.Edge.LEFT -> Offset(rect.left, rect.center.y)
                ReaderArea.Edge.RIGHT -> Offset(rect.right, rect.center.y)
            }
            val label = stringResource(
                when (edge) {
                    ReaderArea.Edge.TOP -> R.string.top_margin
                    ReaderArea.Edge.BOTTOM -> R.string.bottom_margin
                    else -> R.string.side_margins
                }
            )
            val margin = when (edge) {
                ReaderArea.Edge.TOP -> area.top
                ReaderArea.Edge.BOTTOM -> area.bottom
                else -> area.side
            }
            val points = with(density) { margin.toDp().value.roundToInt() }
            val value = pluralStringResource(R.plurals.margin_points, points, points)
            val widen = stringResource(R.string.widen_margin)
            val narrow = stringResource(R.string.narrow_margin)
            // Toward the middle is wider.
            val inward = if (edge == ReaderArea.Edge.TOP || edge == ReaderArea.Edge.LEFT) 1f else -1f

            val latestArea by rememberUpdatedState(area)
            val latestChange by rememberUpdatedState(onChange)
            val latestDragged by rememberUpdatedState(onDragged)

            Box(
                modifier = Modifier
                    .offset { IntOffset((center.x - touchPx / 2).roundToInt(), (center.y - touchPx / 2).roundToInt()) }
                    .size(TOUCH_SIZE)
                    .pointerInput(edge) {
                        var start: ReaderArea? = null
                        var total = 0f
                        var current: ReaderArea? = null
                        detectDragGestures(
                            onDragStart = {
                                start = latestArea
                                total = 0f
                            },
                            onDragEnd = {
                                current?.let { latestChange(it, edge) }
                                latestDragged(null)
                                start = null
                                current = null
                            },
                            onDragCancel = {
                                latestDragged(null)
                                start = null
                                current = null
                            }
                        ) { change, amount ->
                            change.consume()
                            total += if (isAcross) amount.y else amount.x
                            val moved = (start ?: latestArea).moving(edge, total)
                            current = moved
                            latestDragged(moved)
                        }
                    }
                    .semantics {
                        contentDescription = label
                        stateDescription = value
                        customActions = listOf(
                            CustomAccessibilityAction(widen) { onChange(area.moving(edge, stepPx * inward), edge); true },
                            CustomAccessibilityAction(narrow) { onChange(area.moving(edge, -stepPx * inward), edge); true }
                        )
                    },
                contentAlignment = Alignment.Center
            ) {
                Box(
                    modifier = Modifier
                        .size(
                            width = if (isAcross) HANDLE_LENGTH else 6.dp,
                            height = if (isAcross) 6.dp else HANDLE_LENGTH
                        )
                        .clip(RoundedCornerShape(3.dp))
                        .background(green)
                )
            }
        }
    }
}

/** Done, at the top right while the ruler is open, where the reader's own buttons are otherwise. */
@Composable
internal fun MarginsDoneButton(isDark: Boolean, showingCamera: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(
        modifier = modifier
            .height(44.dp)
            .readerControlSurface(Capsule, isDark, showingCamera)
            .clickableWithoutRipple(onClick)
            .padding(horizontal = 16.dp),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = stringResource(R.string.done),
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.textPrimary(isDark)
        )
    }
}
