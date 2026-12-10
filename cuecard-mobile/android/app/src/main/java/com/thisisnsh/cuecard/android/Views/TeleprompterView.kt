package com.thisisnsh.cuecard.android.views

import com.thisisnsh.cuecard.android.R
import androidx.compose.ui.res.stringResource
import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.animateFloat
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.MicOff
import androidx.compose.material.icons.filled.WarningAmber
import androidx.compose.runtime.SideEffect
import com.thisisnsh.cuecard.android.services.VoiceFeedback
import com.thisisnsh.cuecard.android.services.VoiceFollower
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.ui.BiasAlignment
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PictureInPicture
import androidx.compose.material.icons.filled.PictureInPictureAlt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Videocam
import androidx.compose.material.icons.outlined.Videocam
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.foundation.layout.width
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.ParagraphStyle
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.CueFontFamily
import com.thisisnsh.cuecard.android.models.RichText
import com.thisisnsh.cuecard.android.models.spanStyle
import com.thisisnsh.cuecard.android.models.CueColor
import com.thisisnsh.cuecard.android.models.CueSegment
import com.thisisnsh.cuecard.android.models.TeleprompterContent
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.models.WideScript
import com.thisisnsh.cuecard.android.models.hasWideScript
import com.thisisnsh.cuecard.android.modifiers.scriptEdgeFade
import com.thisisnsh.cuecard.android.modifiers.scriptEdgeMask
import com.thisisnsh.cuecard.android.modifiers.glassed
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.cameraControlSurface
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface
import androidx.compose.animation.animateColorAsState
import com.thisisnsh.cuecard.android.services.ReviewPromptService
import com.thisisnsh.cuecard.android.services.TakeStore
import com.thisisnsh.cuecard.android.services.TeleprompterPiPManager
import com.thisisnsh.cuecard.android.services.TeleprompterSettings
import com.thisisnsh.cuecard.android.services.TeleprompterTextAlignment
import androidx.compose.ui.platform.LocalContext
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material.icons.filled.Image
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import com.thisisnsh.cuecard.android.services.ScriptImages
import kotlin.math.abs
import kotlin.math.exp
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.foundation.layout.offset
import androidx.compose.material.icons.outlined.SkipNext
import androidx.compose.material.icons.outlined.SkipPrevious
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.unit.IntOffset
import com.thisisnsh.cuecard.android.services.SettingsService
import kotlin.math.roundToInt
import kotlinx.coroutines.launch

/**
 * How far the script fades into the background at each end, as in the editor.
 * The reading line sits clear of both.
 */
private val TOP_FADE = CUE_EDITOR_EDGE_FADE
private val BOTTOM_FADE = 72.dp

/** The size of the round buttons at the top and beside Play. */
private val HEADER_BUTTON_SIZE = 44.dp

/**
 * Where on screen the line being read sits, as a fraction of the view height,
 * without the reading guide to move it, and in the floating window. Just above
 * centre: high enough to leave the next few lines in view, low enough to read as
 * the middle of the screen rather than the top.
 *
 * It doubles as the script's top inset, so the first line starts on the reading
 * line and a line's scroll target is its own position in the text.
 */
private const val READING_LINE_FRACTION = 0.45f

/** How tall a line of the script is, against its text size. */
private const val LINE_HEIGHT_RATIO = 1.18f

/**
 * How fast the script closes on where it should be. Playback moves the target in
 * small steps and the easing is invisible; a restart or a drag moves it a long
 * way and the same easing carries the script there smoothly.
 */
private const val EASE_TIME_CONSTANT = 0.12

/**
 * How long the script takes to arrive after the overlay has gone. The reader is
 * handed a blank page for that moment and the script comes up onto it, rather
 * than the overlay lifting off a screen that was finished all along.
 */
private const val SCRIPT_FADE_IN_MILLIS = 350

/**
 * The in-app timer is 16 sp over 28 sp text by default. The overlay keeps that
 * proportion to its own text size, so the timer never outgrows it.
 */
private const val TIMER_TO_TEXT_RATIO = 16f / 28f

/** How far the floating window's script fades out at its top and bottom. */
private val OVERLAY_EDGE_FADE = 40.dp

