package com.thisisnsh.cuecard.android.views

import android.Manifest
import android.app.Activity
import android.view.WindowManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.expandVertically
import androidx.compose.animation.shrinkVertically
import androidx.compose.ui.layout.boundsInRoot
import kotlinx.coroutines.Job
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalView
import com.thisisnsh.cuecard.android.models.ScriptMode
import com.thisisnsh.cuecard.android.models.SpokenDeck
import com.thisisnsh.cuecard.android.modifiers.readerControlSurface
import com.thisisnsh.cuecard.android.services.VoiceFeedback
import com.thisisnsh.cuecard.android.services.VoiceFollower
import com.thisisnsh.cuecard.android.R
import androidx.compose.ui.res.stringResource
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.ChevronLeft
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.round
import androidx.compose.ui.unit.toSize
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.CardBlock
import com.thisisnsh.cuecard.android.models.CueCards
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.models.WideScript
import com.thisisnsh.cuecard.android.models.annotated
import com.thisisnsh.cuecard.android.models.hasWideScript
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.glassed
import com.thisisnsh.cuecard.android.services.TakeStore
import com.thisisnsh.cuecard.android.services.TeleprompterSettings
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.ceil
import kotlin.math.floor

private const val CARDS_SCREEN = "cards"

/** The camera's buttons, 44 dp with the record button 52, on their surface. */
private val CAMERA_BUTTON_ROW_HEIGHT = 64.dp

/** Words a card can still have unheard when the reader pauses, and be done. */
private const val WORDS_LEFT_TO_TURN = 2

/** How long the reader pauses at the end of a card before Follow Me AI turns it. */
private const val END_OF_CARD_PAUSE_MILLIS = 1_000L

/** How far a card has to be dragged to count as a swipe. */
private val SWIPE_DISTANCE = 90.dp

/** How far below the top card each card behind it peeks out. */
private val PEEK = 14.dp

private val CARD_CORNER_RADIUS = 22.dp

/** The deck's spring: the SwiftUI one with a 0.4 s response and 0.84 damping. */
private fun <T> deckSpring() = spring<T>(dampingRatio = 0.84f, stiffness = 247f)

