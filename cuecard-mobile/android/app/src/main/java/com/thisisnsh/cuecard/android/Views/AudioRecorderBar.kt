package com.thisisnsh.cuecard.android.views

import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GraphicEq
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
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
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
import com.thisisnsh.cuecard.android.services.AudioRecorder
import com.thisisnsh.cuecard.android.services.AudioSettings
import com.thisisnsh.cuecard.android.services.Microphone
import com.thisisnsh.cuecard.android.services.Microphones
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

    DisposableEffect(recorder) {
        onDispose { recorder.close() }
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
 * What just happened to an audio take, then how long it is so far, above the
 * rest of a reader's bottom stack. Nothing there takes touches, or room while
 * there's nothing to say.
 */
@Composable
internal fun AudioRecorderStatus(recorder: AudioRecorder, isDark: Boolean) {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(recorder.isRecording) {
        while (recorder.isRecording) {
            now = System.currentTimeMillis()
            delay(250)
        }
    }
    Column(
        modifier = Modifier.padding(horizontal = 12.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        StackedCapsule(visible = recorder.message != null) {
            rememberLast(recorder.message)?.let { RecorderMessage(it, isDark, camera = false) }
        }
        StackedCapsule(visible = recorder.isRecording) {
            RecordingTime(
                seconds = (recorder.recordedMillis(now) / 1000).toInt(),
                isPaused = recorder.isPaused,
                isDark = isDark,
                camera = false
            )
        }
    }
}

/**
 * The microphone button's controls in a reader, always in three places:
 * settings, record and the script's takes, or while recording, pause, stop
 * and how loud it is.
 */
@Composable
internal fun AudioRecorderBar(
    recorder: AudioRecorder,
    /** Whose takes the Takes button shows. */
    scriptId: String?,
    /** Which reader it's in, for what taps are logged as. */
    screen: String,
    isDark: Boolean
) {
    var showingSettings by remember { mutableStateOf(false) }
    var showingTakes by remember { mutableStateOf(false) }

    RecorderCapsule(isDark = isDark, camera = false) {
        if (recorder.isRecording) {
            PauseRecordingButton(isPaused = recorder.isPaused, isDark = isDark, enabled = !recorder.isBusy) {
                AnalyticsEvents.logButtonClick(if (recorder.isPaused) "audio_resume" else "audio_pause", screen)
                if (recorder.isPaused) recorder.record() else recorder.pause()
            }
        } else {
            RecorderButton(
                icon = Icons.Filled.Settings,
                description = stringResource(R.string.audio_settings),
                isDark = isDark,
                enabled = !recorder.isBusy
            ) {
                AnalyticsEvents.logButtonClick("audio_settings", screen)
                showingSettings = true
            }
        }

        RecordButton(
            isRecording = recorder.isRecording,
            isBusy = recorder.isBusy,
            enabled = recorder.isReady || recorder.isRecording,
            description = stringResource(if (recorder.isRecording) R.string.stop_recording else R.string.record_audio),
            isDark = isDark
        ) {
            if (recorder.isRecording) {
                AnalyticsEvents.logButtonClick("audio_stop", screen)
                recorder.stop()
            } else {
                AnalyticsEvents.logButtonClick("audio_record", screen)
                recorder.record()
            }
        }

        if (recorder.isRecording) {
            LevelWaveform(level = recorder.level, isDark = isDark)
        } else {
            RecorderButton(
                icon = Icons.Filled.VideoLibrary,
                description = stringResource(R.string.takes),
                isDark = isDark,
                enabled = scriptId != null && !recorder.isBusy
            ) {
                AnalyticsEvents.logButtonClick("audio_takes", screen)
                showingTakes = true
            }
        }
    }

    if (showingSettings) AudioSettingsSheet(screen = "audio_settings") { showingSettings = false }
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

/** How loud the microphone is, as a waveform that fills from its middle. Not a button. */
@Composable
private fun LevelWaveform(level: Double, isDark: Boolean) {
    val shown by animateFloatAsState(level.toFloat(), tween(100), label = "level")
    Box(modifier = Modifier.size(RecorderControls.buttonSize), contentAlignment = Alignment.Center) {
        Icon(
            imageVector = Icons.Filled.GraphicEq,
            contentDescription = null,
            tint = AppColors.green(isDark).copy(alpha = 0.3f),
            modifier = Modifier.size(22.dp)
        )
        Icon(
            imageVector = Icons.Filled.GraphicEq,
            contentDescription = null,
            tint = AppColors.green(isDark),
            modifier = Modifier
                .size(22.dp)
                .drawWithContent {
                    val half = size.width / 2 * shown.coerceIn(0f, 1f)
                    clipRect(left = size.width / 2 - half, right = size.width / 2 + half) {
                        this@drawWithContent.drawContent()
                    }
                }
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
