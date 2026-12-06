package com.thisisnsh.cuecard.android.views

import android.app.Activity
import android.view.KeyEvent
import android.view.WindowManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.view.PreviewView
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cameraswitch
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.cameraControlSurface
import com.thisisnsh.cuecard.android.services.CameraRecorder
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale
import kotlin.math.roundToInt

/** What the camera's own record, pause and stop buttons were tapped for. */
enum class CameraControl { RECORD, PAUSE, STOP }

private const val CAMERA_SCREEN = "camera"

/** The width of the camera's column of buttons, which a reader keeps its words clear of. */
val CAMERA_RAIL_LANE = 64.dp

/**
 * The camera filling the screen under a reader's words, while it's on, and
 * everything around it: its buttons, its settings and the script's takes.
 * The reader is never replaced, so its place and controls survive turning
 * the camera on and off.
 *
 * A reader draws the picture with `CameraBackground`, under everything else,
 * hands its touches over with `cameraGestures`, and lays `CameraControls`
 * over the area below its header. `CameraSheets` goes over the whole reader.
 */
@Stable
class CameraSession internal constructor(
    val recorder: CameraRecorder,
    val scriptId: String?
) {
    /** Where the reader last focused, and what it did, for the square. */
    data class Mark(val id: Long, val point: Offset, val focus: CameraRecorder.Focus)

    /** The camera's settings are open, over the live picture. */
    var showingSettings by mutableStateOf(false)
    /** The script's takes are open: the camera rests meanwhile, so a take plays without it listening. */
    var showingTakes by mutableStateOf(false)
    var mark by mutableStateOf<Mark?>(null)
        private set

    /** Where the picture is on screen, to find the camera's point under a touch. */
    internal var previewOrigin = Offset.Zero
    /** The zoom when a pinch began. */
    private var pinchStart: Double? = null

    /** Focuses at `point`, on screen; `locks` holds focus and brightness there. */
    fun focus(point: Offset, locks: Boolean) {
        val local = point - previewOrigin
        val focus = recorder.focus(local.x, local.y, locks) ?: return
        AnalyticsEvents.logButtonClick(if (locks) "camera_focus_lock" else "camera_focus", CAMERA_SCREEN)
        mark = Mark(System.nanoTime(), point, focus)
    }

    /** Follows a pinch: `scale` is how far it has spread since it began. */
    fun zoom(scale: Float, ended: Boolean) {
        val start = pinchStart ?: recorder.zoom
        pinchStart = if (ended) null else start
        recorder.zoomTo(start * scale)
        if (ended) AnalyticsEvents.logButtonClick("camera_pinch_zoom", CAMERA_SCREEN)
    }

    internal fun clear(mark: Mark) {
        if (this.mark == mark) this.mark = null
    }

    internal fun resetFocus() {
        mark = null
        recorder.resetFocus()
    }
}

/**
 * Opens the camera while `isPresented`, asking for the camera and microphone
 * first, and closes it otherwise. It rests while the script's takes are open.
 * The screen stays on while it's up. Null while the camera is off.
 */
