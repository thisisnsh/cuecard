package com.thisisnsh.cuecard.android.views

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface

// The camera's and the audio recorder's controls, drawn the same in both: one
// capsule with a symbol for each button, and the recording time above.

internal object RecorderControls {
    val buttonSize = 44.dp
    val recordButtonSize = 52.dp

    /**
     * Between the capsules stacked at the bottom of a reader: any note, the
     * recording time, Voice Control, then the recorder's or camera's buttons.
     */
    val stackSpacing = 13.dp

    /** The capsule's height: the record button, and the room around it. */
    val capsuleHeight = recordButtonSize + 12.dp

    val red = Color(0xFFF54747)
}

/** The capsule a recorder's buttons sit on. It grows and shrinks as they come and go. */
@Composable
internal fun RecorderCapsule(isDark: Boolean, camera: Boolean, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier = Modifier
            .readerControlSurface(Capsule, isDark, camera)
            .animateContentSize(tween(200))
            .padding(vertical = 6.dp, horizontal = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content
    )
}

/** One of a recorder's buttons: the capsule supplies the surface, and each symbol keeps a full tap target. */
@Composable
internal fun RecorderButton(
    icon: ImageVector,
    description: String,
    isDark: Boolean,
    enabled: Boolean = true,
    onClick: () -> Unit
) {
    Box(
        modifier = Modifier
            .size(RecorderControls.buttonSize)
            .alpha(if (enabled) 1f else 0.4f)
            .clip(CircleShape)
            .clickableWithoutRipple { if (enabled) onClick() }
            .semantics {
                contentDescription = description
                if (!enabled) disabled()
            },
        contentAlignment = Alignment.Center
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = AppColors.textPrimary(isDark), modifier = Modifier.size(22.dp))
    }
}

/** Pause while recording, and play to pick a paused take up again. */
@Composable
internal fun PauseRecordingButton(isPaused: Boolean, isDark: Boolean, enabled: Boolean, onClick: () -> Unit) {
    RecorderButton(
        icon = if (isPaused) Icons.Filled.PlayArrow else Icons.Filled.Pause,
        description = stringResource(if (isPaused) R.string.resume_recording else R.string.pause_recording),
        isDark = isDark,
        enabled = enabled,
        onClick = onClick
    )
}

/** A red dot to record, which becomes a square to stop. */
@Composable
internal fun RecordButton(
    isRecording: Boolean,
    /** The take is starting or being saved. */
    isBusy: Boolean,
    enabled: Boolean,
    description: String,
    isDark: Boolean,
    onClick: () -> Unit
) {
    val diameter = RecorderControls.recordButtonSize
    val inner by animateDpAsState(if (isRecording) diameter * 0.38f else diameter - 10.dp, label = "recordShape")
    val corner by animateDpAsState(if (isRecording) 5.dp else (diameter - 10.dp) / 2, label = "recordCorner")
    val canTap = enabled && !isBusy
    Box(
        modifier = Modifier
            .size(diameter)
            .alpha(if (enabled || isBusy) 1f else 0.4f)
            .border(2.dp, AppColors.textPrimary(isDark).copy(alpha = 0.9f), CircleShape)
            .clip(CircleShape)
            .clickableWithoutRipple { if (canTap) onClick() }
            .semantics {
                contentDescription = description
                if (!canTap) disabled()
            },
        contentAlignment = Alignment.Center
    ) {
        if (isBusy) {
            CircularProgressIndicator(
                color = AppColors.textPrimary(isDark),
                strokeWidth = 2.dp,
                modifier = Modifier.size(20.dp)
            )
        } else {
            Box(
                modifier = Modifier
                    .size(inner)
                    .clip(RoundedCornerShape(corner))
                    .background(RecorderControls.red)
            )
        }
    }
}

/** How long the take is so far, with a dot that's yellow while it's paused. */
@Composable
internal fun RecordingTime(seconds: Int, isPaused: Boolean, isDark: Boolean, camera: Boolean) {
    val description = stringResource(if (isPaused) R.string.recording_paused else R.string.recording_duration)
    Row(
        modifier = Modifier
            .readerControlSurface(Capsule, isDark, camera)
            .padding(horizontal = 10.dp, vertical = 6.dp)
            .semantics(mergeDescendants = true) { contentDescription = description },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp)
    ) {
        Box(
            modifier = Modifier
                .size(6.dp)
                .clip(CircleShape)
                .background(if (isPaused) AppColors.yellow(isDark) else RecorderControls.red)
        )
        Text(
            text = TeleprompterParser.formatTime(seconds),
            fontSize = 12.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = FontFamily.Monospace,
            color = AppColors.textPrimary(isDark)
        )
    }
}

/** What just happened to a take, or why one can't start. Read out by TalkBack as it shows. */
@Composable
internal fun RecorderMessage(text: String, isDark: Boolean, camera: Boolean) {
    Text(
        text = text,
        fontSize = 12.sp,
        color = AppColors.textPrimary(isDark),
        textAlign = TextAlign.Center,
        maxLines = 4,
        modifier = Modifier
            .widthIn(max = 320.dp)
            .readerControlSurface(RoundedCornerShape(12.dp), isDark, camera)
            .semantics { liveRegion = LiveRegionMode.Polite }
            .padding(horizontal = 10.dp, vertical = 6.dp)
    )
}

/**
 * One of the capsules stacked at the bottom of a reader, with the gap below
 * it. While it isn't there it takes no room, and nor does its gap.
 */
@Composable
internal fun StackedCapsule(visible: Boolean, content: @Composable () -> Unit) {
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(tween(200)) + expandVertically(tween(200), expandFrom = Alignment.Top),
        exit = fadeOut(tween(200)) + shrinkVertically(tween(200), shrinkTowards = Alignment.Top)
    ) {
        Box(modifier = Modifier.padding(bottom = RecorderControls.stackSpacing), contentAlignment = Alignment.Center) { content() }
    }
}

/**
 * Where a recorder's buttons go, at the bottom of a reader, under Voice
 * Control. The gap above them is there already when something else left it.
 */
@Composable
internal fun RecorderSlot(visible: Boolean, hasRoomAbove: Boolean = false, content: @Composable () -> Unit) {
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(tween(200)) + expandVertically(tween(200), expandFrom = Alignment.Top),
        exit = fadeOut(tween(200)) + shrinkVertically(tween(200), shrinkTowards = Alignment.Top)
    ) {
        Box(
            modifier = Modifier.padding(top = if (hasRoomAbove) 0.dp else RecorderControls.stackSpacing),
            contentAlignment = Alignment.Center
        ) { content() }
    }
}