/**
 * Cards mode: one card at a time, with a timer running from when the deck
 * opened. Follow Me AI turns them as the reader says their words.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CueCardsView(
    cards: List<String>,
    settings: TeleprompterSettings,
    /** What the deck is filed under for its takes, if it can be. */
    scriptId: String?,
    /** The deck's name, for its audio takes' files. */
    title: String,
    onDismiss: () -> Unit
) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()

    var index by remember { mutableIntStateOf(0) }
    /**
     * Where the deck is, in cards: the index at rest, and between two while a
     * card is being dragged or is settling. Every card is placed from it.
     */
    val position = remember { Animatable(0f) }
    /** A pull past either end of the deck, which gives a little and settles. */
    var rubberBand by remember { mutableFloatStateOf(0f) }
    /** The camera fills the screen under the deck while it's on. */
    var showingCamera by remember { mutableStateOf(false) }
    val camera = rememberCameraSession(showingCamera, scriptId)
    /** The camera is recording, paused or not: Close and the buttons beside the timer step aside until it stops. */
    val cameraRecording = camera?.recorder?.isRecording == true
    /** The microphone's recorder is up. The camera and it are never on together. */
    var showingMic by remember { mutableStateOf(false) }
    /** Records sound alone, from the microphone button at the top. */
    val audio = rememberAudioRecorder(showingMic, scriptId, title)
    /** Light text on the dark camera, whatever the theme. */
    val isDark = LocalIsDarkTheme.current || showingCamera

    // The timer as it was set when the deck was opened, running from then.
    val startedAt = remember { System.currentTimeMillis() }
    val timerDuration = remember { settings.cards.timerDurationSeconds }
    val timerStyle = remember { settings.cards.timerStyle }
    var now by remember { mutableLongStateOf(startedAt) }

    val isFinished = index >= cards.size

    // A video recorded while the deck is open is a take of it.
    DisposableEffect(Unit) {
        val takeStore = TakeStore.getInstance(context)
        scriptId?.let { takeStore.begin(it) }
        onDispose { takeStore.end() }
    }

    LaunchedEffect(Unit) {
        AnalyticsEvents.logScreenView(CARDS_SCREEN)
        AnalyticsEvents.logEvent("cards_open", mapOf("count" to cards.size))
    }

    LaunchedEffect(Unit) {
        while (true) {
            now = System.currentTimeMillis()
            delay(1000 - (now - startedAt) % 1000)
        }
    }

    fun show(newIndex: Int) {
        index = newIndex.coerceIn(0, cards.size)
        scope.launch { position.animateTo(index.toFloat(), deckSpring()) }
    }

    fun next() {
        if (index < cards.size) show(index + 1)
    }

    fun previous() {
        if (index > 0) show(index - 1)
    }

    // MARK: Follow Me AI

    /** Listens for Follow Me AI, which turns the cards as the reader says their words. */
    val voice = remember { VoiceFollower(context, ScriptMode.CARDS) }
    /** The phone can follow a voice, and Follow Me AI is on under AI Features. */
    val offersVoice = remember { VoiceFollower.isSupported(context) } && settings.followsVoiceEnabled
    /** Follow Me AI is on for this deck. Off every time a deck opens: it's turned on with its button above the deck's controls. */
    var followsVoice by remember { mutableStateOf(false) }
    /** The deck's words, as Follow Me AI listens for them. */
    val spokenDeck = remember(cards) { SpokenDeck(cards) }
    /** Where the voice last reached in the deck's words, and the card it showed then. */
    var voicePlace by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    /** Some of the deck has been read aloud since listening began. */
    var hasHeardReader by remember { mutableStateOf(false) }
    /** Turns the card once the reader has paused at its end. */
    var endOfCardTurn by remember { mutableStateOf<Job?>(null) }

    /** Where the reader is in the deck's words: where the voice last was, on the card it turned to, or else the start of the card turned to by hand. */
    fun readingCharacter(): Int {
        voicePlace?.let { (character, card) -> if (card == index) return character }
        return spokenDeck.start(ofCard = index)
    }

    /**
     * Shows the card after `card`, unless the voice moves on, listening
     * stops, or the reader turns the card first.
     */
    fun turnAfterPause(card: Int) {
        endOfCardTurn = scope.launch {
            delay(END_OF_CARD_PAUSE_MILLIS)
            if (!voice.isListening || index != card) return@launch
            AnalyticsEvents.logEvent("cards_next", mapOf("source" to "voice_pause"))
            show(card + 1)
        }
    }

    /** The voice moved on to `character` in the deck's words: show its card. */
    fun voiceReached(character: Int) {
        hasHeardReader = true
        endOfCardTurn?.cancel()
        endOfCardTurn = null
        val card = spokenDeck.cardAt(character)
        voicePlace = character to card
        if (card == index) {
            // The last word or two of a card are often missed or misheard,
            // most of all as the reader slows down at its end, and the next
            // card's words can't be heard until it's showing. A pause there
            // finishes the card.
            if (spokenDeck.wordsLeft(onCard = card, character = character) <= WORDS_LEFT_TO_TURN) {
                turnAfterPause(card)
            }
            return
        }
        AnalyticsEvents.logEvent(if (card > index) "cards_next" else "cards_previous", mapOf("source" to "voice"))
        show(card)
    }

    fun listen() {
        scope.launch { voice.start(spokenDeck.text) }
    }

    val microphonePermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) listen() else voice.microphoneDenied()
    }

    /** Listen, asking for the microphone first if it hasn't been allowed. */
    fun startListening() {
        if (VoiceFollower.hasMicrophonePermission(context)) {
            listen()
        } else {
            microphonePermission.launch(Manifest.permission.RECORD_AUDIO)
        }
    }

    /** Hand the turning of cards to the reader's voice, and start listening. */
    fun startFollowingVoice() {
        hasHeardReader = false
        voicePlace = null
        followsVoice = true
        startListening()
    }

    /** After a session long enough to judge, the editor asks how it went. */
    fun finishFollowingVoice() {
        if (!followsVoice) return
        followsVoice = false
        voicePlace = null
        VoiceFeedback.finish(voice.takeMetrics())
    }

    SideEffect {
        voice.onProgress = ::voiceReached
        voice.readingCharacter = ::readingCharacter
    }

    // Closed by Back as well as by the close button. The microphone is let go
    // either way.
    DisposableEffect(Unit) {
        onDispose {
            finishFollowingVoice()
            voice.stop()
        }
    }

    // The reader isn't touching the screen while their voice turns the cards,
    // which the screen timeout would take for absence.
    val view = LocalView.current
    DisposableEffect(followsVoice) {
        val window = (view.context as? Activity)?.window
        if (followsVoice) window?.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        onDispose { if (followsVoice) window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }

    fun close() {
        AnalyticsEvents.logButtonClick("cards_close", CARDS_SCREEN)
        finishFollowingVoice()
        // A take still recording is filed before the editor looks for new takes.
        audio.stop()
        onDismiss()
    }

    BackHandler { close() }

    /** The deck's swipes. */
    fun deckGestures(widthPx: Float, swipePx: Float): Modifier = Modifier.pointerInput(cards.size, widthPx) {
        var drag = 0f
        val velocity = VelocityTracker()
        detectHorizontalDragGestures(
            onDragStart = {
                drag = 0f
                velocity.resetTracking()
            },
            onDragCancel = {
                drag = 0f
                rubberBand = 0f
                show(index)
            },
            onDragEnd = {
                // Where a fling would carry the card, like SwiftUI's
                // predicted end translation.
                val predicted = drag + velocity.calculateVelocity().x * 0.25f
                rubberBand = 0f
                when {
                    (drag < -swipePx || predicted < -widthPx / 2) && index < cards.size -> {
                        AnalyticsEvents.logEvent("cards_next", mapOf("source" to "swipe"))
                        next()
                    }
                    (drag > swipePx || predicted > widthPx / 2) && index > 0 -> {
                        AnalyticsEvents.logEvent("cards_previous", mapOf("source" to "swipe"))
                        previous()
                    }
                    else -> show(index)
                }
            },
            onHorizontalDrag = { change, amount ->
                change.consume()
                velocity.addPosition(change.uptimeMillis, change.position)
                drag += amount
                // Swiped left, the top card follows the finger away.
                // Swiped right, the card before it comes back in
                // twice as fast, so it is well in view by the time
                // the swipe counts.
                val travel = if (drag < 0) -drag / widthPx else -2 * drag / widthPx
                val target = index + travel
                val clamped = target.coerceIn(0f, cards.size.toFloat())
                rubberBand = (target - clamped) * widthPx * 0.15f
                scope.launch { position.snapTo(clamped) }
            }
        )
    }

    val elapsed = ((now - startedAt) / 1000).toInt()
    val seconds = if (timerDuration > 0) timerDuration - elapsed else elapsed
    val timerColor = timerStyle.color(remaining = timerDuration - elapsed, duration = timerDuration).color(isDark)
    val progress = if (isFinished) stringResource(R.string.done) else stringResource(R.string.card_progress, index + 1, cards.size)
    /** How tall the hint and controls at the bottom are: the camera's notes and recording time sit above them. */
    var footerHeight by remember { mutableStateOf(0.dp) }
    /** The room left for the camera's buttons in a row, above the deck's own, on screen. */
    var cameraButtonRow by remember { mutableStateOf(Rect.Zero) }

    Box(modifier = Modifier.fillMaxSize()) {
        // Under the cards, up past the bar.
        AnimatedVisibility(visible = camera != null, enter = fadeIn(), exit = fadeOut()) {
            rememberLast(camera)?.let { CameraBackground(it, visibility = settings.cameraVisibility) }
        }

        Scaffold(
            containerColor = if (showingCamera) Color.Transparent else AppColors.background(isDark),
            topBar = {
                CenterAlignedTopAppBar(
                    title = {
                        // The dots show where the deck is, so the title bar is the timer's.
                        if (settings.cards.showsTimer) {
                            TimerText(
                                text = " ${TeleprompterParser.formatTime(seconds)} ",
                                color = timerColor,
                                camera = showingCamera,
                                modifier = Modifier.semantics(mergeDescendants = true) {
                                    contentDescription = "${TeleprompterParser.formatTime(seconds)}, $progress"
                                }
                            )
                        }
                    },
                    navigationIcon = {
                        if (!cameraRecording) {
                            HeaderButton(
                                icon = Icons.Filled.Close,
                                description = stringResource(R.string.close),
                                isDark = isDark,
                                modifier = Modifier.padding(horizontal = 12.dp),
                                camera = showingCamera,
                                onClick = ::close
                            )
                        }
                    },
                    actions = {
                        if (!cameraRecording) {
                            // While audio records, neither can be switched: Stop
                            // is on the recorder's own bar.
                            MicButton(
                                isOn = showingMic,
                                isRecording = audio.isRecording,
                                isDark = isDark,
                                camera = showingCamera,
                                isEnabled = !audio.isRecording,
                                modifier = Modifier.padding(end = 8.dp)
                            ) {
                                AnalyticsEvents.logButtonClick(if (showingMic) "cards_audio_close" else "cards_audio", CARDS_SCREEN)
                                if (!showingMic) showingCamera = false
                                showingMic = !showingMic
                            }
                            CameraButton(
                                isOn = showingCamera,
                                isDark = isDark,
                                isEnabled = !audio.isRecording,
                                modifier = Modifier
                                    .padding(end = 12.dp)
                                    .alpha(if (audio.isRecording) 0.4f else 1f)
                            ) {
                                AnalyticsEvents.logButtonClick("cards_camera", CARDS_SCREEN)
                                if (!showingCamera) showingMic = false
                                showingCamera = !showingCamera
                            }
                        }
                    },
                    colors = TopAppBarDefaults.centerAlignedTopAppBarColors(
                        // Clear over the camera, which runs up under it.
                        containerColor = if (showingCamera) Color.Transparent else AppColors.background(isDark)
                    )
                )
            }
        ) { padding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    // Over the camera, touches between the buttons focus and zoom it.
                    .cameraGestures(camera)
            ) {
                Column(modifier = Modifier.fillMaxSize()) {
                    PageDots(
                        count = cards.size,
                        index = index,
                        isDark = isDark,
                        modifier = Modifier
                            .align(Alignment.CenterHorizontally)
                            .padding(horizontal = 24.dp)
                            .padding(top = 12.dp)
                            // Glass, or the camera's quiet surface over it,
                            // like the deck's other controls.
                            .readerControlSurface(Capsule, isDark, showingCamera)
                            .padding(horizontal = 12.dp, vertical = 10.dp)
                            // The timer reads out where the deck is, while it's shown.
                            .clearAndSetSemantics {
                                if (!settings.cards.showsTimer) contentDescription = progress
                            }
                    )

                    BoxWithConstraints(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxWidth()
                            .padding(horizontal = 20.dp)
                            .padding(top = 20.dp, bottom = PEEK * 2)
                    ) {
                        val widthPx = with(density) { maxWidth.toPx() }
                        val swipePx = with(density) { SWIPE_DISTANCE.toPx() }
                        // See-through over the camera, as one layer so cards
                        // stacked behind don't darken where they overlap.
                        val backsAlpha by animateFloatAsState(if (showingCamera) 0.72f else 1f, tween(200), label = "cardBacks")

                        Deck(
                            cards = cards,
                            position = position.value,
                            rubberBand = rubberBand,
                            isFinished = isFinished,
                            widthPx = widthPx,
                            settings = settings,
                            isDark = isDark,
                            camera = showingCamera,
                            layer = DeckLayer.BACKS,
                            modifier = Modifier
                                .fillMaxSize()
                                .graphicsLayer {
                                    alpha = backsAlpha
                                    compositingStrategy = CompositingStrategy.Offscreen
                                }
                        )
                        Deck(
                            cards = cards,
                            position = position.value,
                            rubberBand = rubberBand,
                            isFinished = isFinished,
                            widthPx = widthPx,
                            settings = settings,
                            isDark = isDark,
                            camera = showingCamera,
                            layer = DeckLayer.WORDS,
                            modifier = Modifier
                                .fillMaxSize()
                                .then(deckGestures(widthPx, swipePx))
                        )
                    }

                    Column(
                        modifier = Modifier.onSizeChanged { footerHeight = with(density) { it.height.toDp() } }
                    ) {
                        // The microphone's controls, just above the deck's own.
                        AnimatedVisibility(
                            visible = showingMic,
                            modifier = Modifier.fillMaxWidth(),
                            enter = fadeIn() + expandVertically(),
                            exit = fadeOut() + shrinkVertically()
                        ) {
                            Box(modifier = Modifier.fillMaxWidth().padding(top = 8.dp), contentAlignment = Alignment.Center) {
                                AudioRecorderBar(recorder = audio, scriptId = scriptId, screen = "cards_audio", isDark = isDark)
                            }
                        }

                        // Follow Me AI's switch, or how to move through the deck.
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 44.dp)
                                .padding(horizontal = 32.dp)
                                .padding(top = 12.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            if (offersVoice) {
                                FollowVoiceButton(
                                    status = voice.status,
                                    isOn = followsVoice,
                                    isWaiting = !hasHeardReader,
                                    isDark = isDark,
                                    camera = showingCamera
                                ) {
                                    AnalyticsEvents.logButtonClick(
                                        if (followsVoice) "cards_follow_voice_off" else "cards_follow_voice_on",
                                        CARDS_SCREEN
                                    )
                                    if (followsVoice) {
                                        voice.stop()
                                        followsVoice = false
                                    } else {
                                        startFollowingVoice()
                                    }
                                }
                            } else if (!isFinished) {
                                Text(
                                    text = stringResource(R.string.swipe_to_turn),
                                    fontSize = 13.sp,
                                    color = AppColors.textSecondary(isDark)
                                )
                            }
                        }

                        // The camera's buttons, in a row just above the deck's own.
                        AnimatedVisibility(
                            visible = showingCamera,
                            enter = fadeIn() + expandVertically(),
                            exit = fadeOut() + shrinkVertically()
                        ) {
                            Spacer(
                                modifier = Modifier
                                    .padding(top = 8.dp)
                                    .fillMaxWidth()
                                    .height(CAMERA_BUTTON_ROW_HEIGHT)
                                    .onGloballyPositioned { cameraButtonRow = it.boundsInRoot() }
                            )
                        }

                        Controls(
                            index = index,
                            count = cards.size,
                            isDark = isDark,
                            camera = showingCamera,
                            // Pause and Play between Back and Next stop and
                            // start listening while Follow Me AI is on.
                            voiceButton = if (followsVoice) {
                                {
                                    VoicePlayButton(
                                        isListening = voice.isListening,
                                        isDark = isDark,
                                        camera = showingCamera,
                                        size = 52.dp
                                    ) {
                                        AnalyticsEvents.logButtonClick(
                                            if (voice.isListening) "cards_follow_voice_stop" else "cards_follow_voice_listen",
                                            CARDS_SCREEN
                                        )
                                        if (voice.isListening) voice.stop() else startListening()
                                    }
                                }
                            } else {
                                null
                            },
                            onBack = {
                                AnalyticsEvents.logButtonClick("previous_card", CARDS_SCREEN)
                                previous()
                            },
                            onNext = {
                                if (isFinished) {
                                    AnalyticsEvents.logButtonClick("restart_cards", CARDS_SCREEN)
                                    show(0)
                                } else {
                                    AnalyticsEvents.logButtonClick("next_card", CARDS_SCREEN)
                                    next()
                                }
                            },
                            modifier = Modifier
                                .align(Alignment.CenterHorizontally)
                                .widthIn(max = 600.dp)
                                .padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 16.dp)
                        )
                    }
                }

                // The camera's buttons and notes. Cards keep turning while it records.
                if (camera != null) {
                    CameraControls(session = camera, footer = footerHeight, buttonRow = cameraButtonRow, onControl = {})
                }
            }
        }

        CameraSheets(camera)
    }
}

