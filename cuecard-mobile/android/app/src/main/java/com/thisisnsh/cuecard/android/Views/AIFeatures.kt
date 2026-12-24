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
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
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
import com.thisisnsh.cuecard.android.services.SuggestionsMetrics
import com.thisisnsh.cuecard.android.services.ScriptReview
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.glassed
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.AutoAwesome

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
    val ring = aiBrush(isDark)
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

/** The AI features' colors, ending where they began. */
private fun aiBrush(isDark: Boolean): Brush = Brush.sweepGradient(
    listOf(
        AppColors.purple(isDark), AppColors.pink(isDark), Color(0xFFFF9500),
        AppColors.blue(isDark), AppColors.purple(isDark)
    )
)

/**
 * The AI features' colors turning slowly within a symbol, which itself stays
 * put.
 */
@Composable
internal fun Modifier.aiColors(isDark: Boolean): Modifier {
    val turn by rememberInfiniteTransition(label = "aiColors").animateFloat(
        initialValue = 0f,
        targetValue = 360f,
        animationSpec = infiniteRepeatable(tween(4000, easing = LinearEasing), RepeatMode.Restart),
        label = "aiColorsTurn"
    )
    val colors = aiBrush(isDark)
    return this
        .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithContent {
            drawContent()
            // Past the symbol's corners, whichever way it's turned.
            rotate(turn) { drawCircle(colors, radius = size.maxDimension, blendMode = BlendMode.SrcIn) }
        }
}

/** What was asked of Help AI while Help was open. */
data class HelpChatMetrics(
    val questions: Int = 0,
    val answered: Int = 0,
    /** Questions with no answer: the model refused, or couldn't be reached. */
    val failed: Int = 0,
    /** The last question, and what it was answered with. Only for a report the user sends, never for analytics. */
    val lastQuestion: String? = null,
    val lastAnswer: String? = null
)

/**
 * An AI feature that has just been used, waiting on the user to say how
 * it went. Each place it's used reports as its own metric.
 */
sealed interface AIExperience {
    /** Suggestions in the editor, on a script or a deck. */
    data class Suggestions(val metrics: SuggestionsMetrics) : AIExperience
    /** Voice Control in a reader. */
    data class Voice(val metrics: VoiceSessionMetrics) : AIExperience
    /** Help AI, answering questions in Help. */
    data class Help(val metrics: HelpChatMetrics) : AIExperience

    /** What this experience's events start with. */
    val metric: String
        get() = when (this) {
            is Suggestions -> if (metrics.isDeck) "suggestions_cards" else "suggestions_teleprompter"
            is Voice -> "follow_voice"
            is Help -> "help_ai"
        }

    val question: Int
        get() = when (this) {
            is Suggestions -> R.string.suggestions_feedback_question
            is Voice -> R.string.voice_feedback_question
            is Help -> R.string.help_feedback_question
        }

    /** The session as numbers, sent with every rating and report. */
    val parameters: Map<String, Any>
        get() = when (this) {
            is Suggestions -> mapOf(
                "mode" to if (metrics.isDeck) "cards" else "teleprompter",
                "found" to metrics.found,
                "accepted" to metrics.accepted,
                "rejected" to metrics.rejected
            )
            is Voice -> VoiceFeedback.parameters(metrics)
            is Help -> mapOf("questions" to metrics.questions, "answered" to metrics.answered, "failed" to metrics.failed)
        }

    fun reportLink(stars: Int): String = when (this) {
        is Suggestions -> AppLinks.suggestionsReport(metrics, stars)
        is Voice -> AppLinks.followVoiceReport(metrics, stars)
        is Help -> AppLinks.helpAIReport(metrics, stars)
    }
}

/** A Suggestions AI review or a Help AI chat waiting to be rated. Voice Control keeps its own. */
object AIFeedback {
    var pending: AIExperience? by mutableStateOf(null)
}

/** Asked after Voice Control. */
@Composable
internal fun VoiceFeedbackSheet(metrics: VoiceSessionMetrics, isDark: Boolean, onDismiss: () -> Unit) {
    AIFeedbackSheet(AIExperience.Voice(metrics), isDark, onDismiss)
}

/**
 * Asked after an AI feature: a rating from one to five stars, and a way
 * to report what went wrong.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AIFeedbackSheet(experience: AIExperience, isDark: Boolean, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var stars by remember { mutableIntStateOf(0) }
    /** Something was sent, so closing the sheet doesn't count as skipping it. */
    var didRespond by remember { mutableStateOf(false) }
    val metric = experience.metric
    val screen = "ai_feedback"

    fun close() {
        if (!didRespond) AnalyticsEvents.logEvent("${metric}_rating_skipped", experience.parameters)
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
                text = stringResource(experience.question),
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
                            val parameters = experience.parameters.toMutableMap()
                            if (stars > 0) parameters["stars"] = stars
                            AnalyticsEvents.logEvent("${metric}_report", parameters)
                            didRespond = true
                            openLink(context, experience.reportLink(stars))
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
                            val parameters = experience.parameters.toMutableMap()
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

// MARK: - Suggestions AI

/**
 * The button that asks the on-device model for suggestions on the script,
 * filled while they're showing. Tapped again, it puts them away.
 */
@Composable
internal fun SuggestionsButton(isOn: Boolean, isDark: Boolean, onClick: () -> Unit) {
    val purple = AppColors.purple(isDark)
    val label = stringResource(if (isOn) R.string.turn_off_suggestions_ai else R.string.suggestions_ai)
    val hint = stringResource(R.string.suggestions_ai_hint)
    Box(
        modifier = Modifier
            .size(52.dp)
            .aiGlow(isDark)
            .glassed(CircleShape, isDark, tint = if (isOn) purple else null)
            .clickableWithoutRipple(onClick)
            .semantics {
                contentDescription = label
                if (!isOn) stateDescription = hint
            },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = Icons.Filled.AutoAwesome,
            contentDescription = null,
            tint = if (isOn) (if (isDark) Color.Black else Color.White) else purple,
            modifier = Modifier.size(22.dp)
        )
    }
}

/**
 * What Suggestions AI is doing, centered over the home controls: reading the
 * script, then what to do with what it found. The suggestions themselves are
 * in the script, each accepted or rejected with a tap on it.
 */
@Composable
internal fun SuggestionsStatus(review: ScriptReview, isDark: Boolean, modifier: Modifier = Modifier) {
    val icon = when {
        review.isRunning -> Icons.Filled.AutoAwesome
        review.suggestions.isEmpty() -> Icons.Filled.CheckCircle
        else -> Icons.Filled.TouchApp
    }
    val label = stringResource(
        when {
            review.isRunning -> R.string.suggesting_changes
            review.suggestions.isNotEmpty() -> R.string.tap_suggestion
            else -> R.string.no_suggestions
        }
    )
    Row(
        modifier = modifier
            .padding(horizontal = 24.dp)
            .glassed(Capsule, isDark)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = AppColors.textPrimary(isDark), modifier = Modifier.size(16.dp))
        Text(
            text = label,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.textPrimary(isDark),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false)
        )
    }
}
