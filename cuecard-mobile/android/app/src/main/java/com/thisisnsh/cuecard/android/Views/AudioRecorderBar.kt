package com.thisisnsh.cuecard.android.views

import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.FiberManualRecord
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface
import com.thisisnsh.cuecard.android.services.AudioRecorder
import com.thisisnsh.cuecard.android.services.AudioSettings
import com.thisisnsh.cuecard.android.services.Microphone
import com.thisisnsh.cuecard.android.services.Microphones
import com.thisisnsh.cuecard.android.services.VoiceFollower
import kotlinx.coroutines.delay

/**
 * The microphone's recorder for a reader, while `isOpen`: asks for the
 * microphone as it opens, and puts the recorder away as it closes, keeping a
 * take under way. A take still recording as the app goes to the background
 * is saved, since Android gives a recorder there only silence.
 */
@Composable
internal fun rememberAudioRecorder(isOpen: Boolean, scriptId: String?, title: String): AudioRecorder {
    val context = LocalContext.current
    val recorder = remember { AudioRecorder(context) }
    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (scriptId != null) recorder.prepare(scriptId, title)
    }

    LaunchedEffect(isOpen) {
        if (!isOpen) {
            recorder.close()
        } else if (scriptId != null) {
            if (recorder.hasPermissions) recorder.prepare(scriptId, title) else permissions.launch(AudioRecorder.permissions)
        }
    }

    // The microphone named in the bar follows what's plugged in.
    DisposableEffect(recorder) {
        val manager = context.getSystemService(AudioManager::class.java)
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) = recorder.updateMicrophoneName()
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) = recorder.updateMicrophoneName()
        }
        manager?.registerAudioDeviceCallback(callback, Handler(Looper.getMainLooper()))
        onDispose {
            manager?.unregisterAudioDeviceCallback(callback)
            recorder.close()
        }
    }

    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) recorder.stop()
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    return recorder
}

/**
 * The microphone button's controls in a reader: Record and Stop, Pause while
 * recording, how long and how loud, which microphone, and before a take the
 * recorder's settings and the script's takes.
 */
@Composable
internal fun AudioRecorderBar(
    recorder: AudioRecorder,
    /** Whose takes the Takes button shows. */
    scriptId: String?,
    /** Which reader it's in, for what taps are logged as. */
    screen: String,
    isDark: Boolean,
    modifier: Modifier = Modifier
) {
    var showingSettings by remember { mutableStateOf(false) }
    var showingTakes by remember { mutableStateOf(false) }

    Column(
        modifier = modifier,
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        AnimatedVisibility(visible = recorder.message != null, enter = fadeIn(), exit = fadeOut()) {
            val text = remember(recorder.message) { recorder.message } ?: ""
            Text(
                text = text,
                fontSize = 12.sp,
                color = AppColors.textPrimary(isDark),
                textAlign = TextAlign.Center,
                maxLines = 3,
                modifier = Modifier
                    .widthIn(max = 320.dp)
                    .readerControlSurface(RoundedCornerShape(12.dp), isDark, camera = false)
                    .semantics { liveRegion = LiveRegionMode.Polite }
                    .padding(horizontal = 10.dp, vertical = 6.dp)
            )
        }

        Row(
            modifier = Modifier
                .readerControlSurface(Capsule, isDark, camera = false)
                .padding(horizontal = 6.dp, vertical = 4.dp)
                .animateContentSize(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            if (recorder.isRecording) {
                BarIcon(
                    icon = if (recorder.isPaused) Icons.Filled.FiberManualRecord else Icons.Filled.Pause,
                    description = stringResource(if (recorder.isPaused) R.string.resume_recording else R.string.pause_recording),
                    tint = if (recorder.isPaused) RECORD_RED else AppColors.textPrimary(isDark)
                ) {
                    AnalyticsEvents.logButtonClick(if (recorder.isPaused) "audio_resume" else "audio_pause", screen)
                    if (recorder.isPaused) recorder.record() else recorder.pause()
                }
            } else {
                BarIcon(
                    icon = Icons.Filled.Settings,
                    description = stringResource(R.string.audio_settings),
                    tint = AppColors.textPrimary(isDark)
                ) {
                    AnalyticsEvents.logButtonClick("audio_settings", screen)
                    showingSettings = true
                }
            }

            RecordButton(recorder = recorder, isDark = isDark) {
                if (recorder.isRecording) {
                    AnalyticsEvents.logButtonClick("audio_stop", screen)
                    recorder.stop()
                } else {
                    AnalyticsEvents.logButtonClick("audio_record", screen)
                    recorder.record()
                }
            }

            RecorderStatus(recorder = recorder, isDark = isDark)

            if (!recorder.isRecording && scriptId != null) {
                BarIcon(
                    icon = Icons.Filled.VideoLibrary,
                    description = stringResource(R.string.takes),
                    tint = AppColors.textPrimary(isDark)
                ) {
                    AnalyticsEvents.logButtonClick("audio_takes", screen)
                    showingTakes = true
                }
            }
        }
    }

    if (showingSettings) {
        AudioSettingsSheet(screen = "audio_settings") {
            showingSettings = false
            recorder.updateMicrophoneName()
        }
    }
    if (showingTakes && scriptId != null) {
        // Over the whole reader, in the app's own theme, as from the library.
        Dialog(
            onDismissRequest = { showingTakes = false },
            properties = DialogProperties(usePlatformDefaultWidth = false)
        ) {
            ScriptTakes(scriptId = scriptId) { showingTakes = false }
        }
    }
}

private val RECORD_RED = Color(0xFFF54747)

@Composable
private fun BarIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, description: String, tint: Color, onClick: () -> Unit) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .clip(CircleShape)
            .clickableWithoutRipple(onClick)
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
    }
}

