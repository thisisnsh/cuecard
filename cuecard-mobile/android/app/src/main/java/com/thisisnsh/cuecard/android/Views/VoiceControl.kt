package com.thisisnsh.cuecard.android.views

import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface
import com.thisisnsh.cuecard.android.services.VoiceFollower

/**
 * Starts and stops Voice Control for a read: one capsule that says which a tap
 * does, or, once it has been asked to listen and can't, why. Refused the
 * microphone, there's a button beside it to allow it. It's shorter than a
 * finger; Compose counts a tap just above and below it all the same.
 */
@Composable
internal fun FollowVoiceButton(
    status: VoiceFollower.Status,
    isOn: Boolean,
    isDark: Boolean,
    camera: Boolean,
    /** The reader it's in, for analytics. */
    screen: String,
    /** The microphone was allowed in the Settings app. */
    onAllowed: () -> Unit,
    modifier: Modifier = Modifier,
    onToggle: () -> Unit
) {
    val context = LocalContext.current
    val isDenied = isOn && (status as? VoiceFollower.Status.Unavailable)?.isDenied == true
    if (!isDenied) {
        FollowVoiceToggle(status, isOn, isDark, camera, modifier, onToggle)
        return
    }

    val allowed by rememberUpdatedState(onAllowed)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME && VoiceFollower.hasMicrophonePermission(context)) allowed()
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    val stop = stringResource(R.string.stop_voice_control)
    val opensSettings = stringResource(R.string.opens_settings_app)
    Row(modifier = modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        VoiceCapsule(
            icon = Icons.Filled.Settings,
            label = stringResource(R.string.allow_microphone),
            isDark = isDark,
            camera = camera,
            modifier = Modifier.weight(1f, fill = false).semantics { onClick(label = opensSettings, action = null) }
        ) {
            AnalyticsEvents.logButtonClick("${screen}_follow_voice_settings", screen)
            runCatching {
                context.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
                )
            }
        }
        Icon(
            imageVector = Icons.Filled.Close,
            contentDescription = stop,
            tint = AppColors.textSecondary(isDark),
            modifier = Modifier
                .clickableWithoutRipple(onToggle)
                .readerControlSurface(Capsule, isDark, camera)
                .padding(horizontal = 14.dp, vertical = 10.dp)
                .size(12.dp)
        )
    }
}

/** Skips the rest of the countdown, in Voice Control's place. */
@Composable
internal fun StartNowButton(isDark: Boolean, camera: Boolean, onClick: () -> Unit) {
    VoiceCapsule(
        icon = Icons.Filled.SkipNext,
        label = stringResource(R.string.start_now),
        isDark = isDark,
        camera = camera,
        onClick = onClick
    )
}

/** A button the size and shape of Voice Control's. */
@Composable
private fun VoiceCapsule(
    icon: ImageVector,
    label: String,
    isDark: Boolean,
    camera: Boolean,
    modifier: Modifier = Modifier,
    onClick: () -> Unit
) {
    Row(
        modifier = modifier
            .clickableWithoutRipple(onClick)
            .semantics(mergeDescendants = true) { role = Role.Button }
            .readerControlSurface(Capsule, isDark, camera)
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
            overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun FollowVoiceToggle(
    status: VoiceFollower.Status,
    isOn: Boolean,
    isDark: Boolean,
    camera: Boolean,
    modifier: Modifier,
    onToggle: () -> Unit
) {
    val label = stringResource(if (isOn) R.string.stop_voice_control else R.string.start_voice_control)
    val problem = (status as? VoiceFollower.Status.Unavailable)?.reason?.takeIf { isOn }
    /** The language it's waiting on, once it has been asked to listen. */
    val downloading = (status as? VoiceFollower.Status.Downloading)?.language?.takeIf { isOn }
        ?.let { stringResource(R.string.voice_downloading, it) }
    val note = problem ?: downloading
    Row(
        modifier = modifier
            .clickableWithoutRipple(onToggle)
            .semantics {
                contentDescription = label
                if (note != null) stateDescription = note
            }
            .readerControlSurface(Capsule, isDark, camera)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        FollowVoiceIcon(
            hasProblem = problem != null,
            isOn = isOn,
            isListening = status == VoiceFollower.Status.Listening,
            isDownloading = downloading != null,
            isDark = isDark
        )
        // One line, however long the reason: it trails off rather than wrapping.
        Text(
            text = note ?: label,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.textPrimary(isDark),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false).clearAndSetSemantics {}
        )
        if (note != null) {
            Icon(
                imageVector = Icons.Filled.Close,
                contentDescription = null,
                tint = AppColors.textSecondary(isDark),
                modifier = Modifier.size(12.dp)
            )
        }
    }
}

/** A microphone in turning colors to start, and a waveform that pulses for as long as it's listening. */
@Composable
private fun FollowVoiceIcon(hasProblem: Boolean, isOn: Boolean, isListening: Boolean, isDownloading: Boolean, isDark: Boolean) {
    val size = Modifier.size(16.dp)
    when {
        hasProblem -> Icon(Icons.Filled.WarningAmber, contentDescription = null, tint = AppColors.textPrimary(isDark), modifier = size)
        !isOn -> Icon(Icons.Filled.Mic, contentDescription = null, tint = AppColors.purple(isDark), modifier = size.aiColors(isDark))
        isDownloading || isListening -> {
            val pulse by rememberInfiniteTransition(label = "voicePulse").animateFloat(
                initialValue = 1f,
                targetValue = 0.35f,
                animationSpec = infiniteRepeatable(tween(700), RepeatMode.Reverse),
                label = "voicePulseAlpha"
            )
            Icon(
                if (isDownloading) Icons.Filled.Download else Icons.Filled.GraphicEq,
                contentDescription = null,
                tint = AppColors.purple(isDark),
                modifier = size.alpha(pulse)
            )
        }
        else -> Icon(Icons.Filled.MicOff, contentDescription = null, tint = AppColors.purple(isDark), modifier = size)
    }
}