@Composable
fun rememberCameraSession(isPresented: Boolean, scriptId: String?): CameraSession? {
    val context = LocalContext.current
    val view = LocalView.current
    val owner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()
    val session = remember { CameraSession(CameraRecorder(context), scriptId) }
    val recorder = session.recorder
    val isOn = isPresented && !session.showingTakes

    val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (isPresented && !session.showingTakes) scope.launch { recorder.prepare(owner, scriptId) }
    }

    LaunchedEffect(isOn) {
        if (isOn) {
            if (recorder.hasPermissions) {
                recorder.prepare(owner, scriptId)
            } else {
                permissions.launch(CameraRecorder.permissions)
            }
        } else {
            recorder.suspend()
        }
    }

    LaunchedEffect(isPresented) {
        if (!isPresented) {
            session.showingTakes = false
            session.showingSettings = false
        }
    }

    DisposableEffect(isPresented) {
        val window = (view.context as? Activity)?.window
        if (isPresented) window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose {
            if (isPresented) window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    DisposableEffect(Unit) {
        onDispose { recorder.suspend() }
    }

    return if (isPresented) session else null
}

/**
 * The camera filling the screen, for a reader to draw under everything else.
 * The whole of what's recorded shows, as in a camera app, with dark space
 * where the screen's shape differs from the video's. A scrim keeps white type
 * legible over it, and `visibility` dims it toward black; neither is in the
 * take.
 */
@Composable
fun CameraBackground(session: CameraSession, visibility: Float, modifier: Modifier = Modifier) {
    val recorder = session.recorder
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(Color.Black)
            .onGloballyPositioned { session.previewOrigin = it.positionInRoot() }
    ) {
        AndroidView(
            factory = { context ->
                PreviewView(context).apply {
                    // A texture, so the reader's words and the scrim draw over it.
                    implementationMode = PreviewView.ImplementationMode.COMPATIBLE
                    scaleType = PreviewView.ScaleType.FIT_CENTER
                    recorder.attach(this)
                }
            },
            onRelease = { recorder.detach(it) },
            modifier = Modifier.fillMaxSize()
        )
        // One continuous scrim keeps white type legible without a halo around
        // each glyph. It darkens only the preview, not the take.
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.verticalGradient(
                        0f to Color.Black.copy(alpha = 0.64f),
                        0.25f to Color.Black.copy(alpha = 0.46f),
                        0.65f to Color.Black.copy(alpha = 0.46f),
                        1f to Color.Black.copy(alpha = 0.72f)
                    )
                )
                .background(Color.Black.copy(alpha = 1 - visibility.coerceIn(0f, 1f)))
        )
    }
}

/**
 * While the camera fills the screen, a tap here focuses it, touch and hold
 * locks focus and brightness, and a pinch zooms. Otherwise a tap does
 * `onTap`. Buttons inside keep their own taps, and one finger still scrolls
 * or swipes what's under it.
 */
fun Modifier.cameraGestures(session: CameraSession?, onTap: () -> Unit = {}): Modifier = composed {
    var origin by remember { mutableStateOf(Offset.Zero) }
    val isOn = session != null
    this
        .onGloballyPositioned { origin = it.positionInRoot() }
        .pointerInput(isOn) {
            if (!isOn) return@pointerInput
            // Two fingers zoom rather than scroll: they're taken before the
            // script or the deck sees them.
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                var scale = 1f
                var pinching = false
                do {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    if (event.changes.count { it.pressed } >= 2) {
                        scale *= event.calculateZoom()
                        pinching = true
                        session?.zoom(scale, ended = false)
                        event.changes.forEach { it.consume() }
                    }
                } while (event.changes.any { it.pressed })
                if (pinching) session?.zoom(scale, ended = true)
            }
        }
        .pointerInput(isOn) {
            detectTapGestures(
                onTap = { point -> session?.focus(origin + point, locks = false) ?: onTap() },
                onLongPress = if (isOn) {
                    { point -> session?.focus(origin + point, locks = true) }
                } else {
                    null
                }
            )
        }
}

/**
 * The camera's controls, over the reader's area below its header: its
 * buttons in a column at the side, the recording time and any note centered
 * at the bottom, `footer` above the bottom of the area, and a square where
 * the reader last focused. The reader takes every other touch.
 */