/**
 * Which of the deck is drawn: the cards themselves, which go see-through over
 * the camera as one, or the words over them.
 */
private enum class DeckLayer { BACKS, WORDS }

// MARK: - Deck

/**
 * The card before the top one waits just off the left edge, ready to be swiped
 * back in. The next two sit behind the top card, peeking out below. Every card
 * is placed from the deck's position, so a swipe and a button move the deck the
 * same way.
 */
@Composable
private fun Deck(
    cards: List<String>,
    position: Float,
    rubberBand: Float,
    isFinished: Boolean,
    widthPx: Float,
    settings: TeleprompterSettings,
    isDark: Boolean,
    /** The camera is behind the deck. */
    camera: Boolean,
    layer: DeckLayer,
    modifier: Modifier = Modifier
) {
    val density = LocalDensity.current
    val peekPx = with(density) { PEEK.toPx() }
    val finishedAlpha by animateFloatAsState(
        targetValue = if (isFinished) 1f else 0f,
        animationSpec = tween(250),
        label = "finished"
    )

    Box(modifier = modifier) {
        if (finishedAlpha > 0f && layer == DeckLayer.WORDS) {
            FinishedCard(isDark = isDark, camera = camera, modifier = Modifier.alpha(finishedAlpha))
        }

        val lower = maxOf(floor(position).toInt() - 1, 0)
        val upper = minOf(ceil(position).toInt() + 3, cards.size)
        for (cardIndex in lower until upper) {
            key(cardIndex) {
                val offset = cardIndex - position
                val isTop = cardIndex == Math.round(position)
                // Every card is drawn under the words; the words are drawn for
                // the top card, and one coming in from the left.
                val face = when (layer) {
                    DeckLayer.BACKS -> CardLayer.BACK
                    DeckLayer.WORDS -> if (offset < 0 || isTop) CardLayer.WORDS else null
                }
                if (face != null) CardFace(
                    card = cards[cardIndex],
                    settings = settings,
                    isDark = isDark,
                    camera = camera,
                    layer = face,
                    modifier = Modifier
                        .fillMaxSize()
                        .zIndex(if (offset < 0) 2f else -offset)
                        .graphicsLayer {
                            transformOrigin = TransformOrigin(0.5f, 1f)
                            if (offset < 0) {
                                // Leaving to the left, or coming back in from there.
                                val x = offset * (widthPx + with(density) { 60.dp.toPx() })
                                translationX = x
                                rotationZ = x / with(density) { 25.dp.toPx() }
                            } else {
                                // Cards behind move up into place as the top one leaves.
                                translationX = if (isTop) rubberBand else 0f
                                rotationZ = if (isTop) rubberBand / with(density) { 25.dp.toPx() } else 0f
                                translationY = peekPx * offset
                                scaleX = 1 - 0.05f * offset
                                scaleY = 1 - 0.05f * offset
                                alpha = (3 - offset).coerceIn(0f, 1f)
                            }
                        }
                        // Only the card on top is read out.
                        .then(if (isTop) Modifier else Modifier.clearAndSetSemantics {})
                )
            }
        }
    }
}