/** How the teleprompter's buttons, top and bottom, fade out and back in. */
private fun <T> controlsFade() = tween<T>(durationMillis = 300, easing = FastOutSlowInEasing)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TeleprompterView(
    content: TeleprompterContent,
    settings: TeleprompterSettings,
    /** What the script is filed under for its takes, if it can be. */
    scriptId: String?,
    /** The script's name, for its audio takes' files. */
    title: String,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val pipManager = TeleprompterPiPManager.shared

    var isPlaying by remember { mutableStateOf(false) }
    /**
     * The clock, read by the frame loop rather than by the layout — writing it
     * sixty times a second shouldn't recompose anything. The readout follows
     * `elapsedSeconds`, which only moves once a second.
     */
    val clock = remember { mutableDoubleStateOf(0.0) }
    var elapsedSeconds by remember { mutableIntStateOf(0) }
    /**
     * Where the script has got to, in seconds of reading. It runs with the clock
     * and a drag moves it — the clock keeps the reader's real elapsed time, so
     * going back for a line re-reads it at reading speed instead of taking that
     * time off the clock.
     */
    val scriptClock = remember { mutableDoubleStateOf(0.0) }
    var showControls by remember { mutableStateOf(true) }
    /**
     * The camera is on, filling the screen under the script: touches on the
     * script focus and zoom it, and the controls stay up.
     */
    var showingCamera by remember { mutableStateOf(false) }
    val camera = rememberCameraSession(showingCamera, scriptId)
    /**
     * The camera is recording, paused or not: the header's buttons step aside
     * and the timer takes the middle until it stops.
     */
    val cameraRecording = camera?.recorder?.isRecording == true
    /** The microphone's recorder is up. The camera and it are never on together. */
    var showingMic by remember { mutableStateOf(false) }
    /** Records sound alone, from the microphone button at the top. Kept through the floating window. */
    val audio = rememberAudioRecorder(showingMic, scriptId, title)
    /** Light text on the dark camera, whatever the theme. */
    val isDark = LocalIsDarkTheme.current || showingCamera
    var countdownValue by remember { mutableIntStateOf(0) }
    var isCountingDown by remember { mutableStateOf(false) }
    /**
     * Whether playback has begun since the last restart. The countdown only runs
     * on the first play; resuming from a pause starts right away.
     */
    var hasStarted by remember { mutableStateOf(false) }

    // MARK: - Follow Me AI state

    /** Listens for Follow Me AI, which moves the script with the reader's words. */
    val voice = remember { VoiceFollower(context) }
    /** The phone can follow a voice, and Follow Me AI is on under AI Features. */
    val offersVoice = remember { VoiceFollower.isSupported(context) } && settings.followsVoiceEnabled
    /**
     * Follow Me AI is on for this read. Off every time the teleprompter opens:
     * it's turned on with the waveform at the top.
     */
    var followsVoice by remember { mutableStateOf(false) }
    /**
     * The character Follow Me AI last brought to the reading line, until the
     * script is moved some other way. The reading line sits on the start of
     * the line it's on, and this keeps where the voice actually is.
     */
    var followedCharacter by remember { mutableStateOf<Int?>(null) }
    /** The full screen's script as last laid out, which reading positions are counted in. */
    val scriptLayout = remember { ScriptLayoutHolder() }
    /**
     * How far the script has arrived. One at all times except across a return
     * from the overlay, where it is taken away as the overlay closes and brought
     * back once the overlay has gone — so the reader is handed a blank page for
     * that moment and the script comes up onto it, rather than the overlay
     * lifting off a screen that was finished all along.
     */
    var scriptVisible by remember { mutableStateOf(true) }
    val scriptAlpha by animateFloatAsState(
        targetValue = if (scriptVisible) 1f else 0f,
        animationSpec = tween(durationMillis = SCRIPT_FADE_IN_MILLIS, easing = LinearOutSlowInEasing),
        label = "scriptAlpha"
    )

    // Nothing but the script for as long as the prompter is up: the gesture bar
    // goes with the rest of it, the way `persistentSystemOverlays(.hidden)` takes
    // the home indicator away on iOS. A swipe from the edge still brings it back.
    val view = LocalView.current
    DisposableEffect(view) {
        val window = (view.context as? Activity)?.window
        val controller = window?.let { WindowCompat.getInsetsController(it, view) }
        controller?.apply {
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsetsCompat.Type.navigationBars())
        }
        onDispose { controller?.show(WindowInsetsCompat.Type.navigationBars()) }
    }

    // A video recorded from now until the teleprompter closes is a take of
    // this script.
    DisposableEffect(Unit) {
        val takeStore = TakeStore.getInstance(context)
        scriptId?.let { takeStore.begin(it) }
        onDispose { takeStore.end() }
    }

    // A read is a stretch of looking without touching, which is exactly what the
    // screen timeout takes for absence. Hold the screen for as long as the
    // prompter is up.
    DisposableEffect(view) {
        val window = (view.context as? Activity)?.window
        window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }

    // Android reports the overlay closing once, where iOS has a will-end and a
    // did-end, so the blanking hangs off the overlay's own state rather than off
    // a pair of callbacks.
    LaunchedEffect(pipManager.isPiPActive) {
        scriptVisible = !pipManager.isPiPActive
    }

    // The scroll offsets that put each rendered line on the reading line, and
    // where the script actually is right now.
    var lineOffsets by remember { mutableStateOf(FloatArray(0)) }
    var scrollPx by remember { mutableFloatStateOf(0f) }
    var contentHeightPx by remember { mutableFloatStateOf(0f) }
    var viewportHeightPx by remember { mutableFloatStateOf(0f) }
    var isUserScrolling by remember { mutableStateOf(false) }
    /** Set when the script should arrive at its target without easing. */
    var settleNext by remember { mutableStateOf(true) }
    /** The full-screen reading line each `[anchor]` in the script is on, in order. */
    var anchorLines by remember { mutableStateOf(emptyList<Double>()) }

    /**
     * Where the reading guide sits, as a fraction of the view height. Kept here
     * as well as in Settings, which saves it a moment later, so the script lines
     * up with the guide in the same frame it's let go.
     */
    var readingGuidePosition by remember { mutableFloatStateOf(settings.readingGuidePosition) }
    LaunchedEffect(settings.readingGuidePosition) { readingGuidePosition = settings.readingGuidePosition }
    /** Where the reading guide is while it's being dragged, in pixels from the top. */
    var draggedReadingLine by remember { mutableStateOf<Float?>(null) }
    val scope = rememberCoroutineScope()

    val timerDuration = settings.timerDurationSeconds

    /**
     * How long the whole script takes at the current speed: the time for the last
     * line to reach the reading line. Zero until the script has laid out.
     */
    fun scriptDuration(): Double {
        val lines = lineOffsets.size
        return if (lines > 1 && settings.linesPerMinute > 0) {
            (lines - 1) * 60.0 / settings.linesPerMinute
        } else {
            0.0
        }
    }

    LaunchedEffect(lineOffsets.size, settings.linesPerMinute) {
        pipManager.scriptDuration = scriptDuration()
    }

    // Settings are read live, so a size, speed or layout changed mid-run shows at once.
    LaunchedEffect(settings) {
        pipManager.update(settings)
    }

    // MARK: - Timer readout

    val timerColor = if (isCountingDown) {
        settings.timerStyle.countdownColor.color(isDark)
    } else {
        settings.timerStyle.color(remaining = timerDuration - elapsedSeconds, duration = timerDuration).color(isDark)
    }

    val timeDisplay = when {
        isCountingDown -> " ${TeleprompterParser.formatTime(countdownValue)} "
        timerDuration > 0 -> " ${TeleprompterParser.formatTime(timerDuration - elapsedSeconds)} "
        else -> " ${TeleprompterParser.formatTime(elapsedSeconds)} "
    }

    // MARK: - Playback

    fun updatePiP() {
        pipManager.updateState(
            elapsedTime = clock.doubleValue,
            isPlaying = isPlaying,
            countdownValue = countdownValue,
            isCountingDown = isCountingDown
        )
    }

    fun play() {
        isPlaying = true
        hasStarted = true
        updatePiP()
        AnalyticsEvents.logEvent("teleprompter_play")
    }

    fun pause() {
        if (isCountingDown) {
            isCountingDown = false
            countdownValue = 0
            updatePiP()
            return
        }
        isPlaying = false
        updatePiP()
        AnalyticsEvents.logEvent("teleprompter_pause")
    }

    fun startCountdownThenPlay() {
        // Only count down from the top of the script — a resume plays immediately.
        if (settings.countdownSeconds <= 0 || hasStarted) {
            play()
            return
        }

        countdownValue = settings.countdownSeconds
        isCountingDown = true
        updatePiP()
    }

    /**
     * `syncingCamera` says whether the camera's recording follows, when that's
     * turned on in Settings. Off when the camera is what asked.
     */
    fun togglePlayPause(syncingCamera: Boolean = true) {
        val wasRunning = isPlaying || isCountingDown
        if (wasRunning) pause() else startCountdownThenPlay()
        showControls = true
        val recorder = camera?.recorder
        if (syncingCamera && settings.syncsCamera && recorder != null) {
            if (wasRunning) recorder.setRecordingPaused(true) else recorder.record()
        }
    }

    /**
     * Plays when the camera starts or resumes recording, and pauses when it
     * pauses or stops, if that's turned on in Settings.
     */
    fun followCamera(control: CameraControl) {
        if (!settings.syncsCamera) return
        val shouldRun = control == CameraControl.RECORD
        if (shouldRun != (isPlaying || isCountingDown)) togglePlayPause(syncingCamera = false)
    }

    LaunchedEffect(showingCamera) {
        pipManager.cameraPresentationChanged(showingCamera)
        showControls = true
    }

    /** Back to the first line, which the script scrolls up to rather than snapping. */
    fun restart() {
        isCountingDown = false
        countdownValue = 0
        clock.doubleValue = 0.0
        elapsedSeconds = 0
        scriptClock.doubleValue = 0.0
        isPlaying = false
        hasStarted = false
        voice.restart()
        followedCharacter = null
        updatePiP()
        AnalyticsEvents.logEvent("teleprompter_restart")
    }

    /** After a session long enough to judge, the library asks how it went. */
    fun finishFollowingVoice() {
        if (!followsVoice) return
        followsVoice = false
        followedCharacter = null
        VoiceFeedback.finish(voice.takeMetrics())
    }

    // Closed by Back as well as by the close button. The microphone is let go
    // either way.
    DisposableEffect(Unit) {
        onDispose {
            finishFollowingVoice()
            voice.stop()
        }
    }

    fun stopAndDismiss() {
        finishFollowingVoice()
        isPlaying = false
        isCountingDown = false
        pipManager.cleanup()
        AnalyticsEvents.logEvent(
            "teleprompter_closed",
            mapOf("elapsed_time" to clock.doubleValue.toInt())
        )
        ReviewPromptService.getInstance(context).recordCompletedSession()
        // A take still recording is filed before the editor looks for new takes.
        audio.stop()
        onDismiss()
    }

    // MARK: - The overlay

    DisposableEffect(Unit) {
        pipManager.configure(settings = settings, timerDuration = timerDuration)

        // Straight to the same handlers the on-screen buttons use, so the overlay
        // reports back what it did. Without that report the overlay's own button
        // keeps saying Pause after a pause, and the next tap asks to pause again.
        pipManager.onRestartFromPiP = { restart() }

        // Coming back from the overlay, the script is already where the overlay
        // left it, so it settles rather than scrolling there.
        pipManager.onPiPRestoreUI = { settleNext = true }

        AnalyticsEvents.logEvent(
            "teleprompter_started",
            mapOf(
                "word_count" to content.words.size,
                "timer_duration" to timerDuration
            )
        )

        onDispose {
            pipManager.onPlayPauseFromPiP = null
            pipManager.onRestartFromPiP = null
            pipManager.onPiPRestoreUI = null
        }
    }

    // MARK: - The clock and the scroll

    fun maxScroll(): Float = (contentHeightPx - viewportHeightPx).coerceAtLeast(0f)

    /** Where the script should be, in pixels, for the time on its own clock. */
    fun targetOffset(): Float {
        if (lineOffsets.size < 2) return 0f

        val position = (scriptClock.doubleValue * settings.linesPerMinute / 60.0)
            .coerceIn(0.0, (lineOffsets.size - 1).toDouble())
        val line = position.toInt().coerceAtMost(lineOffsets.size - 2)
        val fraction = (position - line).toFloat()
        val target = lineOffsets[line] + (lineOffsets[line + 1] - lineOffsets[line]) * fraction

        return target.coerceIn(0f, maxScroll())
    }

    val scrollableState = rememberScrollableState { delta ->
        isUserScrolling = true
        // Upside down, the script follows the finger the other way.
        val direction = if (settings.flipsTextVertically) -1f else 1f
        val previous = scrollPx
        scrollPx = (scrollPx - delta * direction).coerceIn(0f, maxScroll())
        (previous - scrollPx) * direction
    }

    /**
     * The inverse of the line-to-offset map: which line, fractionally, sits on
     * the reading line at this scroll offset.
     */
    fun linePosition(offset: Float): Double {
        val offsets = lineOffsets
        if (offsets.size < 2) return 0.0
        if (offset <= offsets[0]) return 0.0
        if (offset >= offsets[offsets.size - 1]) return (offsets.size - 1).toDouble()

        var low = 0
        var high = offsets.size - 1
        while (low + 1 < high) {
            val mid = (low + high) / 2
            if (offsets[mid] <= offset) low = mid else high = mid
        }

        val span = offsets[low + 1] - offsets[low]
        if (span <= 0f) return low.toDouble()
        return low + ((offset - offsets[low]) / span).toDouble()
    }

    // Letting go hands the scroll back to playback, which carries on from the line
    // the reader left on the reading line. Only the script's own clock moves — the
    // timer is untouched, so going back for a line costs nothing on it.
    LaunchedEffect(scrollableState.isScrollInProgress) {
        if (!scrollableState.isScrollInProgress && isUserScrolling) {
            isUserScrolling = false
            followedCharacter = null
            if (settings.linesPerMinute > 0) {
                scriptClock.doubleValue = linePosition(scrollPx) * 60.0 / settings.linesPerMinute
            }
        }
    }

    // MARK: - Anchors

    /** The line the script shows on the reading line now. Past the last line the text rests there. */
    fun currentLine(): Double =
        minOf(scriptClock.doubleValue, scriptDuration()) * settings.linesPerMinute / 60.0

    /**
     * The anchor the next jump forward lands on, if there's one ahead. The end of
     * the script counts as one, after the last.
     */
    fun nextAnchorLine(): Double? {
        val current = currentLine()
        val end = (lineOffsets.size - 1).coerceAtLeast(0).toDouble()
        return (anchorLines + end).firstOrNull { it > current + 0.05 }
    }

    /**
     * Where a jump back lands: the start of the stretch being read, or — within
     * its first line — the anchor before that. The start of the script counts
     * as one.
     */
    fun previousAnchorLine(): Double? {
        val current = currentLine()
        return (listOf(0.0) + anchorLines).lastOrNull { it < current - 1 }
    }

    // Derived, so the buttons only recompose when one is reached, not every frame.
    // Remade with the settings, which the line count is read through.
    val canJumpToNextAnchor by remember(settings) { derivedStateOf { nextAnchorLine() != null } }
    val canJumpToPreviousAnchor by remember(settings) { derivedStateOf { previousAnchorLine() != null } }

    /**
     * Move the script to the next `[anchor]`, or back to the one before. Like a
     * drag, the timer is left as it is, and the script scrolls there so the
     * reader sees which way it went.
     */
    fun jumpToAnchor(forward: Boolean) {
        val line = (if (forward) nextAnchorLine() else previousAnchorLine()) ?: return
        if (settings.linesPerMinute <= 0) return
        followedCharacter = null
        scriptClock.doubleValue = line * 60.0 / settings.linesPerMinute
        showControls = true
    }

    // MARK: - Reading guide

    val lineHeightPx = with(density) { (settings.fontSize * LINE_HEIGHT_RATIO).sp.toPx() }
    val topFadePx = with(density) { TOP_FADE.toPx() }
    val bottomFadePx = with(density) { BOTTOM_FADE.toPx() }

    /** Keeps the line on the reading guide clear of the fades at both ends. */
    fun clampedReadingLine(line: Float): Float {
        val lowest = maxOf(topFadePx, viewportHeightPx - bottomFadePx - lineHeightPx)
        return line.coerceIn(topFadePx, lowest)
    }

    /**
     * How far down the view the top of the line being read sits: wherever the
     * reader has put the reading guide, or the default spot without it.
     */
    fun readingLine(): Float =
        if (settings.showsReadingGuide) {
            clampedReadingLine(viewportHeightPx * readingGuidePosition)
        } else {
            viewportHeightPx * READING_LINE_FRACTION
        }

    /**
     * Put the reading line at `line`. The script stays where it is on screen,
     * and the line now on the reading line is the one being read.
     */
    fun moveReadingLine(line: Float) {
        if (viewportHeightPx <= 0f) return
        val shift = line - readingLine()
        followedCharacter = null
        scrollPx = (scrollPx + shift).coerceIn(0f, maxScroll())
        if (settings.linesPerMinute > 0) {
            scriptClock.doubleValue = linePosition(scrollPx) * 60.0 / settings.linesPerMinute
        }
        val position = line / viewportHeightPx
        readingGuidePosition = position
        scope.launch { SettingsService.getInstance(context).update { it.copy(readingGuidePosition = position) } }
    }

    // One loop drives everything that moves: the clock, the countdown, the
    // easing, and the auto-hiding controls.
    LaunchedEffect(Unit) {
        var lastFrame = 0L
        var lastCountdownTick = 0L
        var controlsShownAt = 0L

        while (true) {
            withFrameNanos { now ->
                val delta = if (lastFrame == 0L) 0.0 else (now - lastFrame) / 1_000_000_000.0
                lastFrame = now

                if (isCountingDown) {
                    if (lastCountdownTick == 0L) lastCountdownTick = now
                    if (now - lastCountdownTick >= 1_000_000_000L) {
                        lastCountdownTick = now
                        countdownValue -= 1
                        if (countdownValue <= 0) {
                            isCountingDown = false
                            countdownValue = 0
                            isPlaying = true
                            hasStarted = true
                            AnalyticsEvents.logEvent("teleprompter_play")
                        }
                        updatePiP()
                    }
                } else {
                    lastCountdownTick = 0L
                }

                if (isPlaying && delta > 0) {
                    clock.doubleValue += delta
                    // Following a voice, the script stays where the voice last
                    // put it. The clock still runs, for the timer.
                    if (!followsVoice) scriptClock.doubleValue += delta
                    val seconds = clock.doubleValue.toInt()
                    if (seconds != elapsedSeconds) elapsedSeconds = seconds
                    updatePiP()
                }

                // The script closes on its target unless the reader has hold of it.
                if (!isUserScrolling) {
                    val target = targetOffset()
                    if (settleNext) {
                        scrollPx = target
                        settleNext = false
                    } else {
                        val distance = target - scrollPx
                        if (abs(distance) > 0.05f) {
                            scrollPx += (distance * (1 - exp(-delta / EASE_TIME_CONSTANT))).toFloat()
                        } else {
                            scrollPx = target
                        }
                    }
                }

                // Controls auto-hide after three seconds of playback.
                if (showControls) {
                    if (controlsShownAt == 0L) controlsShownAt = now
                    // They stay while the camera is open, to reach its button.
                    if (isPlaying && !showingCamera && now - controlsShownAt >= 3_000_000_000L) {
                        showControls = false
                        controlsShownAt = 0L
                    }
                    if (!isPlaying) controlsShownAt = now
                } else {
                    controlsShownAt = 0L
                }
            }
        }
    }

    var viewportWidthPx by remember { mutableFloatStateOf(0f) }

    // MARK: - Margins

    /**
     * How far the script sits in from each side, in dp. Kept here as well as
     * in Settings, which saves it a moment later, so the script rewraps in the
     * same frame the margin line is let go.
     */
    var scriptMargin by remember { mutableFloatStateOf(settings.scriptMargin) }
    LaunchedEffect(settings.scriptMargin) { scriptMargin = settings.scriptMargin }
    /**
     * Where the margin line is while it's being dragged, in pixels from the
     * edge. The script only rewraps to it once it's let go.
     */
    var draggedMargin by remember { mutableStateOf<Float?>(null) }

    /** A margin held to the range, and so the lines keep at least 40% of the width. */
    fun clampedMargin(marginPx: Float): Float {
        val range = TeleprompterSettings.SCRIPT_MARGIN_RANGE
        val lowest = with(density) { range.start.dp.toPx() }
        val highest = maxOf(lowest, minOf(with(density) { range.endInclusive.dp.toPx() }, viewportWidthPx * 0.3f))
        return marginPx.coerceIn(lowest, highest)
    }

    /** How far the script sits in from each side, in pixels: the reader's margin, held to the width. */
    fun scriptMarginPx(): Float = clampedMargin(with(density) { scriptMargin.dp.toPx() })

    /**
     * How far the margin is set in past its narrowest, as a share of the
     * width, which is how the floating window sizes its own. Kept from the
     * full screen: in the window, the screen is the window.
     */
    var marginShare by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(scriptMargin, viewportWidthPx, pipManager.isPiPActive) {
        if (pipManager.isPiPActive || viewportWidthPx <= 0f) return@LaunchedEffect
        val lowest = with(density) { TeleprompterSettings.SCRIPT_MARGIN_RANGE.start.dp.toPx() }
        marginShare = ((scriptMarginPx() - lowest) / viewportWidthPx).coerceAtLeast(0f)
    }

    /** Sets both margins to `marginPx`, and keeps them for next time. */
    fun moveMargin(marginPx: Float) {
        val margin = with(density) { clampedMargin(marginPx).toDp().value }
        scriptMargin = margin
        scope.launch { SettingsService.getInstance(context).update { it.copy(scriptMargin = margin) } }
    }

    /**
     * The margin line is for setting up a read: it steps aside while the
     * script moves, Follow Me AI is on, or the camera is recording.
     */
    val hidesMarginLine = isPlaying || isCountingDown || followsVoice || cameraRecording

    // An image is as wide as the text, and at most half the screen tall, so the
    // reading line and the image passing it are in view together.
    val imageWidth = with(density) { (viewportWidthPx - 2 * scriptMarginPx()).coerceAtLeast(1f).toSp() }
    val maxImageHeight = with(density) { (viewportHeightPx * 0.5f).coerceAtLeast(1f).toSp() }
    val script = remember(
        content.fullText, settings.cueColor, settings.fontSize, settings.textAlignment, isDark,
        imageWidth, maxImageHeight
    ) {
        buildScript(
            content, settings.cueColor, settings.fontSize.toFloat(), settings.textAlignment, isDark,
            imageWidth = imageWidth,
            maxImageHeight = maxImageHeight
        )
    }

    // MARK: - Follow Me AI

    /** Where the reading line is in the script's text. */
    fun readingCharacter(): Int? =
        followedCharacter ?: scriptLayout.layout?.let { layout ->
            // A position a hair short of a line's start still counts as that line.
            script.character(layout, readingLine = (currentLine() + 1e-6).toInt())
        }

    /** Bring the line the reader's voice has reached to the reading line, scrolling there. */
    fun followVoice(character: Int) {
        val layout = scriptLayout.layout ?: return
        if (settings.linesPerMinute <= 0 || lineOffsets.size < 2) return
        // The first words said start the clock, without a countdown: the
        // reader has already begun.
        if (!isPlaying) {
            isCountingDown = false
            countdownValue = 0
            play()
        }
        val line = minOf(script.readingLine(layout, character), lineOffsets.size - 1)
        scriptClock.doubleValue = line * 60.0 / settings.linesPerMinute
        followedCharacter = character
    }

    fun listen() {
        val text = script.text.text
        scope.launch {
            voice.start(text)
            // Picking up again after a stop carries the clock on at once.
            if (voice.isListening && hasStarted && !isPlaying) play()
        }
    }

    val microphonePermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) listen() else voice.microphoneDenied()
    }

    /** Listen, asking for the microphone first if it hasn't been allowed. */
    fun startListening(asking: Boolean = true) {
        when {
            VoiceFollower.hasMicrophonePermission(context) -> listen()
            asking -> microphonePermission.launch(Manifest.permission.RECORD_AUDIO)
            else -> voice.microphoneDenied()
        }
    }

    /** Stop listening, and the clock with it. */
    fun stopListening() {
        voice.stop()
        if (isPlaying || isCountingDown) pause()
    }

    /** Hand the script's movement to the reader's voice, and start listening. */
    fun startFollowingVoice() {
        if (isPlaying || isCountingDown) pause()
        followedCharacter = null
        followsVoice = true
        startListening()
    }

    /** Back to scrolling at the set speed, paused. */
    fun stopFollowingVoice() {
        stopListening()
        followsVoice = false
        followedCharacter = null
    }

    SideEffect {
        voice.onProgress = ::followVoice
        voice.readingCharacter = ::readingCharacter
        // Straight to the same handlers the on-screen buttons use, so the overlay
        // reports back what it did. Without that report the overlay's own button
        // keeps saying Pause after a pause, and the next tap asks to pause again.
        // Following a voice, they listen and stop listening. The overlay can't
        // ask for the microphone, so it only listens if it's been allowed.
        pipManager.onPlayPauseFromPiP = { playing ->
            when {
                !followsVoice -> if (playing) play() else pause()
                playing -> startListening(asking = false)
                else -> stopListening()
            }
        }
    }

    if (pipManager.isPiPActive) {
        TeleprompterOverlay(
            script = remember(content.fullText, settings.cueColor, settings.pipFontSize, settings.textAlignment, isDark) {
                { imageWidth: TextUnit, maxImageHeight: TextUnit ->
                    buildScript(
                        content, settings.cueColor, settings.pipFontSize.toFloat(), settings.textAlignment, isDark,
                        imageWidth = imageWidth,
                        maxImageHeight = maxImageHeight
                    )
                }
            },
            scriptTime = { scriptClock.doubleValue },
            scriptDuration = { scriptDuration() },
            timeDisplay = timeDisplay,
            timerColor = timerColor,
            showsTimer = settings.showsTimer,
            isCountingDown = isCountingDown,
            timerFontSize = settings.pipFontSize * TIMER_TO_TEXT_RATIO,
            isMirrored = settings.mirrorsText,
            isFlippedVertically = settings.flipsTextVertically,
            quarterTurns = pipManager.pageTurns,
            voiceCharacter = { if (followsVoice) readingCharacter() else null },
            marginShare = marginShare,
            isDark = isDark
        )
        return
    }

    /**
     * The buttons at the top fade with the ones below, and stay while the
     * camera is open, unless it's recording.
     */
    val headerButtonsHidden = (!showControls && !showingCamera) || cameraRecording
    /** Taps on the script show and hide the controls, except over the camera, where they focus it. */
    fun toggleControls() {
        if (!showingCamera) showControls = !showControls
    }
    /** How tall the controls at the bottom are: the camera's notes and recording time sit above them. */
    var footerHeight by remember { mutableStateOf(0.dp) }

    Box(modifier = Modifier.fillMaxSize()) {
        // Under everything, up past the header.
        AnimatedVisibility(visible = camera != null, enter = fadeIn(), exit = fadeOut()) {
            rememberLast(camera)?.let { CameraBackground(it, visibility = settings.cameraVisibility) }
        }

        Scaffold(
            containerColor = if (showingCamera) Color.Transparent else AppColors.background(isDark),
            topBar = {
                TeleprompterHeader(
                    timeDisplay = timeDisplay,
                    timerColor = timerColor,
                    showsTimer = settings.showsTimer,
                    buttonsHidden = headerButtonsHidden,
                    showingCamera = showingCamera,
                    showingMic = showingMic,
                    isRecordingAudio = audio.isRecording,
                    isDark = isDark,
                    onMic = {
                        AnalyticsEvents.logButtonClick(
                            if (showingMic) "teleprompter_audio_close" else "teleprompter_audio",
                            "teleprompter"
                        )
                        if (!showingMic) showingCamera = false
                        showingMic = !showingMic
                    },
                    onClose = {
                        AnalyticsEvents.logButtonClick("teleprompter_close", "teleprompter")
                        stopAndDismiss()
                    },
                    onCamera = {
                        AnalyticsEvents.logButtonClick("teleprompter_camera", "teleprompter")
                        if (!showingCamera) showingMic = false
                        showingCamera = !showingCamera
                    },
                    onTap = ::toggleControls
                )
            }
        ) { padding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .clipToBounds()
                        .onSizeChanged { size ->
                            viewportWidthPx = size.width.toFloat()
                            if (size.height.toFloat() != viewportHeightPx) {
                                viewportHeightPx = size.height.toFloat()
                                settleNext = true
                            }
                        }
                        .scrollable(state = scrollableState, orientation = Orientation.Vertical)
                        // Over the camera, a tap focuses it, touch and hold
                        // locks it, and a pinch zooms.
                        .cameraGestures(camera, onTap = ::toggleControls)
                        // A mask rather than a painted fade while the camera is
                        // open, so the picture behind stays clear.
                        .then(
                            if (showingCamera) {
                                Modifier.scriptEdgeMask(top = TOP_FADE, bottom = BOTTOM_FADE)
                            } else {
                                Modifier.scriptEdgeFade(isDark = isDark, top = TOP_FADE, bottom = BOTTOM_FADE)
                            }
                        )
                        // Held back while the overlay is closing, so the script
                        // arrives on the blank page rather than being there waiting
                        // behind it. See `scriptVisible`.
                        // Upside down about the view, inside the fades, which stay
                        // where they are on screen.
                        .graphicsLayer {
                            alpha = scriptAlpha
                            scaleY = if (settings.flipsTextVertically) -1f else 1f
                        }
                ) {
                    val topPadding = with(density) { readingLine().toDp() }
                    val bottomPadding = with(density) { (viewportHeightPx - readingLine()).toDp() }

                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .wrapContentHeight(align = Alignment.Top, unbounded = true)
                            .graphicsLayer { translationY = -scrollPx }
                            .onSizeChanged { contentHeightPx = it.height.toFloat() }
                    ) {
                        Spacer(modifier = Modifier.height(topPadding))

                        Text(
                            text = script.text,
                            inlineContent = script.inlineContent,
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = with(density) { scriptMarginPx().toDp() })
                                // Flipped for reading off a teleprompter's mirror.
                                .graphicsLayer { scaleX = if (settings.mirrorsText) -1f else 1f },
                            onTextLayout = { layout ->
                                scriptLayout.layout = layout
                                val offsets = script.readingLineOffsets(layout)
                                if (!offsets.contentEquals(lineOffsets)) {
                                    lineOffsets = offsets
                                    settleNext = true
                                }
                                anchorLines = script.anchorLines(layout)
                            }
                        )

                        Spacer(modifier = Modifier.height(bottomPadding))
                    }
                }

                // Under the reading guide, so where their touch areas meet at
                // the top, the guide wins. Not flipped with the script: the
                // margins are the same on both sides, so it stays at the top
                // left, where a drag right always widens them.
                if (viewportWidthPx > 0f && viewportHeightPx > 0f) {
                    AnimatedVisibility(
                        visible = !hidesMarginLine,
                        modifier = Modifier.fillMaxSize(),
                        enter = fadeIn(controlsFade()),
                        exit = fadeOut(controlsFade())
                    ) {
                        MarginLine(
                            x = draggedMargin ?: scriptMarginPx(),
                            bottom = viewportHeightPx - bottomFadePx,
                            handleHeight = topFadePx,
                            isDark = isDark,
                            onDrag = { amount -> draggedMargin = clampedMargin((draggedMargin ?: scriptMarginPx()) + amount) },
                            onDragEnd = {
                                draggedMargin?.let(::moveMargin)
                                draggedMargin = null
                            },
                            onStep = { amount -> moveMargin(scriptMarginPx() + amount) },
                            modifier = Modifier.fillMaxSize()
                        )
                    }
                }

                // Stays up while the buttons fade: it's there to read by.
                if (settings.showsReadingGuide && viewportHeightPx > 0f) {
                    val line = draggedReadingLine ?: readingLine()
                    ReadingGuide(
                        y = line + lineHeightPx / 2,
                        margin = draggedMargin ?: scriptMarginPx(),
                        isDark = isDark,
                        onDrag = { amount ->
                            draggedReadingLine = clampedReadingLine((draggedReadingLine ?: readingLine()) + amount)
                        },
                        onDragEnd = {
                            draggedReadingLine?.let(::moveReadingLine)
                            draggedReadingLine = null
                        },
                        onStep = { lines -> moveReadingLine(clampedReadingLine(readingLine() + lineHeightPx * lines)) },
                        isFlippedVertically = settings.flipsTextVertically,
                        modifier = Modifier
                            .fillMaxSize()
                            // Flipped with the script, so it stays beside the same line.
                            .graphicsLayer {
                                scaleX = if (settings.mirrorsText) -1f else 1f
                                scaleY = if (settings.flipsTextVertically) -1f else 1f
                            }
                    )
                }

                // The anchors out at the edges, when the script has any, and the
                // floating window, Play and restart together in the middle.
                // Up the whole time the camera fills the screen: a tap there
                // focuses it instead.
                AnimatedVisibility(
                    visible = showControls || showingCamera,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .widthIn(max = 480.dp)
                        .fillMaxWidth()
                        .onSizeChanged { footerHeight = with(density) { it.height.toDp() } },
                    enter = fadeIn(controlsFade()),
                    exit = fadeOut(controlsFade())
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        // Follow Me AI's switch over the play button: its name while
                        // it's off, and what it's doing, or why it can't, while it's on.
                        if (offersVoice) {
                            FollowVoiceButton(
                                status = voice.status,
                                isOn = followsVoice,
                                isWaiting = !hasStarted,
                                isDark = isDark,
                                camera = showingCamera,
                                // Clear of the play button's glow.
                                modifier = Modifier.padding(start = 44.dp, end = 44.dp, bottom = 16.dp)
                            ) {
                                AnalyticsEvents.logButtonClick(
                                    if (followsVoice) "teleprompter_follow_voice_off" else "teleprompter_follow_voice_on",
                                    "teleprompter"
                                )
                                if (followsVoice) stopFollowingVoice() else startFollowingVoice()
                            }
                        }

                        Row(
                            modifier = Modifier.padding(start = 20.dp, end = 20.dp, bottom = 20.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            // Kept in the row while there's none, so the buttons around
                            // them don't move.
                            AnchorButton(
                                forward = false,
                                isEnabled = canJumpToPreviousAnchor,
                                isShown = content.hasAnchors,
                                isDark = isDark,
                                camera = showingCamera
                            ) {
                                AnalyticsEvents.logButtonClick("previous_anchor", "teleprompter")
                                jumpToAnchor(forward = false)
                            }

                            Spacer(modifier = Modifier.weight(1f).widthIn(min = 8.dp))

                            Row(
                                horizontalArrangement = Arrangement.spacedBy(16.dp),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                // Kept in the row even when the overlay is unavailable,
                                // and only made invisible and untouchable. Gone too
                                // while the camera is open: the overlay doesn't open then.
                                Box(
                                    modifier = Modifier
                                        .size(HEADER_BUTTON_SIZE)
                                        .alpha(if (!pipManager.isPiPPossible || showingCamera) 0f else 1f)
                                        .glassed(CircleShape, isDark)
                                        .clickableWithoutRipple {
                                            if (!pipManager.isPiPPossible || showingCamera) return@clickableWithoutRipple
                                            AnalyticsEvents.logButtonClick(
                                                if (pipManager.isPiPActive) "pip_exit" else "pip_enter",
                                                "teleprompter"
                                            )
                                            if (pipManager.isPiPActive) {
                                                pipManager.stopPiP()
                                                AnalyticsEvents.logEvent("teleprompter_pip_stopped")
                                            } else if (pipManager.enterPiP()) {
                                                AnalyticsEvents.logEvent("teleprompter_pip_started")
                                            }
                                        },
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(
                                        imageVector = if (pipManager.isPiPActive) {
                                            Icons.Filled.PictureInPictureAlt
                                        } else {
                                            Icons.Filled.PictureInPicture
                                        },
                                        contentDescription = if (pipManager.isPiPActive) {
                                            stringResource(R.string.close_overlay)
                                        } else {
                                            stringResource(R.string.start_overlay)
                                        },
                                        tint = AppColors.textPrimary(isDark),
                                        modifier = Modifier.size(20.dp)
                                    )
                                }

                                if (followsVoice) {
                                    VoicePlayButton(
                                        isListening = voice.isListening,
                                        isDark = isDark,
                                        camera = showingCamera,
                                        onClick = {
                                            AnalyticsEvents.logButtonClick(
                                                if (voice.isListening) "teleprompter_follow_voice_stop" else "teleprompter_follow_voice_listen",
                                                "teleprompter"
                                            )
                                            if (voice.isListening) stopListening() else startListening()
                                            showControls = true
                                        }
                                    )
                                } else {
                                    // During the countdown the button shows the seconds left,
                                    // on the countdown color, and switches to the pause icon
                                    // once playback starts. It still pauses while showing a number.
                                    Box(
                                        modifier = Modifier
                                            .size(64.dp)
                                            .readerControlSurface(
                                                CircleShape,
                                                isDark,
                                                camera = showingCamera,
                                                tint = when {
                                                    isCountingDown -> settings.timerStyle.countdownColor.color(isDark)
                                                    // Solid white over the camera.
                                                    showingCamera -> Color.White
                                                    else -> AppColors.green(isDark)
                                                }
                                            )
                                            .clickableWithoutRipple {
                                                AnalyticsEvents.logButtonClick(
                                                    if (isPlaying || isCountingDown) "pause" else "play",
                                                    "teleprompter"
                                                )
                                                togglePlayPause()
                                            },
                                        contentAlignment = Alignment.Center
                                    ) {
                                        Crossfade(
                                            targetState = isCountingDown,
                                            animationSpec = tween(120),
                                            label = "playButton"
                                        ) { showsNumber ->
                                            if (showsNumber) {
                                                val startingIn = stringResource(R.string.pause_starting_in, countdownValue)
                                                Text(
                                                    text = "$countdownValue",
                                                    fontSize = 30.sp,
                                                    fontWeight = FontWeight.Bold,
                                                    color = if (isDark) Color.Black else Color.White,
                                                    modifier = Modifier.semantics {
                                                        contentDescription = startingIn
                                                    }
                                                )
                                            } else {
                                                Icon(
                                                    imageVector = if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                                                    contentDescription = if (isPlaying) stringResource(R.string.pause) else stringResource(R.string.play),
                                                    tint = if (isDark) Color.Black else Color.White,
                                                    modifier = Modifier.size(28.dp)
                                                )
                                            }
                                        }
                                    }
                                }

                                Box(
                                    modifier = Modifier
                                        .size(HEADER_BUTTON_SIZE)
                                        .readerControlSurface(CircleShape, isDark, camera = showingCamera)
                                        .clickableWithoutRipple {
                                            AnalyticsEvents.logButtonClick("restart", "teleprompter")
                                            restart()
                                        },
                                    contentAlignment = Alignment.Center
                                ) {
                                    Icon(
                                        imageVector = Icons.Filled.Refresh,
                                        contentDescription = stringResource(R.string.restart),
                                        tint = AppColors.textPrimary(isDark),
                                        modifier = Modifier.size(20.dp)
                                    )
                                }
                            }

                            Spacer(modifier = Modifier.weight(1f).widthIn(min = 8.dp))

                            AnchorButton(
                                forward = true,
                                isEnabled = canJumpToNextAnchor,
                                isShown = content.hasAnchors,
                                isDark = isDark,
                                camera = showingCamera
                            ) {
                                AnalyticsEvents.logButtonClick("next_anchor", "teleprompter")
                                jumpToAnchor(forward = true)
                            }
                        }
                    }
                }

                // The camera's buttons and notes, over the picture drawn
                // under the script.
                if (camera != null) {
                    CameraControls(session = camera, footer = footerHeight, onControl = ::followCamera)
                }
            }
        }

        // The microphone's controls stay up while they're open, just below the header.
        AnimatedVisibility(
            visible = showingMic,
            modifier = Modifier
                .align(Alignment.TopCenter)
                .statusBarsPadding()
                .padding(start = 20.dp, end = 20.dp, top = HEADER_BUTTON_SIZE + 16.dp),
            enter = fadeIn(),
            exit = fadeOut()
        ) {
            AudioRecorderBar(recorder = audio, scriptId = scriptId, screen = "teleprompter_audio", isDark = isDark)
        }

        CameraSheets(camera)
    }
}