@Composable
fun BoxScope.CameraControls(
    session: CameraSession,
    footer: Dp,
    onControl: (CameraControl) -> Unit
) {
    val recorder = session.recorder
    var origin by remember { mutableStateOf(Offset.Zero) }
    val buttons = CameraButtons(recorder, onControl)
    var areaHeight by remember { mutableIntStateOf(0) }

    // Focus starts over with each camera, and each time it's turned on.
    DisposableEffect(Unit) {
        session.resetFocus()
        onDispose { session.resetFocus() }
    }
    LaunchedEffect(recorder.lensFacing, recorder.activeSettings) { session.clear(session.mark ?: return@LaunchedEffect) }

    // A square fades once it has shown where; a lock stays.
    val mark = session.mark
    LaunchedEffect(mark?.id) {
        if (mark == null || mark.focus == CameraRecorder.Focus.LOCKED) return@LaunchedEffect
        delay(1_500)
        session.clear(mark)
    }

    // The volume buttons and a headset's button start and stop a take, as in
    // a camera app. Not with Settings or Takes up, where a press would act
    // out of sight.
    val capturing = recorder.isReady && !session.showingSettings && !session.showingTakes
    DisposableEffect(capturing, buttons) {
        if (capturing) CaptureButtons.onPress = buttons::pressedCaptureButton
        onDispose { if (CaptureButtons.onPress != null) CaptureButtons.onPress = null }
    }

    Box(
        modifier = Modifier
            .matchParentSize()
            .onGloballyPositioned {
                origin = it.positionInRoot()
                areaHeight = it.size.height
            }
    ) {
        AnimatedVisibility(
            visible = mark != null,
            enter = fadeIn(tween(150)),
            exit = fadeOut(tween(300))
        ) {
            val shown = rememberLast(mark) ?: return@AnimatedVisibility
            FocusSquare(key = shown.id, center = shown.point - origin)
        }

        // Any note, what a touch held, and the recording time, centered at
        // the bottom. They never take touches.
        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(start = 12.dp, end = 12.dp, bottom = footer + 20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            AnimatedVisibility(visible = recorder.message != null, enter = fadeIn(), exit = fadeOut()) {
                val message = rememberLast(recorder.message) ?: return@AnimatedVisibility
                CameraMessage(message)
            }
            AnimatedVisibility(
                visible = mark?.focus == CameraRecorder.Focus.LOCKED,
                enter = fadeIn(),
                exit = fadeOut()
            ) {
                Text(
                    text = stringResource(R.string.focus_locked),
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    color = Color.Black,
                    modifier = Modifier
                        .clip(Capsule)
                        .background(Color(0xFFFFD60A))
                        .padding(horizontal = 8.dp, vertical = 3.dp)
                )
            }
            AnimatedVisibility(visible = recorder.isRecording, enter = fadeIn(), exit = fadeOut()) {
                buttons.Duration()
            }
        }

        // Not recording: settings and flip above record, zoom and takes below.
        // Recording, only what works then: pause above and zoom below. Zoom is
        // there only for a camera that has stops, and the rest close up around
        // it. Closer together when the device lies on its side, to fit.
        val compact = with(LocalDensity.current) { areaHeight.toDp() } < 420.dp
        Column(
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .padding(end = 8.dp)
                .cameraControlSurface(Capsule)
                .padding(vertical = 10.dp, horizontal = 6.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(if (compact) 2.dp else 8.dp)
        ) {
            if (recorder.isRecording) {
                buttons.Pause()
            } else {
                RailButton(
                    icon = Icons.Filled.Settings,
                    description = stringResource(R.string.camera_settings)
                ) {
                    AnalyticsEvents.logButtonClick("camera_settings", CAMERA_SCREEN)
                    session.showingSettings = true
                }
                buttons.Flip()
            }
            buttons.RecordOrStop()
            if (recorder.isReady && recorder.zoomSteps.size > 1) buttons.Zoom()
            if (!recorder.isRecording) {
                RailButton(
                    icon = Icons.Filled.VideoLibrary,
                    description = stringResource(R.string.takes),
                    enabled = session.scriptId != null
                ) {
                    AnalyticsEvents.logButtonClick("camera_takes", CAMERA_SCREEN)
                    session.showingTakes = true
                }
            }
        }
    }
}

/**
 * The camera's settings, in a sheet over the live picture, and the script's
 * takes over the whole reader, for a reader to lay over everything else.
 */
@Composable
fun CameraSheets(session: CameraSession?) {
    session ?: return
    // Dark like the reader over the camera.
    CompositionLocalProvider(LocalIsDarkTheme provides true) {
        if (session.showingSettings) {
            CameraSettingsSheet(
                recorder = session.recorder,
                onDismiss = { session.showingSettings = false }
            )
        }
        AnimatedVisibility(visible = session.showingTakes, enter = fadeIn(), exit = fadeOut()) {
            val scriptId = remember { session.scriptId }
            if (scriptId != null) ScriptTakes(scriptId = scriptId) { session.showingTakes = false }
        }
    }
}

/**
 * Starts and stops a take when a volume button is pressed, or the button on a
 * headset, as a camera app does. While nothing's set, those buttons do what
 * they usually do. The activity hands it every key first.
 */
object CaptureButtons {
    var onPress: (() -> Unit)? = null

    private val keys = setOf(
        KeyEvent.KEYCODE_VOLUME_UP,
        KeyEvent.KEYCODE_VOLUME_DOWN,
        KeyEvent.KEYCODE_CAMERA,
        KeyEvent.KEYCODE_HEADSETHOOK,
        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE
    )

    /** Whether `event` was taken to start or stop a take. */
    fun handle(event: KeyEvent): Boolean {
        val press = onPress ?: return false
        if (event.keyCode !in keys) return false
        // The press acts once; its release and repeats are only kept from
        // changing the volume.
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) press()
        return true
    }
}

