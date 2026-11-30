package com.thisisnsh.cuecard.android.views

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Star
import androidx.compose.material.icons.outlined.StarOutline
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.AppLinks
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.services.VoiceFeedback
import com.thisisnsh.cuecard.android.services.VoiceSessionMetrics

/** Marks a feature as still in beta. */
@Composable
internal fun BetaBadge(isDark: Boolean, modifier: Modifier = Modifier) {
    val purple = AppColors.purple(isDark)
    Text(
        text = stringResource(R.string.beta).uppercase(),
        fontSize = 12.sp,
        fontWeight = FontWeight.Bold,
        color = purple,
        maxLines = 1,
        modifier = modifier
            .background(purple.copy(alpha = 0.15f), CircleShape)
            .padding(horizontal = 8.dp, vertical = 3.dp)
    )
}

/**
 * Marks a round button as an AI feature's: a ring of colors turning slowly
 * around it, with a soft glow outside.
 */
@Composable
internal fun Modifier.aiGlow(isDark: Boolean): Modifier {
    val turn by rememberInfiniteTransition(label = "aiGlow").animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(6000, easing = LinearEasing), RepeatMode.Restart),
        label = "aiGlowTurn"
    )
    val ring = Brush.sweepGradient(
        listOf(
            AppColors.purple(isDark), AppColors.pink(isDark), Color(0xFFFF9500),
            AppColors.blue(isDark), AppColors.purple(isDark)
        )
    )
    val glow = if (isDark) 0.8f else 0.6f
    return this
        .drawBehind {
            rotate(turn) {
                // Wide and faint, then narrower and stronger, for a glow without a blur.
                drawCircle(ring, radius = size.minDimension / 2, style = Stroke(12.dp.toPx()), alpha = glow * 0.25f)
                drawCircle(ring, radius = size.minDimension / 2, style = Stroke(6.dp.toPx()), alpha = glow * 0.5f)
            }
        }
        .drawWithContent {
            drawContent()
            rotate(turn) {
                val width = 1.5.dp.toPx()
                drawCircle(ring, radius = size.minDimension / 2 - width / 2, style = Stroke(width))
            }
        }
}

/**
 * Asked after Follow Me AI: a rating from one to five stars, and a way to
 * report what went wrong.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun VoiceFeedbackSheet(metrics: VoiceSessionMetrics, isDark: Boolean, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var stars by remember { mutableIntStateOf(0) }
    /** Something was sent, so closing the sheet doesn't count as skipping it. */
    var didRespond by remember { mutableStateOf(false) }
    val metric = "follow_voice"
    val screen = "ai_feedback"

    fun close() {
        if (!didRespond) AnalyticsEvents.logEvent("${metric}_rating_skipped", VoiceFeedback.parameters(metrics))
        onDismiss()
    }

    ModalBottomSheet(
        onDismissRequest = ::close,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = AppColors.background(isDark)
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(start = 20.dp, end = 20.dp, bottom = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                BetaBadge(isDark = isDark)
                Spacer(modifier = Modifier.weight(1f))
                Text(
                    text = stringResource(R.string.not_now),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.Medium,
                    color = AppColors.textSecondary(isDark),
                    modifier = Modifier
                        .heightIn(min = 44.dp)
                        .clickableWithoutRipple {
                            AnalyticsEvents.logButtonClick("${metric}_rating_not_now", screen)
                            close()
                        }
                        .padding(vertical = 12.dp)
                )
            }

            Text(
                text = stringResource(R.string.voice_feedback_question),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = AppColors.textPrimary(isDark),
                textAlign = TextAlign.Center
            )

            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                for (star in 1..5) {
                    val label = stringResource(R.string.stars_of_five, star)
                    Box(
                        modifier = Modifier
                            .size(44.dp)
                            .clickableWithoutRipple {
                                AnalyticsEvents.logButtonClick("${metric}_rating_star", screen, mapOf("stars" to star))
                                stars = star
                            }
                            .semantics {
                                contentDescription = label
                                selected = star == stars
                            },
                        contentAlignment = Alignment.Center
                    ) {
                        Icon(
                            imageVector = if (star <= stars) Icons.Filled.Star else Icons.Outlined.StarOutline,
                            contentDescription = null,
                            tint = if (star <= stars) AppColors.yellow(isDark) else AppColors.textSecondary(isDark),
                            modifier = Modifier.size(30.dp)
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp)
            ) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .heightIn(min = 44.dp)
                        .clickableWithoutRipple {
                            AnalyticsEvents.logButtonClick("${metric}_rating_report", screen)
                            val parameters = VoiceFeedback.parameters(metrics).toMutableMap()
                            if (stars > 0) parameters["stars"] = stars
                            AnalyticsEvents.logEvent("${metric}_report", parameters)
                            didRespond = true
                            openLink(context, AppLinks.followVoiceReport(metrics, stars))
                        },
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = stringResource(R.string.report_an_issue),
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = AppColors.textPrimary(isDark),
                        textAlign = TextAlign.Center
                    )
                }

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .heightIn(min = 44.dp)
                        .alpha(if (stars == 0) 0.5f else 1f)
                        .background(AppColors.green(isDark), RoundedCornerShape(22.dp))
                        .clickableWithoutRipple {
                            if (stars == 0) return@clickableWithoutRipple
                            AnalyticsEvents.logButtonClick("${metric}_rating_send", screen, mapOf("stars" to stars))
                            val parameters = VoiceFeedback.parameters(metrics).toMutableMap()
                            parameters["stars"] = stars
                            AnalyticsEvents.logEvent("${metric}_rating", parameters)
                            didRespond = true
                            close()
                        },
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        text = stringResource(R.string.send_rating),
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = if (isDark) Color.Black else Color.White,
                        textAlign = TextAlign.Center,
                        modifier = Modifier.padding(horizontal = 14.dp)
                    )
                }
            }
        }
    }
}