/** What of a card is drawn: the card without its words, or its words alone. */
private enum class CardLayer { BACK, WORDS }

/** One card of the deck, cues drawn in their color, and its images. */
@Composable
private fun CardFace(
    card: String,
    settings: TeleprompterSettings,
    isDark: Boolean,
    camera: Boolean,
    layer: CardLayer,
    modifier: Modifier = Modifier
) {
    val shape = RoundedCornerShape(CARD_CORNER_RADIUS)
    val blocks = remember(card) { CardBlock.blocks(card) }
    val fontSize = settings.cards.fontSize
    val lineSpacing = if (card.hasWideScript) WideScript.lineSpacing(fontSize.toFloat()) else 6f

    BoxWithConstraints(
        modifier = modifier
            .then(if (layer == CardLayer.WORDS) Modifier.clip(shape) else Modifier.cardBack(isDark, camera))
    ) {
        if (layer == CardLayer.BACK) return@BoxWithConstraints
        val imageHeight = (maxHeight - CARD_PADDING * 2).coerceAtLeast(0.dp)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(CARD_PADDING),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            for (block in blocks) {
                when (block) {
                    is CardBlock.Text -> Text(
                        text = remember(block, settings.cards.cueColor, fontSize, isDark) {
                            block.runs.annotated(
                                primary = AppColors.textPrimary(isDark),
                                cue = settings.cards.cueColor.color(isDark),
                                cueFontSize = (fontSize * 0.82f).sp
                            )
                        },
                        fontSize = fontSize.sp,
                        lineHeight = (fontSize * 1.2f + lineSpacing).sp,
                        fontWeight = FontWeight.Medium,
                        modifier = Modifier.fillMaxWidth()
                    )
                    // An image on its own fills the card.
                    is CardBlock.Image -> ScriptImage(
                        name = block.name,
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = imageHeight)
                    )
                }
            }
        }
    }
}