/**
 * Close and the timer on the left; the microphone and the camera on the
 * right. The buttons fade
 * like the ones below, in place. The timer stays up, and moves to the middle of
 * the row while they're gone. A tap anywhere else on the row does what a tap
 * on the script does.
 */
@Composable
private fun TeleprompterHeader(
    timeDisplay: String,
    timerColor: Color,
    /** Off in Settings: Play shows the countdown too, so nothing goes missing. */
    showsTimer: Boolean,
    buttonsHidden: Boolean,
    showingCamera: Boolean,
    showingMic: Boolean,
    /** While audio records, neither the microphone nor the camera can be switched: Stop is on its own bar. */
    isRecordingAudio: Boolean,
    isDark: Boolean,
    onMic: () -> Unit,
    onClose: () -> Unit,
    onCamera: () -> Unit,
    onTap: () -> Unit
) {
    val buttonsAlpha by animateFloatAsState(if (buttonsHidden) 0f else 1f, controlsFade(), label = "headerButtons")
    val timerBias by animateFloatAsState(if (buttonsHidden) 0f else -1f, controlsFade(), label = "timerPlace")
    val timerInset by animateDpAsState(if (buttonsHidden) 0.dp else HEADER_BUTTON_SIZE + 8.dp, controlsFade(), label = "timerInset")
    // Past the row, so a tap on the status bar's strip counts too. Clear over
    // the camera, which runs up under it.
    val background by animateColorAsState(
        if (showingCamera) Color.Transparent else AppColors.background(isDark),
        tween(200),
        label = "headerBackground"
    )
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(background)
            .statusBarsPadding()
            .pointerInput(Unit) { detectTapGestures { onTap() } }
            .padding(horizontal = 20.dp, vertical = 4.dp)
    ) {
        Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            HeaderButton(
                icon = Icons.Filled.Close,
                description = stringResource(R.string.close),
                isDark = isDark,
                modifier = Modifier.alpha(buttonsAlpha),
                isEnabled = !buttonsHidden,
                camera = showingCamera,
                onClick = onClose
            )
            Spacer(modifier = Modifier.weight(1f))
            MicButton(
                isOn = showingMic,
                isRecording = isRecordingAudio,
                isDark = isDark,
                camera = showingCamera,
                modifier = Modifier.alpha(buttonsAlpha),
                isEnabled = !buttonsHidden && !isRecordingAudio,
                onClick = onMic
            )
            Spacer(modifier = Modifier.width(8.dp))
            CameraButton(
                isOn = showingCamera,
                isDark = isDark,
                modifier = Modifier.alpha(if (isRecordingAudio) buttonsAlpha * 0.4f else buttonsAlpha),
                isEnabled = !buttonsHidden && !isRecordingAudio,
                onClick = onCamera
            )
        }
        // Over the row rather than in it, so it can slide from beside Close to the middle.
        if (showsTimer) {
            TimerText(
                text = timeDisplay,
                color = timerColor,
                camera = showingCamera,
                modifier = Modifier
                    .align(BiasAlignment(timerBias, 0f))
                    .padding(start = timerInset)
            )
        }
    }
}

