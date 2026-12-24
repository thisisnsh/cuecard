package com.thisisnsh.cuecard.android.views

import com.thisisnsh.cuecard.android.models.ReaderArea
import com.thisisnsh.cuecard.android.services.CardsSettings
import com.thisisnsh.cuecard.android.services.SettingsService
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.unit.IntOffset
import androidx.compose.foundation.layout.offset
import kotlin.math.ceil
import android.Manifest
import android.app.Activity
import android.view.WindowManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import kotlinx.coroutines.Job
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.runtime.SideEffect
import androidx.compose.ui.graphics.CompositingStrategy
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
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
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
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.unit.Dp
import kotlin.math.roundToInt
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.width
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.round
import androidx.compose.ui.unit.toSize
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.CurrentTheme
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

/** Words a card can still have unheard when the reader pauses, and be done. */
private const val WORDS_LEFT_TO_TURN = 2

/** How long the reader pauses at the end of a card before Voice Control turns it. */
private const val END_OF_CARD_PAUSE_MILLIS = 1_000L

/** How far a card has to be dragged to count as a swipe. */
private val SWIPE_DISTANCE = 90.dp

/** How far below the top card each card behind it peeks out. */
private val PEEK = 14.dp

/** Between the top card and the dots, which sit over the cards behind it. */
private val DOTS_GAP = 9.dp

private val CARD_CORNER_RADIUS = 22.dp

/** The deck's spring: the SwiftUI one with a 0.4 s response and 0.84 damping. */
private fun <T> deckSpring() = spring<T>(dampingRatio = 0.84f, stiffness = 247f)