/** Red, like the camera's: a dot to record, a square to stop. */
@Composable
private fun RecordButton(recorder: AudioRecorder, isDark: Boolean, onClick: () -> Unit) {
    val diameter = 48.dp
    val inner by animateDpAsState(if (recorder.isRecording) diameter * 0.38f else diameter - 10.dp, tween(150), label = "recordInner")
    val corner by animateDpAsState(if (recorder.isRecording) 5.dp else diameter / 2, tween(150), label = "recordCorner")
    val isEnabled = recorder.isReady || recorder.isRecording
    val description = stringResource(if (recorder.isRecording) R.string.stop_recording else R.string.record_audio)
    Box(
        modifier = Modifier
            .size(diameter)
            .alpha(if (isEnabled) 1f else 0.4f)
            .clip(CircleShape)
            .border(2.dp, AppColors.textPrimary(isDark).copy(alpha = 0.85f), CircleShape)
            .clickableWithoutRipple { if (isEnabled) onClick() }
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center
    ) {
        Box(
            modifier = Modifier
                .size(inner)
                .clip(RoundedCornerShape(corner))
                .background(RECORD_RED)
        )
    }
}

/** The time and level while recording; which microphone before. */
@Composable
private fun RecorderStatus(recorder: AudioRecorder, isDark: Boolean) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(recorder.isRecording) {
        while (recorder.isRecording) {
            now = System.currentTimeMillis()
            delay(250)
        }
    }
    val pausedLabel = stringResource(R.string.recording_paused)
    val durationLabel = stringResource(R.string.recording_duration)
    Column(
        modifier = Modifier
            .widthIn(min = 72.dp, max = 140.dp)
            .padding(end = if (recorder.isRecording) 8.dp else 0.dp)
            .semantics(mergeDescendants = true) {
                if (recorder.isRecording) contentDescription = if (recorder.isPaused) pausedLabel else durationLabel
            },
        verticalArrangement = Arrangement.spacedBy(2.dp)
    ) {
        if (recorder.isRecording) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(
                    modifier = Modifier
                        .size(6.dp)
                        .clip(CircleShape)
                        .background(if (recorder.isPaused) AppColors.yellow(isDark) else RECORD_RED)
                )
                Text(
                    text = TeleprompterParser.formatTime((recorder.recordedMillis(now) / 1000).toInt()),
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    fontFamily = FontFamily.Monospace,
                    color = AppColors.textPrimary(isDark)
                )
            }
            LevelMeter(level = recorder.level, isDark = isDark)
        } else {
            Text(
                text = stringResource(R.string.audio_only),
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = AppColors.textPrimary(isDark),
                maxLines = 1
            )
            recorder.microphoneName?.let { name ->
                Text(
                    text = name,
                    fontSize = 11.sp,
                    color = AppColors.textSecondary(isDark),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
    }
}

/** How loud the microphone is, as a bar that fills. */
@Composable
private fun LevelMeter(level: Double, isDark: Boolean) {
    Box(
        modifier = Modifier
            .width(64.dp)
            .height(6.dp)
            .clip(Capsule)
            .background(AppColors.textSecondary(isDark).copy(alpha = 0.25f))
    ) {
        Box(
            modifier = Modifier
                .fillMaxHeight()
                .fillMaxWidth(level.toFloat())
                .clip(Capsule)
                .background(AppColors.green(isDark))
        )
    }
}

/** The recorder's settings, in a sheet from its gear. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AudioSettingsSheet(screen: String, onDismiss: () -> Unit) {
    val isDark = LocalIsDarkTheme.current
    LaunchedEffect(Unit) { AnalyticsEvents.logScreenView(screen) }
    ModalBottomSheet(onDismissRequest = onDismiss, containerColor = AppColors.background(isDark)) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(bottom = 32.dp)
        ) {
            Text(
                text = stringResource(R.string.audio),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = AppColors.textPrimary(isDark),
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth()
            )
            AudioSection(screen = screen, isDark = isDark, showsTitle = false)
        }
    }
}

/**
 * How the microphone button records: the quality, and which microphone, as a
 * voice recorder lets you choose.
 */
@Composable
internal fun AudioSection(screen: String, isDark: Boolean, showsTitle: Boolean = true) {
    val context = LocalContext.current
    val settings by remember { AudioSettings.flow(context) }.collectAsState()
    var microphones by remember { mutableStateOf<List<Microphone>>(emptyList()) }

    // Kept current as microphones are plugged in and out.
    DisposableEffect(Unit) {
        microphones = Microphones.connected(context)
        val manager = context.getSystemService(AudioManager::class.java)
        val callback = object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>?) {
                microphones = Microphones.connected(context)
            }
            override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>?) {
                microphones = Microphones.connected(context)
            }
        }
        manager?.registerAudioDeviceCallback(callback, Handler(Looper.getMainLooper()))
        onDispose { manager?.unregisterAudioDeviceCallback(callback) }
    }

    val qualityNames = mapOf(
        AudioSettings.Quality.STANDARD to stringResource(R.string.standard),
        AudioSettings.Quality.HIGH to stringResource(R.string.high_quality),
        AudioSettings.Quality.LOSSLESS to stringResource(R.string.lossless)
    )
    val qualityDetail = stringResource(
        when (settings.quality) {
            AudioSettings.Quality.STANDARD -> R.string.audio_standard_detail
            AudioSettings.Quality.HIGH -> R.string.audio_high_detail
            AudioSettings.Quality.LOSSLESS -> R.string.audio_lossless_detail
        }
    )
    // A microphone chosen before and not connected now stays chosen, for when it's back.
    val automatic = stringResource(R.string.automatic)
    val notConnected = stringResource(R.string.not_connected)
    val choices: List<String?> = buildList {
        add(null)
        microphones.forEach { add(it.id) }
        settings.microphoneId?.let { if (microphones.none { m -> m.id == it }) add(it) }
    }

    SettingsSection(
        title = if (showsTitle) stringResource(R.string.audio) else null,
        footer = stringResource(R.string.audio_takes_saved_in, AudioRecorder.folderName),
        isDark = isDark
    ) {
        MenuPickerRow(
            label = stringResource(R.string.quality),
            detail = qualityDetail,
            options = AudioSettings.Quality.entries,
            selected = settings.quality,
            optionLabel = { qualityNames[it].orEmpty() },
            isDark = isDark,
            onSelect = { quality ->
                if (quality == settings.quality) return@MenuPickerRow
                AnalyticsEvents.logButtonClick("settings_audio_quality", screen, mapOf("value" to quality.name.lowercase()))
                settings.copy(quality = quality).save(context)
            }
        )
        MenuPickerRow(
            label = stringResource(R.string.microphone),
            detail = stringResource(R.string.microphone_detail),
            options = choices,
            selected = settings.microphoneId,
            optionLabel = { id ->
                when (id) {
                    null -> automatic
                    else -> microphones.firstOrNull { it.id == id }?.name ?: notConnected
                }
            },
            isDark = isDark,
            onSelect = { id ->
                if (id == settings.microphoneId) return@MenuPickerRow
                AnalyticsEvents.logButtonClick("settings_audio_microphone", screen)
                settings.copy(microphoneId = id).save(context)
            }
        )
    }
}