/** A reader's timer: on the camera's quiet surface over the camera, like the buttons beside it. */
@Composable
internal fun TimerText(text: String, color: Color, camera: Boolean, modifier: Modifier = Modifier) {
    Box(
        modifier = modifier
            .then(
                if (camera) {
                    Modifier
                        .height(HEADER_BUTTON_SIZE)
                        .cameraControlSurface(Capsule)
                        .padding(horizontal = 6.dp)
                } else {
                    Modifier
                }
            ),
        contentAlignment = Alignment.Center
    ) {
        Text(
            text = text,
            fontSize = 16.sp,
            fontWeight = FontWeight.Bold,
            fontFamily = FontFamily.Monospace,
            color = color,
            maxLines = 1
        )
    }
}

/** One of the round buttons at the top of a reader. */
@Composable
internal fun HeaderButton(
    icon: ImageVector,
    description: String,
    isDark: Boolean,
    modifier: Modifier = Modifier,
    isEnabled: Boolean = true,
    /** The icon's color, where it isn't the text's. */
    tint: Color? = null,
    /** Over the camera, on its quiet surface rather than glass. */
    camera: Boolean = false,
    onClick: () -> Unit
) {
    Box(
        modifier = modifier
            .size(HEADER_BUTTON_SIZE)
            .readerControlSurface(CircleShape, isDark, camera)
            .clickableWithoutRipple { if (isEnabled) onClick() }
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = tint ?: AppColors.textPrimary(isDark),
            modifier = Modifier.size(18.dp)
        )
    }
}