private val CARD_PADDING = 24.dp

/** A card's fill: white on the light page, a lifted grey on the dark one. */
internal fun cardBackground(isDark: Boolean): Color =
    if (isDark) Color(0xFF1C1C1C) else Color.White

/** One card of the deck, without its words: a quiet edge, and a soft shadow off the camera. */
private fun Modifier.cardBack(isDark: Boolean, camera: Boolean): Modifier {
    val shape = RoundedCornerShape(CARD_CORNER_RADIUS)
    val shadow = Color.Black.copy(alpha = if (isDark) 0.16f else 0.04f)
    return this
        .then(if (camera) Modifier else Modifier.shadow(8.dp, shape, ambientColor = shadow, spotColor = shadow))
        .clip(shape)
        .background(cardBackground(isDark))
        .border(0.5.dp, AppColors.textPrimary(isDark).copy(alpha = if (camera) 0.18f else 0.08f), shape)
}

@Composable
private fun FinishedCard(isDark: Boolean, camera: Boolean, modifier: Modifier = Modifier) {
    Column(
        modifier = modifier
            .fillMaxSize()
            .cardBack(isDark, camera)
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)
    ) {
        Icon(
            imageVector = Icons.Filled.CheckCircle,
            contentDescription = null,
            tint = AppColors.green(isDark),
            modifier = Modifier.size(44.dp)
        )
        Text(
            text = stringResource(R.string.all_cards_done),
            fontSize = 20.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.textPrimary(isDark)
        )
        Text(
            text = stringResource(R.string.swipe_right_back),
            fontSize = 15.sp,
            color = AppColors.textSecondary(isDark),
            textAlign = TextAlign.Center
        )
    }
}

