package com.thisisnsh.cuecard.android.views

import android.content.pm.PackageManager
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.TweenSpec
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.material3.Text
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.BiasAlignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface

/** The one size for the symbols at the top of every screen. */
internal val HEADER_SYMBOL_SIZE = 20.dp

/** The side of a reader's header buttons. */
private val HEADER_BUTTON_SIZE = 44.dp

/**
 * How wide each of the two buttons in the shared pill is: narrower than
 * Close, so the ⋮ and the gear sit about as close as in the library's bar.
 */
private val PILL_BUTTON_WIDTH = 40.dp

/**
 * The room under a reader's lowest controls, above the navigation bar. A
 * phone without one there needs more to clear the edge.
 */
@Composable
internal fun readerBottomPadding(): Dp =
    if (WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding() > 0.dp) 8.dp else 16.dp

/** How a reader's buttons, top and bottom, fade out and back in. */
internal fun <T> controlsFade(): TweenSpec<T> = tween(durationMillis = 300, easing = FastOutSlowInEasing)

/** A reader's timer, in the header's own size. */
@Composable
internal fun TimerText(text: String, color: Color) {
    Text(
        text = text,
        fontSize = 16.sp,
        fontWeight = FontWeight.Bold,
        fontFamily = FontFamily.Monospace,
        color = color,
        maxLines = 1
    )
}

/**
 * The row at the top of the teleprompter and of the cards, the same in both:
 * Close and the timer on the left, recording options and Settings on the
 * right. The buttons fade in place. The timer stays up, and moves to the
 * middle of the row while they're gone.
 */
@Composable
internal fun ReaderHeader(
    isDark: Boolean,
    showingMic: Boolean,
    showingCamera: Boolean,
    /**
     * While audio records, neither the microphone nor the camera can be
     * switched: Stop is on the recorder's own bar.
     */
    isRecordingAudio: Boolean,
    buttonsHidden: Boolean,
    showsTimer: Boolean,
    modifier: Modifier = Modifier,
    /**
     * The script runs up under the row, so it has no background of its own
     * and the timer gets a surface to stay readable over the words.
     */
    isOverScript: Boolean = false,
    onClose: () -> Unit,
    onMic: () -> Unit,
    onCamera: () -> Unit,
    onSettings: () -> Unit,
    walkthrough: Walkthrough? = null,
    /** While the margins are set, Done takes the place of the buttons on the right. */
    marginsDone: (() -> Unit)? = null,
    timer: @Composable () -> Unit
) {
    val context = LocalContext.current
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    val timerHasSurface = showingCamera || isOverScript
    val background by animateColorAsState(
        AppColors.background(isDark).copy(alpha = if (timerHasSurface) 0f else 1f),
        tween(200),
        label = "headerBackground"
    )
    // From the start of the row to its middle, and the room Close takes with it.
    val centered by animateFloatAsState(if (buttonsHidden) 1f else 0f, controlsFade(), label = "timerPlace")

    Box(
        modifier = modifier
            .fillMaxWidth()
            .background(background)
            .statusBarsPadding()
            .padding(horizontal = 20.dp, vertical = 4.dp)
            .height(HEADER_BUTTON_SIZE)
    ) {
        // Gone once they've faded, so a tap where they were does what a tap on
        // the rest of the row does.
        AnimatedVisibility(
            visible = !buttonsHidden,
            enter = fadeIn(controlsFade()),
            exit = fadeOut(controlsFade())
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically
            ) {
                HeaderButton(
                    icon = Icons.Filled.Close,
                    description = stringResource(R.string.close),
                    isDark = isDark,
                    modifier = Modifier.readerControlSurface(CircleShape, isDark, showingCamera),
                    onClick = onClose
                )
                Spacer(modifier = Modifier.weight(1f))
                if (marginsDone != null) {
                    MarginsDoneButton(isDark = isDark, showingCamera = showingCamera, onClick = marginsDone)
                } else {
                    // The recording options and Settings share one pill.
                    Row(
                        modifier = Modifier
                            .readerControlSurface(Capsule, isDark, showingCamera)
                            .padding(horizontal = 4.dp)
                    ) {
                        Box {
                            var menu by remember { mutableStateOf(false) }
                            HeaderButton(
                                icon = Icons.Filled.MoreVert,
                                description = stringResource(R.string.recording_options),
                                isDark = isDark,
                                width = PILL_BUTTON_WIDTH,
                                modifier = Modifier.walkthroughSpot(WalkthroughSpot.OPTIONS, walkthrough),
                                onClick = { menu = true }
                            )
                            DropdownMenu(
                                expanded = menu,
                                onDismissRequest = { menu = false },
                                containerColor = AppColors.sheet(isDark)
                            ) {
                                if (hasCamera) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(if (showingCamera) R.string.close_camera else R.string.record_video)) },
                                        leadingIcon = { Icon(if (showingCamera) Icons.Filled.Videocam else Icons.Outlined.Videocam, null) },
                                        // While audio records, Stop is on the recorder's own bar.
                                        enabled = !isRecordingAudio,
                                        onClick = {
                                            menu = false
                                            onCamera()
                                        }
                                    )
                                }
                                DropdownMenuItem(
                                    text = { Text(stringResource(if (showingMic) R.string.close_audio_recorder else R.string.record_audio)) },
                                    leadingIcon = { Icon(if (showingMic) Icons.Filled.Mic else Icons.Outlined.Mic, null) },
                                    enabled = !isRecordingAudio,
                                    onClick = {
                                        menu = false
                                        onMic()
                                    }
                                )
                            }
                        }
                        HeaderButton(
                            icon = Icons.Filled.Settings,
                            description = stringResource(R.string.settings),
                            isDark = isDark,
                            width = PILL_BUTTON_WIDTH,
                            modifier = Modifier
                                .walkthroughSpot(WalkthroughSpot.SETTINGS, walkthrough)
                                .walkthroughSpot(WalkthroughSpot.REPLAY_TIPS, walkthrough),
                            onClick = onSettings
                        )
                    }
                }
            }
        }

        if (showsTimer) {
            // Over the row rather than in it, so it can slide from beside
            // Close to the middle.
            Box(
                modifier = Modifier
                    .matchParentSize()
                    .padding(start = (HEADER_BUTTON_SIZE + 8.dp) * (1 - centered)),
                contentAlignment = BiasAlignment(horizontalBias = centered - 1f, verticalBias = 0f)
            ) {
                Box(
                    modifier = if (timerHasSurface) {
                        Modifier
                            .height(HEADER_BUTTON_SIZE)
                            .readerControlSurface(Capsule, isDark, showingCamera)
                            .padding(horizontal = 6.dp)
                    } else {
                        Modifier
                    },
                    contentAlignment = Alignment.Center
                ) { timer() }
            }
        }
    }
}

@Composable
private fun HeaderButton(
    icon: ImageVector,
    description: String,
    isDark: Boolean,
    modifier: Modifier = Modifier,
    tint: Color? = null,
    enabled: Boolean = true,
    width: Dp = HEADER_BUTTON_SIZE,
    onClick: () -> Unit
) {
    Box(
        modifier = modifier
            .size(width = width, height = HEADER_BUTTON_SIZE)
            // Red while recording, the microphone stays at full strength.
            .alpha(if (enabled || tint != null) 1f else 0.4f)
            .clickableWithoutRipple { if (enabled) onClick() }
            .semantics {
                contentDescription = description
                if (!enabled) disabled()
            },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tint ?: AppColors.textPrimary(isDark),
            modifier = Modifier.size(HEADER_SYMBOL_SIZE)
        )
    }
}