/**
 * Play and Pause while following the reader's voice, glowing to say so. They
 * start and stop listening: the script only moves as words are said.
 */
@Composable
internal fun VoicePlayButton(
    isListening: Boolean,
    isDark: Boolean,
    camera: Boolean = false,
    size: Dp = 64.dp,
    onClick: () -> Unit
) {
    val description = stringResource(if (isListening) R.string.pause else R.string.play)
    Box(
        modifier = Modifier
            .size(size)
            .aiGlow(isDark)
            .readerControlSurface(CircleShape, isDark, camera)
            .clickableWithoutRipple(onClick)
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = if (isListening) Icons.Filled.Pause else Icons.Filled.PlayArrow,
            contentDescription = null,
            tint = AppColors.purple(isDark),
            modifier = Modifier.size(size * 0.44f)
        )
    }
}

/**
 * What Follow Me AI is doing, or why it can't, on one line however long the
 * reason: it trails off rather than wrapping. `isWaiting` while it listens
 * with nothing read yet.
 */
@Composable
internal fun FollowVoiceStatus(
    status: VoiceFollower.Status,
    isWaiting: Boolean,
    isDark: Boolean,
    modifier: Modifier = Modifier,
    camera: Boolean = false,
    /** After the badge: a cross, where a tap turns it off. */
    trailing: (@Composable () -> Unit)? = null
) {
    val (text, icon) = when (status) {
        is VoiceFollower.Status.Unavailable -> status.reason to Icons.Filled.WarningAmber
        VoiceFollower.Status.Listening ->
            stringResource(if (isWaiting) R.string.voice_start_reading else R.string.voice_listening) to
                Icons.Filled.GraphicEq
        VoiceFollower.Status.Idle -> stringResource(R.string.voice_not_listening) to Icons.Filled.MicOff
    }
    // The waveform pulses while it listens.
    val pulse by rememberInfiniteTransition(label = "voicePulse").animateFloat(
        initialValue = 1f,
        targetValue = 0.35f,
        animationSpec = infiniteRepeatable(tween(700), RepeatMode.Reverse),
        label = "voicePulseAlpha"
    )
    Row(
        modifier = modifier
            .readerControlSurface(CircleShape, isDark, camera)
            .padding(horizontal = 14.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = AppColors.textPrimary(isDark),
            modifier = Modifier
                .size(16.dp)
                .alpha(if (status == VoiceFollower.Status.Listening) pulse else 1f)
        )
        Text(
            text = text,
            fontSize = 13.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.textPrimary(isDark),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false)
        )
        BetaBadge(isDark = isDark)
        trailing?.invoke()
    }
}