/** `value`, or while it's null, what it last was: for content fading out after it's gone. */
@Composable
internal fun <T : Any> rememberLast(value: T?): T? {
    val last = remember { mutableStateOf(value) }
    if (value != null) last.value = value
    return last.value
}

/** Where the camera focused, as in a camera app. */
@Composable
private fun FocusSquare(key: Long, center: Offset) {
    val density = LocalDensity.current
    val size = 76.dp
    val scale = remember(key) { Animatable(1.35f) }
    LaunchedEffect(key) { scale.animateTo(1f, spring(dampingRatio = 0.7f, stiffness = 400f)) }
    val half = with(density) { size.toPx() / 2 }
    Box(
        modifier = Modifier
            .offset { IntOffset((center.x - half).roundToInt(), (center.y - half).roundToInt()) }
            .size(size)
            .graphicsLayer {
                scaleX = scale.value
                scaleY = scale.value
            }
            .border(1.5.dp, Color(0xFFFFD60A))
    )
}

@Composable
private fun CameraMessage(message: String) {
    Text(
        text = message,
        fontSize = 11.sp,
        color = Color.White,
        textAlign = TextAlign.Center,
        maxLines = 4,
        modifier = Modifier
            .widthIn(max = 320.dp)
            .cameraControlSurface(RoundedCornerShape(12.dp))
            .padding(horizontal = 10.dp, vertical = 6.dp)
    )
}

/** One of the camera's buttons: the rail supplies the surface, and each glyph keeps a full tap target. */
@Composable
private fun RailButton(
    icon: ImageVector,
    description: String,
    enabled: Boolean = true,
    onClick: () -> Unit
) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .alpha(if (enabled) 1f else 0.4f)
            .clip(CircleShape)
            .clickableWithoutRipple { if (enabled) onClick() }
            .semantics {
                contentDescription = description
                if (!enabled) disabled()
            },
        contentAlignment = Alignment.Center
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = Color.White, modifier = Modifier.size(22.dp))
    }
}