// MARK: - Page dots

private const val MAX_VISIBLE_DOTS = 9

/**
 * Where the deck is, a dot a card. A long deck shows the dots around the card on
 * top, the ones at either edge shrunk to say there are more.
 */
@Composable
private fun PageDots(count: Int, index: Int, isDark: Boolean, modifier: Modifier = Modifier) {
    val window = if (count <= MAX_VISIBLE_DOTS) {
        0 until count
    } else {
        val start = (index - MAX_VISIBLE_DOTS / 2).coerceIn(0, count - MAX_VISIBLE_DOTS)
        start until start + MAX_VISIBLE_DOTS
    }

    Row(
        modifier = modifier.height(7.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally),
        verticalAlignment = Alignment.CenterVertically
    ) {
        for (dot in window) {
            // The card on top is longer and stronger, and every card is once
            // the deck is done.
            val color = if (dot == index || index >= count) {
                AppColors.textPrimary(isDark)
            } else {
                AppColors.textSecondary(isDark).copy(alpha = 0.35f)
            }
            val moreBefore = window.first > 0 && dot == window.first
            val moreAfter = window.last < count - 1 && dot == window.last
            val width by animateDpAsState(if (dot == index) 20.dp else 7.dp, tween(200), label = "dotWidth")
            Box(
                modifier = Modifier
                    .size(width = width, height = 7.dp)
                    .scale(if (moreBefore || moreAfter) 0.55f else 1f)
                    .clip(Capsule)
                    .background(color)
            )
        }
    }
}