/** Opens the microphone's recorder in a reader, or closes it: red while it records. */
@Composable
internal fun MicButton(
    isOn: Boolean,
    isRecording: Boolean,
    isDark: Boolean,
    camera: Boolean,
    modifier: Modifier = Modifier,
    isEnabled: Boolean = true,
    onClick: () -> Unit
) {
    HeaderButton(
        icon = if (isOn) Icons.Filled.Mic else Icons.Outlined.Mic,
        description = stringResource(if (isOn) R.string.close_audio_recorder else R.string.record_audio),
        isDark = isDark,
        modifier = modifier,
        isEnabled = isEnabled,
        tint = if (isRecording) AppColors.red(isDark) else null,
        camera = camera,
        onClick = onClick
    )
}

/** Opens the camera behind a reader, or closes it. Not shown on a device without a camera. */
@Composable
internal fun CameraButton(
    isOn: Boolean,
    isDark: Boolean,
    modifier: Modifier = Modifier,
    isEnabled: Boolean = true,
    onClick: () -> Unit
) {
    val context = LocalContext.current
    val hasCamera = remember { context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY) }
    if (!hasCamera) return
    HeaderButton(
        icon = if (isOn) Icons.Filled.Videocam else Icons.Outlined.Videocam,
        description = stringResource(if (isOn) R.string.close_camera else R.string.record_video),
        isDark = isDark,
        modifier = modifier,
        isEnabled = isEnabled,
        camera = isOn,
        onClick = onClick
    )
}

/**
 * Jumps to the next `[anchor]` in the script, or back to the one before. The top
 * and the end of the script count as anchors. Faded while there's none that way,
 * and kept in its place, unseen, while the script has none.
 */
@Composable
private fun AnchorButton(
    forward: Boolean,
    isEnabled: Boolean,
    isShown: Boolean,
    isDark: Boolean,
    camera: Boolean,
    onClick: () -> Unit
) {
    Box(
        modifier = Modifier
            .size(HEADER_BUTTON_SIZE)
            .alpha(if (!isShown) 0f else if (isEnabled) 1f else 0.4f)
            .readerControlSurface(CircleShape, isDark, camera)
            .clickableWithoutRipple { if (isEnabled && isShown) onClick() },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = if (forward) Icons.Outlined.SkipNext else Icons.Outlined.SkipPrevious,
            contentDescription = stringResource(if (forward) R.string.next_anchor else R.string.previous_anchor),
            tint = AppColors.textPrimary(isDark),
            modifier = Modifier.size(22.dp)
        )
    }
}

/**
 * A pointer in the margin beside the line being read, with a faint rule across
 * the script. Only the pointer takes touches, so the script under the rule still
 * scrolls by hand.
 */
@Composable
private fun ReadingGuide(
    /** Where the pointer's tip sits, in pixels from the top. */
    y: Float,
    /** How far the script sits in from each side, in pixels. */
    margin: Float,
    isDark: Boolean,
    /** How far the pointer has been dragged since the last call, in pixels down the script. */
    onDrag: (Float) -> Unit,
    onDragEnd: () -> Unit,
    /** Moves the guide by this many lines, for TalkBack. */
    onStep: (Int) -> Unit,
    /** Turns TalkBack's up and down around to match the screen. */
    isFlippedVertically: Boolean,
    modifier: Modifier = Modifier
) {
    val density = LocalDensity.current
    val touchSize = 44.dp
    val touchPx = with(density) { touchSize.toPx() }
    val ruleColor = AppColors.textPrimary(isDark).copy(alpha = 0.15f)
    val pointerColor = AppColors.green(isDark)
    val label = stringResource(R.string.reading_guide)
    val moveUp = stringResource(R.string.move_up)
    val moveDown = stringResource(R.string.move_down)
    val up = if (isFlippedVertically) 1 else -1

    val marginDp = with(density) { margin.toDp() }

    Box(modifier = modifier) {
        // Across the script's column, a little past its start. Out to the edge
        // with the narrowest margin.
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = marginDp - 4.dp, end = marginDp - 24.dp)
                .height(1.dp)
                .offset { IntOffset(0, (y - 0.5f).roundToInt()) }
                .background(ruleColor)
        )

        // In the 24 dp just before the script, with the touch area running off
        // the edge of the screen at the narrowest margin. Dragged in the
        // guide's own coordinates, which flip with it, so a drag always
        // follows the finger.
        Box(
            modifier = Modifier
                .offset { IntOffset((margin - 12.dp.toPx() - touchPx / 2).roundToInt(), (y - touchPx / 2).roundToInt()) }
                .size(touchSize)
                .pointerInput(Unit) {
                    detectVerticalDragGestures(
                        onDragEnd = onDragEnd,
                        onDragCancel = onDragEnd
                    ) { change, amount ->
                        change.consume()
                        onDrag(amount)
                    }
                }
                .semantics {
                    contentDescription = label
                    customActions = listOf(
                        CustomAccessibilityAction(moveUp) { onStep(up); true },
                        CustomAccessibilityAction(moveDown) { onStep(-up); true }
                    )
                },
            contentAlignment = Alignment.Center
        ) {
            Canvas(modifier = Modifier.size(width = 11.dp, height = 13.dp)) {
                val path = Path().apply {
                    moveTo(0f, 0f)
                    lineTo(size.width, size.height / 2)
                    lineTo(0f, size.height)
                    close()
                }
                drawPath(path, pointerColor)
            }
        }
    }
}

/**
 * A faint rule down the start edge of the script, with a pointer at its top in
 * the top fade, like a margin marker on a ruler. Dragging the pointer sets both
 * margins at once. Only the pointer takes touches, so the script beside the
 * rule still scrolls by hand.
 */