/**
 * Cards mode: one card at a time, with a timer running from when the deck
 * opened. Voice Control turns them as the reader says their words.
 */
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
    /** The camera is recording, paused or not: the header's buttons step aside and the timer takes the middle until it stops. */
    val cameraRecording = camera?.recorder?.isRecording == true
    /** The microphone's recorder is up. The camera and it are never on together. */
    var showingMic by remember { mutableStateOf(false) }
    /** The cards' settings are open, from the gear at the top. */
    var showingSettings by remember { mutableStateOf(false) }
    val walkthrough = rememberWalkthrough()
    /** The ruler is open over the deck, to set the margins. */
    var showingRuler by remember { mutableStateOf(false) }
    /** The margins while an edge of the ruler is being dragged. */
    var draggedArea by remember { mutableStateOf<ReaderArea?>(null) }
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

    // MARK: Voice Control

    /** Listens for Voice Control, which turns the cards as the reader says their words. */
    val voice = remember { VoiceFollower(context, ScriptMode.CARDS) }
    /** The phone can follow a voice. */
    val offersVoice = remember { VoiceFollower.isSupported(context) }
    /** Voice Control is on for this deck. Off every time a deck opens: it's turned on with its button below the cards. */
    var followsVoice by remember { mutableStateOf(false) }
    /** The deck's words, as Voice Control listens for them. */
    val spokenDeck = remember(cards) { SpokenDeck(cards) }
    /** Where the voice last reached in the deck's words, and the card it showed then. */
    var voicePlace by remember { mutableStateOf<Pair<Int, Int>?>(null) }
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

    LaunchedEffect(voice.isListening, showingCamera, showingMic) {
        if (voice.isListening && (showingCamera || showingMic)) voice.noteRecorder()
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
        voicePlace = null
        followsVoice = true
        startListening()
    }

    /**
     * After a session long enough to judge, the editor asks how it went,
     * whether or not it was stopped first.
     */
    fun finishFollowingVoice() {
        voice.stop()
        if (!followsVoice && voice.metrics.listenedSeconds <= 0) return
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
    val timerColor = AppColors.timer(timerStyle.stage(remaining = timerDuration - elapsed, duration = timerDuration), isDark)
    val progress = if (isFinished) stringResource(R.string.done) else stringResource(R.string.card_progress, index + 1, cards.size)

    Box(modifier = Modifier.fillMaxSize()) {
        // Under the cards, up past the header.
        AnimatedVisibility(visible = camera != null, enter = fadeIn(), exit = fadeOut()) {
            rememberLast(camera)?.let { CameraBackground(it, visibility = settings.cameraVisibility) }
        }

        Scaffold(
            containerColor = if (showingCamera) Color.Transparent else AppColors.background(isDark),
            topBar = {
                ReaderHeader(
                    isDark = isDark,
                    showingMic = showingMic,
                    showingCamera = showingCamera,
                    isRecordingAudio = audio.isRecording,
                    buttonsHidden = cameraRecording,
                    showsTimer = settings.cards.showsTimer,
                    onClose = ::close,
                    onMic = {
                        AnalyticsEvents.logButtonClick(if (showingMic) "cards_audio_close" else "cards_audio", CARDS_SCREEN)
                        if (!showingMic) showingCamera = false
                        showingMic = !showingMic
                    },
                    onCamera = {
                        AnalyticsEvents.logButtonClick("cards_camera", CARDS_SCREEN)
                        if (!showingCamera) showingMic = false
                        showingCamera = !showingCamera
                    },
                    onSettings = {
                        AnalyticsEvents.logButtonClick("cards_settings", CARDS_SCREEN)
                        // Voice Control stops listening, so no card turns while
                        // its settings change.
                        voice.stop()
                        showingSettings = true
                    },
                    walkthrough = walkthrough,
                    marginsDone = if (showingRuler) {
                        {
                            AnalyticsEvents.logButtonClick("cards_margins_done", CARDS_SCREEN)
                            draggedArea = null
                            showingRuler = false
                            // Opening Settings stopped it.
                            if (followsVoice && !voice.isActive) startListening()
                        }
                    } else null
                ) {
                    TimerText(text = " ${TeleprompterParser.formatTime(seconds)} ", color = timerColor)
                }
            }
        ) { padding ->
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
                    // Over the camera, touches on the deck and around it focus
                    // and zoom it. A pinch is taken before the deck sees it, so
                    // it never turns a card.
                    .cameraGestures(camera),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                BoxWithConstraints(modifier = Modifier.weight(1f).fillMaxWidth()) {
                    val roomWidth = constraints.maxWidth.toFloat()
                    val roomHeight = constraints.maxHeight.toFloat()

                    /**
                     * Where the card on top goes, with the margins as saved. It
                     * keeps at least 40% of the width, and room for three lines.
                     */
                    fun savedArea(): ReaderArea = with(density) {
                        val range = CardsSettings.MARGIN_RANGE
                        val lowest = range.start.dp.toPx()
                        val highest = maxOf(lowest, minOf(range.endInclusive.dp.toPx(), roomWidth * 0.3f))
                        val lineHeight = (settings.cards.fontSize * 1.2f).sp.toPx()
                        ReaderArea.of(
                            bounds = Rect(
                                lowest, 12.dp.toPx(),
                                lowest + maxOf(roomWidth - 2 * lowest, 0f),
                                // The cards behind it peek out below.
                                12.dp.toPx() + maxOf(roomHeight - 12.dp.toPx() - (PEEK * 2).toPx(), 0f)
                            ),
                            minimum = Size(maxOf(roomWidth - 2 * highest, 0f), ceil(lineHeight * 3) + (CARD_PADDING * 2).toPx()),
                            side = settings.cards.margin.dp.toPx() - lowest,
                            topShare = settings.cards.topMargin,
                            bottomShare = settings.cards.bottomMargin
                        )
                    }

                    /** Keep the margin of the edge that was moved. */
                    fun saveMargin(edge: ReaderArea.Edge, area: ReaderArea) {
                        val service = SettingsService.getInstance(context)
                        scope.launch {
                            service.update {
                                it.copy(
                                    cards = when (edge) {
                                        ReaderArea.Edge.TOP -> it.cards.copy(topMargin = area.topShare)
                                        ReaderArea.Edge.BOTTOM -> it.cards.copy(bottomMargin = area.bottomShare)
                                        else -> it.cards.copy(margin = with(density) { area.rect.left.toDp().value })
                                    }
                                )
                            }
                        }
                    }

                    val card = (draggedArea ?: savedArea()).rect
                    val widthPx = card.width.coerceAtLeast(1f)
                    val swipePx = with(density) { SWIPE_DISTANCE.toPx() }
                    val deckPadding = with(density) {
                        Modifier.padding(
                            start = card.left.toDp(),
                            end = maxOf(roomWidth - card.right, 0f).toDp(),
                            top = card.top.toDp(),
                            bottom = maxOf(roomHeight - card.bottom, 0f).toDp()
                        )
                    }
                    // See-through over the camera, as one layer so cards
                    // stacked behind don't darken where they overlap. The layer
                    // takes in the room around the deck, where the cards
                    // behind peek out, as it cuts off what's past its edges.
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
                                compositingStrategy =
                                    if (backsAlpha < 1f) CompositingStrategy.Offscreen else CompositingStrategy.Auto
                            }
                            .then(deckPadding)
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
                            .then(deckPadding),
                        onStartOver = {
                            AnalyticsEvents.logButtonClick("restart_cards", CARDS_SCREEN)
                            show(0)
                        }
                    )

                    // The card on top, without the ones waiting beside and behind it.
                    with(density) {
                        Box(
                            modifier = Modifier
                                .offset { IntOffset(card.left.roundToInt(), card.top.roundToInt()) }
                                .size(card.width.coerceAtLeast(0f).toDp(), card.height.coerceAtLeast(0f).toDp())
                                .walkthroughSpot(WalkthroughSpot.TOP_CARD, walkthrough)
                        )
                    }

                    // Where the camera focused. Cards keep turning while it records.
                    if (camera != null) CameraControls(session = camera, onControl = {})

                    if (showingRuler) {
                        MarginsRuler(
                            area = savedArea(),
                            dragged = draggedArea,
                            onDragged = { draggedArea = it },
                            isDark = isDark,
                            onChange = { area, edge -> saveMargin(edge, area) }
                        )
                    }
                }

                val dotsAlpha by animateFloatAsState(if (showingRuler) 0f else 1f, controlsFade(), label = "rulerFade")
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        // Up over the cards peeking out, clear of the top one.
                        .overlapAbove(PEEK * 2 - DOTS_GAP)
                        .padding(bottom = readerBottomPadding())
                        .alpha(dotsAlpha),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    // Part of the deck, so they stay with it, above the
                    // recording time and any note.
                    val cardsLabel = stringResource(R.string.cards)
                    PageDots(
                        count = cards.size,
                        index = index,
                        isDark = isDark,
                        modifier = Modifier
                            .padding(bottom = RecorderControls.stackSpacing)
                            // Glass, or the camera's quiet surface over it,
                            // like the deck's other controls.
                            .readerControlSurface(Capsule, isDark, showingCamera)
                            .padding(horizontal = 12.dp, vertical = 10.dp)
                            // TalkBack takes the swipe that turns a card, so it
                            // turns them here instead, as it would a slider.
                            .clearAndSetSemantics {
                                contentDescription = cardsLabel
                                stateDescription = progress
                                progressBarRangeInfo = ProgressBarRangeInfo(
                                    index.toFloat(), 0f..cards.size.toFloat(), steps = (cards.size - 1).coerceAtLeast(0)
                                )
                                setProgress { target ->
                                    // At least a card that way, however small the step.
                                    show(
                                        when {
                                            target > index -> maxOf(target.roundToInt(), index + 1)
                                            target < index -> minOf(target.roundToInt(), index - 1)
                                            else -> index
                                        }
                                    )
                                    true
                                }
                            }
                    )

                    // Any note, then the recording time.
                    if (showingMic) AudioRecorderStatus(recorder = audio, isDark = isDark)
                    if (camera != null) CameraRecorderStatus(session = camera, isDark = isDark)

                    if (offersVoice) {
                        FollowVoiceButton(
                            status = voice.status,
                            isOn = followsVoice,
                            isDark = isDark,
                            camera = showingCamera,
                            screen = "cards",
                            onAllowed = ::startFollowingVoice,
                            modifier = Modifier
                                .padding(horizontal = 32.dp)
                                .walkthroughSpot(WalkthroughSpot.VOICE_CONTROL, walkthrough)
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
                    }

                    // The microphone's controls at the bottom, or the camera's
                    // in the same place. The deck makes room for them smoothly.
                    RecorderSlot(visible = showingMic, hasRoomAbove = !offersVoice) {
                        AudioRecorderBar(recorder = audio, scriptId = scriptId, screen = "cards_audio", isDark = isDark)
                    }
                    RecorderSlot(visible = camera != null, hasRoomAbove = !offersVoice) {
                        rememberLast(camera)?.let { CameraButtonRow(session = it, isDark = isDark, onControl = {}) }
                    }
                }
            }
        }

        WalkthroughTips(
            catalog = WalkthroughCatalog(HelpPage.CARDS, WalkthroughGuide.cards()),
            walkthrough = walkthrough,
            available = !showingSettings && !showingRuler && !followsVoice && !cameraRecording
        )

        CameraSheets(camera)
        if (showingSettings) {
            CompositionLocalProvider(
                LocalMarginsAdjuster provides MarginsAdjuster(ScriptMode.CARDS) {
                    // Voice Control carries on once the ruler is closed.
                    showingSettings = false
                    showingRuler = true
                }
            ) {
                ReaderSettingsSheet(mode = ScriptMode.CARDS, walkthrough = walkthrough) {
                    showingSettings = false
                    // Opening it stopped Voice Control, and there's no Play here to
                    // carry on with.
                    if (followsVoice && !voice.isActive) startListening()
                }
            }
        }
    }
}