/**
 * Turns Follow Me AI on and off for a read: a capsule with its name while
 * it's off, and with what it's doing, and a cross, while it's on.
 */
@Composable
internal fun FollowVoiceButton(
    status: VoiceFollower.Status,
    isOn: Boolean,
    /** Listening, with nothing read yet. */
    isWaiting: Boolean,
    isDark: Boolean,
    camera: Boolean,
    modifier: Modifier = Modifier,
    onToggle: () -> Unit
) {
    val description = stringResource(if (isOn) R.string.turn_off_follow_me_ai else R.string.turn_on_follow_me_ai)
    Box(
        modifier = modifier
            .clip(Capsule)
            .clickableWithoutRipple(onToggle)
            .semantics(mergeDescendants = true) { contentDescription = description }
    ) {
        if (isOn) {
            FollowVoiceStatus(
                status = status,
                isWaiting = isWaiting,
                isDark = isDark,
                camera = camera,
                trailing = {
                    Icon(
                        imageVector = Icons.Filled.Close,
                        contentDescription = null,
                        tint = AppColors.textSecondary(isDark),
                        modifier = Modifier.size(14.dp)
                    )
                }
            )
        } else {
            Row(
                modifier = Modifier
                    .height(44.dp)
                    .readerControlSurface(Capsule, isDark, camera)
                    .padding(horizontal = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                Icon(
                    imageVector = Icons.Filled.GraphicEq,
                    contentDescription = null,
                    tint = AppColors.purple(isDark),
                    modifier = Modifier.size(16.dp)
                )
                Text(
                    text = stringResource(R.string.follow_me_ai),
                    fontSize = 13.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = AppColors.textPrimary(isDark),
                    maxLines = 1
                )
                BetaBadge(isDark = isDark)
            }
        }
    }
}