// MARK: - Controls

/**
 * A stable back control and a wider primary action, within thumb reach. With
 * `voiceButton`, Follow Me AI's Play and Pause, between them, and the two share
 * the rest of the row evenly, so it stays in the middle.
 */
@Composable
private fun Controls(
    index: Int,
    count: Int,
    isDark: Boolean,
    camera: Boolean,
    voiceButton: (@Composable () -> Unit)?,
    onBack: () -> Unit,
    onNext: () -> Unit,
    modifier: Modifier = Modifier
) {
    val isFinished = index >= count
    val isLast = index == count - 1
    val nextLabel = when {
        isFinished -> stringResource(R.string.start_over)
        isLast -> stringResource(R.string.finish)
        else -> stringResource(R.string.next_card)
    }

    val previousCard = stringResource(R.string.previous_card)

    Row(
        modifier = modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Row(
            modifier = Modifier
                .then(if (voiceButton != null) Modifier.weight(1f) else Modifier)
                .height(52.dp)
                .alpha(if (index == 0) 0.4f else 1f)
                .readerControlSurface(Capsule, isDark, camera)
                .clickableWithoutRipple { if (index > 0) onBack() }
                .semantics { contentDescription = previousCard }
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)
        ) {
            Icon(
                imageVector = Icons.Filled.ChevronLeft,
                contentDescription = null,
                tint = AppColors.textPrimary(isDark),
                modifier = Modifier.size(18.dp)
            )
            Text(
                text = stringResource(R.string.back),
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = AppColors.textPrimary(isDark),
                maxLines = 1
            )
        }

        Spacer(modifier = Modifier.width(12.dp))

        if (voiceButton != null) {
            voiceButton()
            Spacer(modifier = Modifier.width(12.dp))
        }

        val onGreen = if (isDark) Color.Black else Color.White
        Row(
            modifier = Modifier
                .weight(1f)
                .height(52.dp)
                .clip(Capsule)
                .background(AppColors.textPrimary(isDark))
                .clickableWithoutRipple(onNext)
                .semantics { contentDescription = nextLabel }
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)
        ) {
            Text(
                text = nextLabel,
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = onGreen,
                maxLines = 1
            )
            Icon(
                imageVector = when {
                    isFinished -> Icons.Filled.Refresh
                    isLast -> Icons.Filled.Check
                    else -> Icons.AutoMirrored.Filled.ArrowForward
                },
                contentDescription = null,
                tint = onGreen,
                modifier = Modifier.size(18.dp)
            )
        }
    }
}