/** How far the deck sits in from each side. */
private val DECK_SIDE_PADDING = 20.dp

/** Moves something up over what's above it by `distance`, taking that much less room. */
private fun Modifier.overlapAbove(distance: Dp): Modifier = layout { measurable, constraints ->
    val placeable = measurable.measure(constraints)
    val overlap = distance.roundToPx()
    layout(placeable.width, (placeable.height - overlap).coerceAtLeast(0)) { placeable.place(0, -overlap) }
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
 * is placed from the deck's position, so a swipe and the voice move the deck the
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
    modifier: Modifier = Modifier,
    onStartOver: () -> Unit = {}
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
            FinishedCard(isDark = isDark, camera = camera, modifier = Modifier.alpha(finishedAlpha), onStartOver = onStartOver)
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
                        text = remember(block, CurrentTheme.theme, fontSize, isDark) {
                            block.runs.annotated(
                                primary = AppColors.textPrimary(isDark),
                                cue = AppColors.cue(isDark),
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

/** A card's fill: the theme's, lifted off the page. */
internal fun cardBackground(isDark: Boolean): Color = AppColors.card(isDark)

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
private fun FinishedCard(isDark: Boolean, camera: Boolean, modifier: Modifier = Modifier, onStartOver: () -> Unit) {
    BoxWithConstraints(modifier = modifier.fillMaxSize().cardBack(isDark, camera)) {
        // Where the margins leave a short card, only the title and Start Over.
        val isShort = maxHeight < 260.dp
        FinishedText(isDark = isDark, isShort = isShort, onStartOver = onStartOver)
    }
}

@Composable
private fun FinishedText(isDark: Boolean, isShort: Boolean, onStartOver: () -> Unit) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(horizontal = 24.dp, vertical = if (isShort) 8.dp else 24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)
    ) {
        if (!isShort) {
            Icon(
                imageVector = Icons.Filled.CheckCircle,
                contentDescription = null,
                tint = AppColors.green(isDark),
                modifier = Modifier.size(44.dp)
            )
        }
        Text(
            text = stringResource(R.string.all_cards_done),
            fontSize = 20.sp,
            fontWeight = FontWeight.SemiBold,
            color = AppColors.textPrimary(isDark)
        )
        if (!isShort) {
            Text(
                text = stringResource(R.string.swipe_right_back),
                fontSize = 15.sp,
                color = AppColors.textSecondary(isDark),
                textAlign = TextAlign.Center
            )
        }
        val onFill = if (isDark) Color.Black else Color.White
        Row(
            modifier = Modifier
                .padding(top = if (isShort) 0.dp else 8.dp)
                .heightIn(min = 48.dp)
                .clip(Capsule)
                .background(AppColors.textPrimary(isDark))
                .clickableWithoutRipple(onStartOver)
                .semantics(mergeDescendants = true) { role = Role.Button }
                .padding(horizontal = 20.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Icon(imageVector = Icons.Filled.Refresh, contentDescription = null, tint = onFill, modifier = Modifier.size(18.dp))
            Text(
                text = stringResource(R.string.start_over),
                fontSize = 15.sp,
                fontWeight = FontWeight.SemiBold,
                color = onFill,
                maxLines = 1
            )
        }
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