@Composable
private fun MarginLine(
    /** Where the rule sits, in pixels from the edge. */
    x: Float,
    /** Where the rule stops, clear of the controls at the bottom, in pixels from the top. */
    bottom: Float,
    /** How tall the strip at the top the pointer sits in is, in pixels. */
    handleHeight: Float,
    isDark: Boolean,
    /** How far the pointer has been dragged since the last call, in pixels: positive widens. */
    onDrag: (Float) -> Unit,
    onDragEnd: () -> Unit,
    /** Moves the margins by this many pixels, for TalkBack. */
    onStep: (Float) -> Unit,
    modifier: Modifier = Modifier
) {
    val density = LocalDensity.current
    // Laid out from the right in a right-to-left language, where a drag left widens.
    val isRtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    val touchWidth = 44.dp
    val touchPx = with(density) { touchWidth.toPx() }
    val ruleColor = AppColors.textPrimary(isDark).copy(alpha = 0.15f)
    val pointerColor = AppColors.green(isDark)
    val label = stringResource(R.string.margins)
    val points = with(density) { x.toDp().value.roundToInt() }
    val value = pluralStringResource(R.plurals.margin_points, points, points)
    val widen = stringResource(R.string.widen_margins)
    val narrow = stringResource(R.string.narrow_margins)
    val drag by rememberUpdatedState(onDrag)
    val dragEnd by rememberUpdatedState(onDragEnd)
    // How far one TalkBack step moves the margins.
    val stepPx = with(density) { 8.dp.toPx() }

    Box(modifier = modifier) {
        Box(
            modifier = Modifier
                .offset { IntOffset((x - 0.5f).roundToInt(), (handleHeight / 2).roundToInt()) }
                .size(width = 1.dp, height = with(density) { (bottom - handleHeight / 2).coerceAtLeast(0f).toDp() })
                .background(ruleColor)
        )

        // The touch area runs a little below the strip; where it meets the
        // reading guide's, the guide is on top.
        Box(
            modifier = Modifier
                .offset { IntOffset((x - touchPx / 2).roundToInt(), 0) }
                .size(width = touchWidth, height = with(density) { handleHeight.toDp() } + 8.dp)
                .pointerInput(isRtl) {
                    detectHorizontalDragGestures(
                        onDragEnd = { dragEnd() },
                        onDragCancel = { dragEnd() }
                    ) { change, amount ->
                        change.consume()
                        drag(if (isRtl) -amount else amount)
                    }
                }
                .semantics {
                    contentDescription = label
                    stateDescription = value
                    customActions = listOf(
                        CustomAccessibilityAction(widen) { onStep(stepPx); true },
                        CustomAccessibilityAction(narrow) { onStep(-stepPx); true }
                    )
                },
            contentAlignment = Alignment.TopCenter
        ) {
            Canvas(
                modifier = Modifier
                    .padding(top = with(density) { (handleHeight / 2).toDp() } - 5.5.dp)
                    .size(width = 13.dp, height = 11.dp)
            ) {
                val path = Path().apply {
                    moveTo(0f, 0f)
                    lineTo(size.width, 0f)
                    lineTo(size.width / 2, size.height)
                    close()
                }
                drawPath(path, pointerColor)
            }
        }
    }
}

/** The floating window's narrowest margin, which the reader's narrowest maps to. */
private val OVERLAY_MINIMUM_MARGIN = 12.dp

/**
 * The overlay form of the same screen: the timer above the script, and nothing
 * else. The window is small, so everything in it is smaller.
 *
 * The script scrolls as a fraction of its own total scroll range over the
 * duration the full screen measured. The overlay wraps the same text into more
 * lines than the full screen does; covering its own content over the same
 * duration is what keeps the two on the same word.
 */
@Composable
private fun TeleprompterOverlay(
    /** The script set for the window, given how wide and tall its images can be. */
    script: (imageWidth: TextUnit, maxImageHeight: TextUnit) -> ScriptText,
    scriptTime: () -> Double,
    scriptDuration: () -> Double,
    timeDisplay: String,
    timerColor: Color,
    /** The timer is drawn above the script. Off, the script has the whole window. */
    showsTimer: Boolean,
    isCountingDown: Boolean,
    timerFontSize: Float,
    isMirrored: Boolean,
    isFlippedVertically: Boolean,
    /** Clockwise quarter turns the page is drawn at, to stay upright to the reader. */
    quarterTurns: Int,
    /**
     * Where the reader's voice is in the script, while Follow Me AI is on. The
     * line it's on is read from the top of the window, rather than the clock
     * saying how far down the script to be.
     */
    voiceCharacter: () -> Int?,
    /**
     * How far the reader's margin is set in past its narrowest, as a share of
     * its width. The script here is set in as far again past this window's
     * narrowest, and like the reader's, keeps at least 40% of the width.
     */
    marginShare: Float,
    isDark: Boolean
) {
    val density = LocalDensity.current
    var viewportHeightPx by remember { mutableFloatStateOf(0f) }
    var viewportWidthPx by remember { mutableFloatStateOf(0f) }
    val marginPx = with(density) {
        minOf(OVERLAY_MINIMUM_MARGIN.toPx() + marginShare * viewportWidthPx, viewportWidthPx * 0.3f)
    }
    val imageWidth = with(density) { (viewportWidthPx - 2 * marginPx).coerceAtLeast(1f).toSp() }
    val maxImageHeight = with(density) { (viewportHeightPx * 0.5f).coerceAtLeast(1f).toSp() }
    val built = remember(script, imageWidth, maxImageHeight) { script(imageWidth, maxImageHeight) }
    /** How far the script scrolls: the last line's own position in the text. */
    var scrollRangePx by remember { mutableFloatStateOf(0f) }
    var scrollPx by remember { mutableFloatStateOf(0f) }
    val overlayLayout = remember { ScriptLayoutHolder() }
    val edgeFadePx = with(density) { OVERLAY_EDGE_FADE.toPx() }

    LaunchedEffect(Unit) {
        var lastFrame = 0L
        while (true) {
            withFrameNanos { now ->
                val delta = if (lastFrame == 0L) 0.0 else (now - lastFrame) / 1_000_000_000.0
                lastFrame = now

                // A resize keeps the reader at the same fraction of the script,
                // because the fraction is all the overlay ever tracks.
                val duration = scriptDuration()
                val fraction = if (duration > 0) {
                    (scriptTime() / duration).coerceIn(0.0, 1.0).toFloat()
                } else {
                    0f
                }
                val character = voiceCharacter()
                val layout = overlayLayout.layout
                val target = if (character != null && layout != null) {
                    // The voice's line at the top, just clear of the fade.
                    val line = layout.getLineForOffset(character.coerceIn(0, layout.layoutInput.text.length))
                    val readingLinePx = viewportHeightPx * READING_LINE_FRACTION
                    (layout.getLineTop(line) - (readingLinePx - edgeFadePx)).coerceIn(0f, scrollRangePx)
                } else {
                    fraction * scrollRangePx
                }

                val distance = target - scrollPx
                if (abs(distance) > 0.05f) {
                    scrollPx += (distance * (1 - exp(-delta / EASE_TIME_CONSTANT))).toFloat()
                } else {
                    scrollPx = target
                }
            }
        }
    }

    val timer: @Composable () -> Unit = {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 6.dp),
            contentAlignment = Alignment.Center
        ) {
            Box(
                modifier = Modifier
                    .widthIn(min = 50.dp)
                    .background(
                        AppColors.background(isDark).copy(alpha = 0.8f),
                        RoundedCornerShape(6.dp)
                    ),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    text = timeDisplay,
                    fontSize = timerFontSize.sp,
                    fontWeight = FontWeight.Bold,
                    fontFamily = FontFamily.Monospace,
                    color = timerColor,
                    textAlign = TextAlign.Center
                )
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(AppColors.background(isDark))
            .quarterTurned(quarterTurns)
    ) {
    Column(modifier = Modifier.fillMaxSize()) {
        if (showsTimer) timer()

        Box(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 8.dp)
                .clipToBounds()
                .onSizeChanged {
                    viewportHeightPx = it.height.toFloat()
                    viewportWidthPx = it.width.toFloat()
                }
                .scriptEdgeFade(isDark = isDark, top = OVERLAY_EDGE_FADE, bottom = OVERLAY_EDGE_FADE)
                // Upside down about the window, inside the fades.
                .graphicsLayer { scaleY = if (isFlippedVertically) -1f else 1f }
        ) {
            // The reading line sits where it does on the full screen, and the
            // script is inset from the top by exactly that — so the first line
            // starts on the reading line rather than at the top of the window.
            val topPadding = with(density) { (viewportHeightPx * READING_LINE_FRACTION).toDp() }
            val bottomPadding =
                with(density) { (viewportHeightPx * (1 - READING_LINE_FRACTION)).toDp() }

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .wrapContentHeight(align = Alignment.Top, unbounded = true)
                    .graphicsLayer { translationY = -scrollPx }
                    .padding(horizontal = with(density) { marginPx.toDp() })
            ) {
                Spacer(modifier = Modifier.height(topPadding))

                Text(
                    text = built.text,
                    inlineContent = built.inlineContent,
                    modifier = Modifier
                        .fillMaxWidth()
                        .graphicsLayer { scaleX = if (isMirrored) -1f else 1f },
                    onTextLayout = { layout ->
                        overlayLayout.layout = layout
                        val lines = layout.lineCount
                        scrollRangePx = if (lines > 1) layout.getLineTop(lines - 1) else 0f
                    }
                )

                Spacer(modifier = Modifier.height(bottomPadding))
            }
        }
    }
        // There's no Play button in here to count down on, so the countdown
        // shows even with the timer turned off, over the script's top fade.
        if (!showsTimer && isCountingDown) timer()
    }
}