/** The camera's buttons, built afresh by composables that read the recorder. */
@Stable
private class CameraButtons(
    private val recorder: CameraRecorder,
    private val onControl: (CameraControl) -> Unit
) {
    override fun equals(other: Any?): Boolean =
        other is CameraButtons && other.recorder === recorder && other.onControl === onControl

    override fun hashCode(): Int = recorder.hashCode()

    @Composable
    fun Flip() {
        RailButton(
            icon = Icons.Filled.Cameraswitch,
            description = stringResource(R.string.flip_camera),
            enabled = recorder.isReady && !recorder.isBusy && !recorder.isRecording
        ) {
            AnalyticsEvents.logButtonClick("camera_flip", CAMERA_SCREEN)
            recorder.switchCamera()
        }
    }

    /** A familiar red shutter that becomes a stop square during a take. */
    @Composable
    fun RecordOrStop() {
        val diameter = 52.dp
        val enabled = !recorder.isBusy && (recorder.isRecording || recorder.isReady)
        val description = stringResource(if (recorder.isRecording) R.string.stop_recording else R.string.record_video)
        val inner by animateDpAsState(
            if (recorder.isRecording) diameter * 0.38f else diameter - 10.dp,
            label = "recordShape"
        )
        val corner by animateDpAsState(
            if (recorder.isRecording) 5.dp else (diameter - 10.dp) / 2,
            label = "recordCorner"
        )
        Box(
            modifier = Modifier
                .size(diameter)
                .alpha(if (enabled) 1f else 0.6f)
                .border(2.dp, Color.White.copy(alpha = 0.9f), CircleShape)
                .clip(CircleShape)
                .clickableWithoutRipple {
                    if (!enabled) return@clickableWithoutRipple
                    if (recorder.isRecording) {
                        AnalyticsEvents.logButtonClick("camera_stop", CAMERA_SCREEN)
                        stopRecording()
                    } else {
                        AnalyticsEvents.logButtonClick("camera_record", CAMERA_SCREEN)
                        startRecording()
                    }
                }
                .semantics { contentDescription = description },
            contentAlignment = Alignment.Center
        ) {
            if (recorder.isBusy) {
                CircularProgressIndicator(color = Color.White, strokeWidth = 2.dp, modifier = Modifier.size(20.dp))
            } else {
                Box(
                    modifier = Modifier
                        .size(inner)
                        .clip(RoundedCornerShape(corner))
                        .background(Color(0xFFF54747))
                )
            }
        }
    }

    private fun startRecording() {
        recorder.start()
        onControl(CameraControl.RECORD)
    }

    private fun stopRecording() {
        recorder.stop()
        onControl(CameraControl.STOP)
    }

    /** What the record button does, from a volume button or a headset. */
    fun pressedCaptureButton() {
        if (recorder.isBusy) return
        if (recorder.isRecording) {
            AnalyticsEvents.logButtonClick("camera_stop_hardware", CAMERA_SCREEN)
            stopRecording()
        } else if (recorder.isReady) {
            AnalyticsEvents.logButtonClick("camera_record_hardware", CAMERA_SCREEN)
            startRecording()
        }
    }

    /** Pauses the recording under way, or picks it up again. */
    @Composable
    fun Pause() {
        RailButton(
            icon = if (recorder.isPaused) Icons.Filled.PlayArrow else Icons.Filled.Pause,
            description = stringResource(if (recorder.isPaused) R.string.resume_recording else R.string.pause_recording),
            enabled = !recorder.isBusy
        ) {
            AnalyticsEvents.logButtonClick(if (recorder.isPaused) "camera_resume" else "camera_pause", CAMERA_SCREEN)
            val control = if (recorder.isPaused) CameraControl.RECORD else CameraControl.PAUSE
            recorder.togglePause()
            onControl(control)
        }
    }

    @Composable
    fun Duration() {
        val description = stringResource(if (recorder.isPaused) R.string.recording_paused else R.string.recording_duration)
        Row(
            modifier = Modifier
                .cameraControlSurface(Capsule)
                .padding(horizontal = 10.dp, vertical = 6.dp)
                .semantics(mergeDescendants = true) { contentDescription = description },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp)
        ) {
            Box(
                modifier = Modifier
                    .size(6.dp)
                    .clip(CircleShape)
                    .background(if (recorder.isPaused) Color(0xFFFFD60A) else Color.Red)
            )
            Text(
                text = TeleprompterParser.formatTime(recorder.recordedSeconds.toInt()),
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                fontFamily = FontFamily.Monospace,
                color = Color.White
            )
        }
    }

    /**
     * Steps through the stops this camera has, such as 0.5×, 1×, 2× and 5×.
     * TalkBack can also swipe it up and down by half steps.
     */
    @Composable
    fun Zoom() {
        val steps = recorder.zoomSteps
        val next = steps.firstOrNull { it > recorder.zoom + 0.05 } ?: steps.first()
        val label = String.format(Locale.getDefault(), if (recorder.zoom % 1.0 == 0.0) "%.0f×" else "%.1f×", recorder.zoom)
        val description = stringResource(R.string.camera_zoom)
        Box(
            modifier = Modifier
                .size(44.dp)
                .clip(CircleShape)
                .clickableWithoutRipple {
                    AnalyticsEvents.logButtonClick("camera_zoom", CAMERA_SCREEN)
                    recorder.zoomTo(next)
                }
                .semantics {
                    contentDescription = description
                    stateDescription = label
                },
            contentAlignment = Alignment.Center
        ) {
            Text(text = label, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = Color.White)
        }
    }
}