/**
 * Lays the content out at the window's size turned `turns` clockwise quarter
 * turns, and draws it turned that far: a page turned a quarter in a 9:16
 * window is laid out 16:9 and reads upright with the phone held sideways.
 */
private fun Modifier.quarterTurned(turns: Int): Modifier {
    val quarters = Math.floorMod(turns, 4)
    if (quarters == 0) return this
    val swaps = quarters % 2 == 1
    return layout { measurable, constraints ->
        val placeable = measurable.measure(
            if (swaps) {
                Constraints(
                    minWidth = constraints.minHeight,
                    maxWidth = constraints.maxHeight,
                    minHeight = constraints.minWidth,
                    maxHeight = constraints.maxWidth
                )
            } else {
                constraints
            }
        )
        val width = if (swaps) placeable.height else placeable.width
        val height = if (swaps) placeable.width else placeable.height
        layout(width, height) {
            placeable.placeWithLayer((width - placeable.width) / 2, (height - placeable.height) / 2) {
                rotationZ = 90f * quarters
            }
        }
    }
}

/**
 * The last layout of a script, kept where reading positions can count in it
 * without the layout being state that recomposes the reader.
 */
private class ScriptLayoutHolder {
    var layout: TextLayoutResult? = null
}

/** The script set for reading, with its images. */
private class ScriptText(
    val text: AnnotatedString,
    val inlineContent: Map<String, InlineTextContent>,
    /** Where each image sits in the text, and the reading lines it takes. */
    val imageLines: Map<Int, Int>,
    /** Where each `[anchor]` points in the text, in order. */
    val anchors: List<Int>
) {
    /**
     * The scroll offset that puts each reading line on the reading line. A
     * line of text is one. A line with an image is as many as the image takes,
     * spread evenly down it, so the image scrolls past at the pace of the
     * words around it rather than in the time of one line.
     */
    fun readingLineOffsets(layout: TextLayoutResult): FloatArray {
        val offsets = ArrayList<Float>(layout.lineCount)
        for (line in 0 until layout.lineCount) {
            val top = layout.getLineTop(line)
            val count = imageLines[layout.getLineStart(line)] ?: 1
            val height = layout.getLineBottom(line) - top
            for (step in 0 until count) offsets.add(top + height * step / count)
        }
        return offsets.toFloatArray()
    }

    /** The reading line `character` is on, counted as `readingLineOffsets` counts them. */
    fun readingLine(layout: TextLayoutResult, character: Int): Int {
        val line = layout.getLineForOffset(character.coerceIn(0, layout.layoutInput.text.length))
        var count = 0
        for (earlier in 0 until line) count += imageLines[layout.getLineStart(earlier)] ?: 1
        return count
    }

    /** The first character on a reading line, counted as `readingLineOffsets` counts them. */
    fun character(layout: TextLayoutResult, readingLine: Int): Int {
        var count = 0
        for (line in 0 until layout.lineCount) {
            count += imageLines[layout.getLineStart(line)] ?: 1
            if (readingLine < count) return layout.getLineStart(line)
        }
        return layout.layoutInput.text.length
    }

    /** The reading line each anchor is on, counted as `readingLineOffsets` counts them. */
    fun anchorLines(layout: TextLayoutResult): List<Double> {
        if (anchors.isEmpty()) return emptyList()
        // The first reading line of each laid-out line.
        val firstReadingLine = IntArray(layout.lineCount)
        var count = 0
        for (line in 0 until layout.lineCount) {
            firstReadingLine[line] = count
            count += imageLines[layout.getLineStart(line)] ?: 1
        }
        return anchors
            .filter { it < layout.layoutInput.text.length }
            .map { firstReadingLine[layout.getLineForOffset(it)].toDouble() }
    }
}

/**
 * The script as one continuous block at one brightness — position on screen is
 * what says where the reader is, so nothing highlights. Lines are set as
 * `alignment` says; images are centered on
 * lines of their own, `imageWidth` wide and no taller than `maxImageHeight`.
 */
private fun buildScript(
    content: TeleprompterContent,
    cueColor: CueColor,
    fontSize: Float,
    alignment: TeleprompterTextAlignment,
    isDark: Boolean,
    imageWidth: TextUnit = (fontSize * 10).sp,
    maxImageHeight: TextUnit = (fontSize * 10).sp
): ScriptText {
    val textStyle = SpanStyle(
        fontSize = fontSize.sp,
        fontWeight = FontWeight.Medium,
        color = AppColors.textPrimary(isDark)
    )
    val cueStyle = SpanStyle(
        fontSize = (fontSize * 0.72f).sp,
        fontWeight = FontWeight.SemiBold,
        fontFamily = CueFontFamily,
        color = cueColor.color(isDark)
    )
    // Chinese, Japanese and Korean lines get at least the room their glyphs need.
    val lineHeight = if (content.fullText.hasWideScript) {
        maxOf(fontSize * LINE_HEIGHT_RATIO, WideScript.lineHeight(fontSize))
    } else {
        fontSize * LINE_HEIGHT_RATIO
    }
    val bodyParagraph = ParagraphStyle(
        textAlign = when (alignment) {
            // Left follows the script's language, as the teleprompter always has.
            TeleprompterTextAlignment.LEFT -> TextAlign.Start
            TeleprompterTextAlignment.CENTER -> TextAlign.Center
            TeleprompterTextAlignment.RIGHT -> TextAlign.Right
        },
        lineHeight = lineHeight.sp
    )
    // The gap between paragraphs, as its own short line — the nearest Compose has
    // to the paragraph spacing the iOS layout applies.
    val gapParagraph = ParagraphStyle(lineHeight = (fontSize * 0.45f).sp)
    val imageParagraph = ParagraphStyle(textAlign = TextAlign.Center)

    val inlineContent = mutableMapOf<String, InlineTextContent>()
    val imageLines = mutableMapOf<Int, Int>()
    // An anchor takes no room. It marks whatever is written after it.
    val anchors = mutableListOf<Int>()
    var isAnchorPending = false

    val text = buildAnnotatedString {
        // Lines of text share a paragraph; an image is a paragraph of its own,
        // set apart by where its style starts and ends rather than by a break.
        var body: Int? = null
        var owesBreak = false

        fun openBody() {
            if (body == null) {
                body = pushStyle(bodyParagraph)
                owesBreak = false
            }
        }

        fun closeBody() {
            body?.let { pop(it) }
            body = null
        }

        content.fullText.split("\n\n").forEachIndexed { paragraphIndex, paragraph ->
            if (paragraphIndex > 0) {
                closeBody()
                withStyle(gapParagraph) { append("\n") }
            }

            for (line in paragraph.split("\n")) {
                if (line.isEmpty()) {
                    openBody()
                    if (owesBreak) append("\n")
                    owesBreak = true
                    continue
                }

                fun markAnchor() {
                    if (!isAnchorPending) return
                    isAnchorPending = false
                    if (anchors.lastOrNull() != length) anchors.add(length)
                }

                var lineStarted = false
                for (segment in TeleprompterParser.segments(line)) {
                    if (segment is CueSegment.Anchor) {
                        isAnchorPending = true
                        continue
                    }
                    if (segment is CueSegment.Image) {
                        closeBody()
                        markAnchor()
                        val id = "image:${inlineContent.size}"
                        val aspect = ScriptImages.aspectRatio(segment.name)
                        val height = minOf(imageWidth.value * aspect, maxImageHeight.value)
                        inlineContent[id] = InlineTextContent(
                            Placeholder(imageWidth, height.sp, PlaceholderVerticalAlign.Center)
                        ) {
                            ScriptImage(name = segment.name, modifier = Modifier.fillMaxSize())
                        }
                        imageLines[length] = ScriptImages.readingLines(segment.name)
                        withStyle(imageParagraph) { appendInlineContent(id, "\uFFFC") }
                        lineStarted = false
                        continue
                    }

                    openBody()
                    if (!lineStarted) {
                        if (owesBreak) append("\n")
                        lineStarted = true
                    } else {
                        withStyle(textStyle) { append(" ") }
                    }
                    owesBreak = true
                    markAnchor()

                    when (segment) {
                        is CueSegment.Cue -> withStyle(cueStyle) { append(segment.text) }
                        is CueSegment.Text -> withStyle(textStyle) {
                            for (run in RichText.styled(segment.text).runs) {
                                withStyle(run.style.spanStyle()) { append(run.text) }
                            }
                        }
                        is CueSegment.Image, CueSegment.Anchor -> Unit
                    }
                }
            }
        }
        closeBody()
    }

    return ScriptText(text, inlineContent, imageLines, anchors)
}

/**
 * An image placed in a script, fit to the room it's given with its corners
 * rounded. One that isn't in the store is drawn as an empty frame.
 */
@Composable
internal fun ScriptImage(name: String, modifier: Modifier = Modifier, cornerRadius: Dp = 14.dp) {
    val bitmap = remember(name) { ScriptImages.bitmap(name) }
    val shape = RoundedCornerShape(cornerRadius)
    val description = stringResource(R.string.image)
    Box(modifier = modifier, contentAlignment = Alignment.Center) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = description,
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .aspectRatio(bitmap.width.toFloat() / bitmap.height.coerceAtLeast(1))
                    .clip(shape)
            )
        } else {
            Box(
                modifier = Modifier
                    .aspectRatio(4f / 3f)
                    .clip(shape)
                    .background(Color.Gray.copy(alpha = 0.2f))
                    .semantics { contentDescription = description },
                contentAlignment = Alignment.Center
            ) {
                Icon(imageVector = Icons.Filled.Image, contentDescription = null, tint = Color.Gray)
            }
        }
    }
}
