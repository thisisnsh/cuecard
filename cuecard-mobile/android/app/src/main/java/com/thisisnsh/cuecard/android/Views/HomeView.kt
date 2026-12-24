package com.thisisnsh.cuecard.android.views

import com.thisisnsh.cuecard.android.models.CardSplit
import com.thisisnsh.cuecard.android.models.CardSplitting
import com.thisisnsh.cuecard.android.models.CurrentTheme
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.draw.shadow
import androidx.compose.material.icons.filled.DragHandle
import com.thisisnsh.cuecard.android.models.annotated
import kotlin.math.roundToInt
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitEachGesture
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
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
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.android.play.core.review.ReviewManagerFactory
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.CueCards
import com.thisisnsh.cuecard.android.models.TimerStage
import com.thisisnsh.cuecard.android.models.EmphasisStyle
import com.thisisnsh.cuecard.android.models.ScriptMode
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.modifiers.Capsule
import com.thisisnsh.cuecard.android.modifiers.glassed
import com.thisisnsh.cuecard.android.modifiers.scriptEdgeFade
import com.thisisnsh.cuecard.android.services.VoiceFeedback
import com.thisisnsh.cuecard.android.services.RemoteNotificationService
import com.thisisnsh.cuecard.android.services.ReviewPromptService
import com.thisisnsh.cuecard.android.services.SavedNote
import com.thisisnsh.cuecard.android.services.ScriptImages
import com.thisisnsh.cuecard.android.services.SettingsService
import com.thisisnsh.cuecard.android.services.TakesLibrary
import com.thisisnsh.cuecard.android.services.TeleprompterSettings
import com.thisisnsh.cuecard.android.services.VideoAccess
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.thisisnsh.cuecard.android.services.OnDeviceModelAvailability
import com.thisisnsh.cuecard.android.services.OnDeviceModel
import com.thisisnsh.cuecard.android.services.ScriptReview

private const val HOME_SCREEN = "home"

/** The height of the controls row: the play button and the timer beside it. */
private val CONTROLS_ROW_HEIGHT = 52.dp

/** The status line at the bottom edge, below the controls. */
private val STATUS_HEIGHT = 22.dp

/**
 * How much of the editor's bottom the controls cover: the row, the gap above
 * it, and the status line below. The script keeps this much room clear so its
 * last line never rests underneath them.
 */
private val CONTROLS_HEIGHT = CONTROLS_ROW_HEIGHT + 12.dp + 8.dp + STATUS_HEIGHT

/**
 * The bottom fade reaches up past the floating controls, so a line is gone
 * before it can pass behind them.
 */
private val EDITOR_BOTTOM_FADE = 72.dp

/** The most characters of the title the status line shows. */
private const val FOOTER_TITLE_LIMIT = 20

/**
 * The editor, opened from the library on one script: written in its mode,
 * played from here, and saved back to the library.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeView(
    settingsService: SettingsService,
    notifications: RemoteNotificationService,
    /** A reader, a sheet or a dialog is over the editor. */
    onBusyChange: (Boolean) -> Unit = {},
    onBack: () -> Unit
) {
    val isDark = LocalIsDarkTheme.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    val notes by settingsService.notes.collectAsState()
    val settings by settingsService.settings.collectAsState()
    val savedNotes by settingsService.savedNotes.collectAsState()
    val currentNoteId by settingsService.currentNoteId.collectAsState()
    val versionCounts by settingsService.versionCounts.collectAsState()
    val draftIds by settingsService.draftIds.collectAsState()

    var showingSettings by remember { mutableStateOf(false) }
    var showingTeleprompter by remember { mutableStateOf(false) }
    var showingCards by remember { mutableStateOf(false) }
    var showingVersions by remember { mutableStateOf(false) }
    var showingTakes by remember { mutableStateOf(false) }
    var showingTimer by remember { mutableStateOf(false) }
    var showingSaveDialog by remember { mutableStateOf(false) }
    var showingRename by remember { mutableStateOf(false) }
    var showingMenu by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    /** "Saved" shows for a moment after a save, in the status at the bottom. */
    var showsSaved by remember { mutableStateOf(false) }
    var savedJob by remember { mutableStateOf<Job?>(null) }
    var isEditorFocused by remember { mutableStateOf(false) }
    /** Cards are being picked to remove together. */
    var isSelectingCards by remember { mutableStateOf(false) }
    /** The cards picked to remove. */
    var selectedCards by remember { mutableStateOf(emptySet<Long>()) }
    /** Asks before the picked cards are removed. */
    var confirmingCardRemoval by remember { mutableStateOf(false) }
    val editorController = remember { CueEditorController() }
    val walkthrough = rememberWalkthrough()
    /** Cards moved, newest last, to put back while nothing has been written since. */
    var cardMoves by remember { mutableStateOf(emptyList<CardMove>()) }

    val hasNotes = notes.trim().isNotEmpty()
    val isCardsMode = settings.scriptMode == ScriptMode.CARDS
    val cards = remember(notes) { CueCards.cards(notes) }
    val canStart = if (isCardsMode) cards.isNotEmpty() else hasNotes

    val currentNote = savedNotes.firstOrNull { it.id == currentNoteId }
    val hasUnsavedChanges = if (currentNote != null) currentNote.content != notes else hasNotes
    /** The open note has older versions to go back to. */
    val hasVersionHistory = currentNoteId?.let { (versionCounts[it] ?: 1) > 1 } ?: false

    /**
     * What the script is filed under for its takes: the note it was opened
     * from, or the ID it will be saved under.
     */
    val scriptId = currentNoteId ?: draftIds[settings.scriptMode]
    val takesLibrary = remember { TakesLibrary(context) }
    val takes by takesLibrary.takes.collectAsState()
    val hasSessions by takesLibrary.hasSessions.collectAsState()
    val videoAccess by takesLibrary.status.collectAsState()
    /**
     * The videos recorded while the teleprompter or cards were open on the
     * script. Once it has been, and before the videos can be read, a button to
     * go find them.
     */
    val showsTakes = takes.isNotEmpty() ||
        (hasSessions && (videoAccess == VideoAccess.NOT_DETERMINED || videoAccess == VideoAccess.LIMITED))

    DisposableEffect(takesLibrary) {
        onDispose { takesLibrary.close() }
    }

    LaunchedEffect(scriptId) {
        scriptId?.let { takesLibrary.load(it) }
    }

    // Another script, or the other mode, isn't the deck being picked from.
    LaunchedEffect(currentNoteId, isCardsMode) {
        isSelectingCards = false
        cardMoves = emptyList()
    }
    // Not as picking starts: a card held to start it is picked already.
    LaunchedEffect(isSelectingCards) {
        if (!isSelectingCards) selectedCards = emptySet()
    }


    // Coming back to the app, a video may have been recorded or deleted.
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) scope.launch { takesLibrary.reload() }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }

    LaunchedEffect(Unit) {
        AnalyticsEvents.logScreenView(HOME_SCREEN)
    }

    /**
     * The script is written straight into the store, before this returns, so what
     * the editor reads back is never a keystroke behind what it just wrote.
     */
    fun saveNotes(text: String) {
        scope.launch(start = CoroutineStart.UNDISPATCHED) { settingsService.saveNotes(text) }
    }

    fun flashSaved() {
        showsSaved = true
        savedJob?.cancel()
        savedJob = scope.launch {
            delay(1000)
            showsSaved = false
        }
    }

    // MARK: Suggestions AI

    /** Suggestions from Gemini Nano, while they're open. */
    val review = remember { ScriptReview() }
    val modelAvailability by OnDeviceModel.availability.collectAsState()
    /** Why Suggestions AI can't help yet, once its button has been tapped. */
    var suggestionsUnavailable by remember { mutableStateOf<String?>(null) }
    /** What Suggestions AI is doing shows over the controls; how to take a suggestion only for a few seconds. */
    var showsSuggestionsStatus by remember { mutableStateOf(true) }
    /** Not shown where the phone has no model to ask. */
    val showsSuggestions = hasNotes && modelAvailability != OnDeviceModelAvailability.Unsupported

    // Anything but an accepted suggestion changing the script, like another
    // note opened, leaves the suggestions pointing at the wrong words.
    LaunchedEffect(notes) { review.scriptDidChange(notes) }
    LaunchedEffect(currentNoteId, isCardsMode) { review.end() }
    DisposableEffect(Unit) { onDispose { review.end() } }
    // Once the script's read, how to take a suggestion shows for a few
    // seconds. "No suggestions" stays until they're turned off.
    LaunchedEffect(review.isActive && !review.isRunning) {
        showsSuggestionsStatus = true
        if (!review.isActive || review.isRunning || review.suggestions.isEmpty()) return@LaunchedEffect
        delay(4000)
        showsSuggestionsStatus = false
    }
    // A review seen through is rated, as Voice Control is.
    LaunchedEffect(review.finished) {
        val finished = review.finished ?: return@LaunchedEffect
        review.finished = null
        AIFeedback.pending = AIExperience.Suggestions(finished)
    }

    fun toggleSuggestions() {
        if (review.isActive) {
            AnalyticsEvents.logButtonClick(
                if (review.isRunning) "suggestions_stop" else "suggestions_done", HOME_SCREEN,
                mapOf("left" to review.suggestions.size)
            )
            review.finish()
            return
        }
        AnalyticsEvents.logButtonClick("suggestions", HOME_SCREEN)
        isEditorFocused = false
        when (val availability = modelAvailability) {
            is OnDeviceModelAvailability.Unavailable -> {
                suggestionsUnavailable = availability.reason
                OnDeviceModel.downloadIfNeeded(scope)
            }
            else -> if (isCardsMode) {
                // The deck as the cards editor writes it, so where each card
                // starts in the script is where the editor puts it.
                val deck = CueCards.script(CueCards.editableCards(notes))
                if (deck != notes) saveNotes(deck)
                review.start(deck, scope, cardLimit = CueCards.CHARACTER_LIMIT)
            } else {
                review.start(notes, scope)
            }
        }
    }

    /** The suggestions being reviewed, for the editor to show, and what a tap on one does. */
    val suggestionMarks = if (review.isActive) {
        SuggestionMarks(
            suggestions = review.suggestions,
            focused = review.focusedId,
            onFocus = { review.focusedId = it },
            onUnfocus = { if (review.focusedId == it) review.focusedId = null },
            onAccept = { id -> review.accept(id)?.let(::saveNotes) },
            onReject = { review.reject(it) }
        )
    } else {
        null
    }

    /**
     * Save to the open note, or ask for a title if the script isn't one yet.
     * `button` says which of the save buttons was used.
     */
    fun save(button: String) {
        AnalyticsEvents.logButtonClick(button, HOME_SCREEN)
        isEditorFocused = false
        if (currentNoteId != null) {
            scope.launch {
                if (settingsService.saveChangesToCurrentNote()) {
                    flashSaved()
                } else {
                    errorMessage = context.getString(R.string.note_couldnt_be_saved)
                }
            }
        } else {
            showingSaveDialog = true
        }
    }

    /**
     * Keep what's written as a copy, open in place of the script it's of,
     * which stays as it was last saved.
     */
    fun duplicate() {
        AnalyticsEvents.logButtonClick("duplicate_note_menu", HOME_SCREEN)
        isEditorFocused = false
        val note = currentNote ?: return
        scope.launch {
            if (settingsService.saveCurrentNoteAsNew(context.getString(R.string.title_copy, note.title))) {
                flashSaved()
            } else {
                errorMessage = context.getString(R.string.script_couldnt_be_duplicated)
            }
        }
    }

    // What's shared from another app waits while something is over the editor.
    val isBusy = showingSettings || showingTeleprompter || showingCards || showingVersions || showingTakes || showingTimer ||
        showingSaveDialog || showingRename
    LaunchedEffect(isBusy) { onBusyChange(isBusy) }

    /** Keep the images picked from the gallery and place them at the caret. */
    val imagePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.PickMultipleVisualMedia(maxItems = 10)
    ) { uris ->
        if (uris.isEmpty()) return@rememberLauncherForActivityResult
        editorController.beginAddingImages()
        scope.launch {
            val names = withContext(Dispatchers.IO) { uris.mapNotNull { ScriptImages.add(context, it) } }
            if (names.size < uris.size) {
                errorMessage = context.getString(R.string.image_not_added)
            }
            editorController.insertImages(names)
        }
    }

    /**
     * Ask for a review once the teleprompter has closed and the user is back on a
     * calm screen. The delay lets the full-screen dismissal finish first, so the
     * system dialog doesn't land on top of an animating view.
     */
    fun requestReviewIfEarned() {
        val reviewPrompts = ReviewPromptService.getInstance(context)
        if (!reviewPrompts.shouldRequestReview) return

        scope.launch {
            delay(800)
            reviewPrompts.logReviewRequested()

            val activity = context.findActivity() ?: return@launch
            val manager = ReviewManagerFactory.create(context)
            manager.requestReviewFlow().addOnCompleteListener { task ->
                // Like StoreKit, Play decides whether anything is actually shown,
                // and there is no callback saying whether it was.
                if (task.isSuccessful) {
                    runCatching { manager.launchReviewFlow(activity, task.result) }
                }
            }
        }
    }

    BackHandler(
        enabled = showingSettings || showingVersions || showingTeleprompter || showingCards ||
            showingTimer || showingTakes || isEditorFocused || isSelectingCards
    ) {
        when {
            showingTakes -> showingTakes = false
            showingTeleprompter -> showingTeleprompter = false
            showingCards -> showingCards = false
            showingSettings -> showingSettings = false
            showingTimer -> showingTimer = false
            showingVersions -> showingVersions = false
            isEditorFocused -> isEditorFocused = false
            isSelectingCards -> isSelectingCards = false
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        Scaffold(
            containerColor = AppColors.background(isDark),
            topBar = {
                TopAppBar(
                    navigationIcon = {
                        Icon(
                            imageVector = Icons.AutoMirrored.Filled.ArrowBack,
                            contentDescription = stringResource(R.string.library),
                            tint = AppColors.textPrimary(isDark),
                            modifier = Modifier
                                .padding(horizontal = 12.dp)
                                .size(HEADER_SYMBOL_SIZE)
                                .clickableWithoutRipple {
                                    AnalyticsEvents.logButtonClick("editor_back", HOME_SCREEN)
                                    isEditorFocused = false
                                    onBack()
                                }
                        )
                    },
                    title = {},
                    actions = {
                        // Undo, while writing.
                        AnimatedVisibility(visible = isEditorFocused && !isSelectingCards, enter = fadeIn(), exit = fadeOut()) {
                            val canUndo = editorController.canUndo
                            val undo = stringResource(R.string.undo)
                            Icon(
                                imageVector = Icons.AutoMirrored.Filled.Undo,
                                contentDescription = null,
                                tint = AppColors.textPrimary(isDark),
                                modifier = Modifier
                                    .padding(horizontal = 8.dp)
                                    .size(HEADER_SYMBOL_SIZE)
                                    .alpha(if (canUndo) 1f else 0.4f)
                                    .clickableWithoutRipple {
                                        if (!canUndo) return@clickableWithoutRipple
                                        AnalyticsEvents.logButtonClick("undo_typing", HOME_SCREEN)
                                        editorController.undo()
                                    }
                                    .semantics {
                                        contentDescription = undo
                                        role = Role.Button
                                        if (!canUndo) disabled()
                                    }
                            )
                        }

                        // Save, beside the options, while there are changes to save.
                        AnimatedVisibility(visible = hasUnsavedChanges && !isSelectingCards, enter = fadeIn(), exit = fadeOut()) {
                            val savesChanges = stringResource(R.string.saves_your_changes)
                            Text(
                                text = stringResource(R.string.save),
                                fontSize = 15.sp,
                                fontWeight = FontWeight.SemiBold,
                                color = AppColors.textPrimary(isDark),
                                modifier = Modifier
                                    .padding(horizontal = 8.dp)
                                    .clickableWithoutRipple { save("save_note_top") }
                                    .semantics { onClick(label = savesChanges, action = null) }
                                    .padding(horizontal = 6.dp, vertical = 8.dp)
                            )
                        }

                        // Takes the picked cards out of the deck, after asking.
                        AnimatedVisibility(visible = isSelectingCards, enter = fadeIn(), exit = fadeOut()) {
                            val canRemove = selectedCards.isNotEmpty()
                            val removeCards = stringResource(R.string.remove_cards)
                            Icon(
                                imageVector = Icons.Filled.Delete,
                                contentDescription = null,
                                tint = AppColors.red(isDark),
                                modifier = Modifier
                                    .padding(horizontal = 8.dp)
                                    .size(HEADER_SYMBOL_SIZE)
                                    .alpha(if (canRemove) 1f else 0.4f)
                                    .clickableWithoutRipple {
                                        if (!canRemove) return@clickableWithoutRipple
                                        AnalyticsEvents.logButtonClick("remove_selected_cards_top", HOME_SCREEN)
                                        confirmingCardRemoval = true
                                    }
                                    .semantics {
                                        contentDescription = removeCards
                                        role = Role.Button
                                        if (!canRemove) disabled()
                                    }
                            )
                        }

                        Box {
                            Icon(
                                imageVector = Icons.Filled.MoreVert,
                                contentDescription = stringResource(R.string.script_options),
                                tint = AppColors.textPrimary(isDark),
                                modifier = Modifier
                                    .padding(horizontal = 8.dp)
                                    .size(HEADER_SYMBOL_SIZE)
                                    .walkthroughSpot(WalkthroughSpot.OPTIONS, walkthrough)
                                    .clickableWithoutRipple {
                                        AnalyticsEvents.logButtonClick("editor_menu", HOME_SCREEN)
                                        showingMenu = true
                                    }
                            )

                            DropdownMenu(
                                expanded = showingMenu,
                                onDismissRequest = { showingMenu = false },
                                containerColor = AppColors.background(isDark)
                            ) {
                                DropdownMenuItem(
                                    text = { Text(stringResource(R.string.save)) },
                                    enabled = hasUnsavedChanges,
                                    onClick = {
                                        showingMenu = false
                                        save("save_note_menu")
                                    }
                                )
                                // With no saved script open, Save asks for a title already.
                                if (currentNoteId != null) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.duplicate)) },
                                        enabled = hasNotes,
                                        onClick = {
                                            showingMenu = false
                                            duplicate()
                                        }
                                    )
                                }
                                if (isCardsMode && hasNotes) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.select_cards)) },
                                        onClick = {
                                            showingMenu = false
                                            AnalyticsEvents.logButtonClick("select_cards", HOME_SCREEN)
                                            isEditorFocused = false
                                            isSelectingCards = true
                                        }
                                    )
                                }
                                // Puts the last card moved back, while nothing has been written since.
                                val lastMove = cardMoves.lastOrNull()
                                if (isCardsMode && suggestionMarks == null && !isSelectingCards &&
                                    lastMove != null && lastMove.after == notes
                                ) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.undo_move)) },
                                        onClick = {
                                            showingMenu = false
                                            AnalyticsEvents.logButtonClick("undo_move_card", HOME_SCREEN)
                                            isEditorFocused = false
                                            cardMoves = cardMoves.dropLast(1)
                                            saveNotes(lastMove.before)
                                        }
                                    )
                                }
                                if (hasVersionHistory) {
                                    DropdownMenuItem(
                                        text = { Text(stringResource(R.string.version_history)) },
                                        onClick = {
                                            showingMenu = false
                                            AnalyticsEvents.logButtonClick("version_history_menu", HOME_SCREEN)
                                            isEditorFocused = false
                                            showingVersions = true
                                        }
                                    )
                                }
                            }
                        }

                        Icon(
                            imageVector = Icons.Filled.Settings,
                            contentDescription = stringResource(R.string.settings),
                            tint = AppColors.textPrimary(isDark),
                            modifier = Modifier
                                .padding(start = 8.dp, end = 16.dp)
                                .size(HEADER_SYMBOL_SIZE)
                                .walkthroughSpot(WalkthroughSpot.SETTINGS, walkthrough)
                                .walkthroughSpot(WalkthroughSpot.REPLAY_TIPS, walkthrough)
                                .clickableWithoutRipple {
                                    AnalyticsEvents.logButtonClick("settings", HOME_SCREEN)
                                    isEditorFocused = false
                                    showingSettings = true
                                }
                        )
                    },
                    colors = TopAppBarDefaults.topAppBarColors(
                        containerColor = AppColors.background(isDark)
                    )
                )
            }
        ) { padding ->
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
            ) {
                val bottomInset = if (isEditorFocused) CUE_BAR_HEIGHT else CONTROLS_HEIGHT
                if (isCardsMode) {
                    CardsEditorView(
                        text = notes,
                        onTextChange = ::saveNotes,
                        isFocused = isEditorFocused,
                        onFocusChange = { isEditorFocused = it },
                        controller = editorController,
                        cueColor = AppColors.cue(isDark),
                        isDark = isDark,
                        fontSize = settings.cards.editorFontSize.sp,
                        cardLimit = CueCards.CHARACTER_LIMIT,
                        bottomInset = bottomInset,
                        split = settings.cards.split,
                        onMoveWritten = { before, after -> cardMoves = cardMoves + CardMove(before, after) },
                        walkthrough = walkthrough,
                        isSelecting = isSelectingCards,
                        onSelectingChange = { isSelectingCards = it },
                        selection = selectedCards,
                        onSelectionChange = { selectedCards = it },
                        confirmingRemoval = confirmingCardRemoval,
                        onConfirmingRemovalChange = { confirmingCardRemoval = it },
                        suggestionMarks = suggestionMarks
                    )
                } else {
                    NotesEditorView(
                        text = notes,
                        onTextChange = ::saveNotes,
                        isFocused = isEditorFocused,
                        onFocusChange = { isEditorFocused = it },
                        controller = editorController,
                        cueColor = AppColors.cue(isDark),
                        isDark = isDark,
                        fontSize = settings.editorFontSize.sp,
                        bottomOverlayHeight = bottomInset,
                        suggestionMarks = suggestionMarks,
                        modifier = Modifier.walkthroughSpot(WalkthroughSpot.SCRIPT, walkthrough)
                    )
                }

                // What floats over the bottom of the script: the cue bar while
                // writing, the timer and Play otherwise, with the script's status
                // below them at the bottom edge.
                if (isEditorFocused) {
                    CueBar(
                        isDark = isDark,
                        onAddCue = {
                            AnalyticsEvents.logButtonClick("insert_cue", HOME_SCREEN)
                            editorController.insertCue()
                        },
                        // Anchors are for jumping through the teleprompter;
                        // cards are turned one at a time.
                        onAddAnchor = if (isCardsMode) null else {
                            {
                                AnalyticsEvents.logButtonClick("insert_anchor", HOME_SCREEN)
                                editorController.insertAnchor()
                            }
                        },
                        onAddImage = {
                            AnalyticsEvents.logButtonClick("insert_image", HOME_SCREEN)
                            imagePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                        },
                        onFormat = { style ->
                            AnalyticsEvents.logButtonClick(
                                if (style == EmphasisStyle.BOLD) "format_bold" else "format_italic", HOME_SCREEN
                            )
                            editorController.toggle(style)
                        },
                        onDismissKeyboard = {
                            AnalyticsEvents.logButtonClick("hide_keyboard", HOME_SCREEN)
                            isEditorFocused = false
                        },
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .imePadding()
                            .walkthroughSpot(WalkthroughSpot.CUE_BUTTON, walkthrough),
                        onAddCard = if (isCardsMode) {
                            {
                                AnalyticsEvents.logButtonClick("split_card", HOME_SCREEN)
                                editorController.splitCard()
                            }
                        } else null
                    )
                } else if (!isSelectingCards) {
                    // Picking cards, the editor's own buttons take their place.
                    Column(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .widthIn(max = 680.dp)
                            .fillMaxWidth(),
                        horizontalAlignment = Alignment.CenterHorizontally
                    ) {
                        // What Suggestions AI is doing, over the controls.
                        AnimatedVisibility(
                            visible = review.isActive && showsSuggestionsStatus,
                            enter = fadeIn() + scaleIn(initialScale = 0.95f),
                            exit = fadeOut() + scaleOut(targetScale = 0.95f)
                        ) {
                            SuggestionsStatus(review = review, isDark = isDark, modifier = Modifier.padding(top = 6.dp))
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp)
                        ) {
                            if (hasNotes) {
                                val timer: @Composable () -> Unit = {
                                    // Gone while the mode's timer is turned off in Settings.
                                    if (settings.activeShowsTimer) {
                                        Box(modifier = Modifier.walkthroughSpot(WalkthroughSpot.TIMER, walkthrough)) {
                                            TimerButton(settings = settings, isDark = isDark) {
                                                AnalyticsEvents.logButtonClick("set_timer", HOME_SCREEN)
                                                isEditorFocused = false
                                                showingTimer = true
                                            }
                                        }
                                    }
                                }
                                // Suggestions AI on the left, with the timer beside
                                // Play; without it, the timer has the left to itself.
                                if (showsSuggestions) {
                                    Box(modifier = Modifier.walkthroughSpot(WalkthroughSpot.SUGGESTIONS, walkthrough)) {
                                        SuggestionsButton(isOn = review.isActive, isDark = isDark, onClick = ::toggleSuggestions)
                                    }
                                } else {
                                    timer()
                                }

                                Spacer(modifier = Modifier.weight(1f))

                                AnimatedVisibility(
                                    visible = showsTakes,
                                    enter = fadeIn() + scaleIn(),
                                    exit = fadeOut() + scaleOut()
                                ) {
                                    TakesButton(count = takes.size, isDark = isDark, modifier = Modifier.walkthroughSpot(WalkthroughSpot.TAKES, walkthrough)) {
                                        AnalyticsEvents.logButtonClick("takes", HOME_SCREEN)
                                        isEditorFocused = false
                                        showingTakes = true
                                    }
                                }

                                if (showsSuggestions) timer()

                                StartButton(isCardsMode = isCardsMode, isEnabled = canStart, isDark = isDark, modifier = Modifier.walkthroughSpot(WalkthroughSpot.PLAY, walkthrough)) {
                                    isEditorFocused = false
                                    if (isCardsMode) {
                                        AnalyticsEvents.logButtonClick("start_cards", HOME_SCREEN)
                                        showingCards = true
                                    } else {
                                        AnalyticsEvents.logButtonClick("start_teleprompter", HOME_SCREEN)
                                        showingTeleprompter = true
                                    }
                                }
                            } else {
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .height(CONTROLS_ROW_HEIGHT)
                                        .walkthroughSpot(WalkthroughSpot.SAMPLE_TEXT, walkthrough)
                                        .glassed(Capsule, isDark)
                                        .clickableWithoutRipple {
                                            AnalyticsEvents.logButtonClick("add_sample_text", HOME_SCREEN)
                                            scope.launch { settingsService.addSampleText() }
                                        }
                                        .padding(horizontal = 16.dp),
                                    contentAlignment = Alignment.Center
                                ) {
                                    Text(
                                        text = stringResource(R.string.add_sample_text),
                                        fontSize = 15.sp,
                                        fontWeight = FontWeight.SemiBold,
                                        color = AppColors.textPrimary(isDark)
                                    )
                                }
                            }
                        }

                        StatusFooter(
                            modifier = Modifier.walkthroughSpot(WalkthroughSpot.STATUS, walkthrough),
                            note = currentNote,
                            isCardsMode = isCardsMode,
                            isUnsaved = hasUnsavedChanges,
                            showsSaved = showsSaved,
                            version = currentNoteId?.let { versionCounts[it] ?: 1 },
                            isDark = isDark,
                            onRename = {
                                AnalyticsEvents.logButtonClick("rename_note", HOME_SCREEN)
                                showingRename = true
                            },
                            onVersions = {
                                AnalyticsEvents.logButtonClick("version_history_footer", HOME_SCREEN)
                                showingVersions = true
                            }
                        )
                    }
                }
            }
        }

        // MARK: - Presentations

        AnimatedVisibility(
            visible = showingVersions,
            enter = slideInVertically(initialOffsetY = { it }) + fadeIn(),
            exit = slideOutVertically(targetOffsetY = { it }) + fadeOut()
        ) {
            // The note the history was opened for, kept while the sheet slides away.
            val noteId = remember { currentNoteId }
            if (noteId != null) {
                NoteVersionsView(
                    noteId = noteId,
                    settingsService = settingsService,
                    onDismiss = { showingVersions = false }
                )
            }
        }

        AnimatedVisibility(
            visible = showingSettings,
            enter = slideInVertically(initialOffsetY = { it }) + fadeIn(),
            exit = slideOutVertically(targetOffsetY = { it }) + fadeOut()
        ) {
            SettingsView(
                settingsService = settingsService,
                notifications = notifications,
                walkthrough = walkthrough,
                onDismiss = { showingSettings = false }
            )
        }

        AnimatedVisibility(
            visible = showingTimer,
            enter = slideInVertically(initialOffsetY = { it }) + fadeIn(),
            exit = slideOutVertically(targetOffsetY = { it }) + fadeOut()
        ) {
            TimerSheet(
                settingsService = settingsService,
                onDismiss = { showingTimer = false }
            )
        }

        AnimatedVisibility(
            visible = showingTeleprompter,
            enter = slideInVertically(initialOffsetY = { it }) + fadeIn(),
            exit = slideOutVertically(targetOffsetY = { it }) + fadeOut()
        ) {
            val content = remember(notes) { TeleprompterParser.parseNotes(notes) }
            // The script it was opened on, kept while it slides away.
            val openScriptId = remember { scriptId }
            TeleprompterView(
                content = content,
                settings = settings,
                scriptId = openScriptId,
                title = currentNote?.title ?: stringResource(R.string.new_script),
                onDismiss = {
                    showingTeleprompter = false
                    // Anything recorded while it was open is a take now.
                    scope.launch { takesLibrary.reload() }
                    // After Voice Control, the reader is asked how it went, in
                    // place of the review prompt, so it's one question at a time.
                    if (VoiceFeedback.pending == null) requestReviewIfEarned()
                }
            )
        }

        AnimatedVisibility(
            visible = showingCards,
            enter = slideInVertically(initialOffsetY = { it }) + fadeIn(),
            exit = slideOutVertically(targetOffsetY = { it }) + fadeOut()
        ) {
            // The deck as it was opened: edits wait for the next time it's read.
            val deck = remember { cards }
            val openScriptId = remember { scriptId }
            CueCardsView(
                cards = deck,
                settings = settings,
                scriptId = openScriptId,
                title = currentNote?.title ?: stringResource(R.string.new_deck),
                onDismiss = {
                    showingCards = false
                    scope.launch { takesLibrary.reload() }
                }
            )
        }

        AnimatedVisibility(
            visible = showingTakes,
            enter = scaleIn(initialScale = 0.9f) + fadeIn(),
            exit = scaleOut(targetScale = 0.9f) + fadeOut()
        ) {
            TakesView(
                library = takesLibrary,
                onDismiss = { showingTakes = false }
            )
        }

        WalkthroughTips(
            catalog = WalkthroughCatalog(
                HelpPage.writing(settings.scriptMode),
                WalkthroughGuide.editor(
                    WalkthroughGuide.Editor(
                        mode = settings.scriptMode,
                        hasText = hasNotes,
                        hasCardHandle = isCardsMode && CueCards.editableCards(notes).size > 1,
                        showsSuggestions = hasNotes && showsSuggestions,
                        hasTakes = hasNotes && showsTakes,
                        showsTimer = settings.activeShowsTimer
                    )
                )
            ),
            walkthrough = walkthrough,
            available = !showingSettings && !showingVersions && !showingTeleprompter && !showingCards &&
                !showingTimer && !showingTakes && !isSelectingCards && suggestionMarks == null,
            isWriting = isEditorFocused
        )
    }

    // MARK: - Dialogs

    // Once the teleprompter or the cards have gone, however they were closed.
    val voiceFeedback = VoiceFeedback.pending
    if (voiceFeedback != null && !showingTeleprompter && !showingCards) {
        VoiceFeedbackSheet(metrics = voiceFeedback, isDark = isDark, onDismiss = { VoiceFeedback.pending = null })
    }
    // After a suggestions review, or Help AI once Help has closed.
    val aiFeedback = AIFeedback.pending
    if (aiFeedback != null && voiceFeedback == null) {
        AIFeedbackSheet(experience = aiFeedback, isDark = isDark, onDismiss = { AIFeedback.pending = null })
    }

    val suggestionsAlert = suggestionsUnavailable ?: review.errorMessage
    if (suggestionsAlert != null) {
        ErrorDialog(
            title = stringResource(R.string.suggestions_ai),
            message = suggestionsAlert,
            isDark = isDark,
            onDismiss = {
                AnalyticsEvents.logButtonClick("suggestions_alert_ok", HOME_SCREEN)
                suggestionsUnavailable = null
                review.errorMessage = null
            }
        )
    }

    if (showingSaveDialog) {
        TextFieldDialog(
            title = stringResource(R.string.save_note),
            message = stringResource(R.string.enter_title),
            confirmLabel = stringResource(R.string.save),
            initialValue = "",
            placeholder = stringResource(R.string.note_title),
            isDark = isDark,
            maxLength = SavedNote.TITLE_LIMIT,
            onDismiss = {
                AnalyticsEvents.logButtonClick("save_dialog_cancel", HOME_SCREEN)
                showingSaveDialog = false
            },
            onConfirm = { title ->
                AnalyticsEvents.logButtonClick("save_dialog_save", HOME_SCREEN)
                showingSaveDialog = false
                if (title.isNotBlank()) {
                    scope.launch {
                        if (settingsService.saveCurrentNote(title.trim())) {
                            flashSaved()
                        } else {
                            errorMessage = context.getString(R.string.note_couldnt_be_saved)
                        }
                    }
                }
            }
        )
    }

    if (showingRename && currentNote != null) {
        TextFieldDialog(
            title = stringResource(R.string.rename_script),
            message = null,
            confirmLabel = stringResource(R.string.rename),
            initialValue = currentNote.title,
            placeholder = stringResource(R.string.title),
            isDark = isDark,
            maxLength = SavedNote.TITLE_LIMIT,
            onDismiss = {
                AnalyticsEvents.logButtonClick("rename_dialog_cancel", HOME_SCREEN)
                showingRename = false
            },
            onConfirm = { title ->
                AnalyticsEvents.logButtonClick("rename_dialog_save", HOME_SCREEN)
                showingRename = false
                if (title.isNotBlank()) {
                    scope.launch {
                        if (!settingsService.updateNote(currentNote.id, title = title.trim())) {
                            errorMessage = context.getString(R.string.note_couldnt_be_renamed)
                        }
                    }
                }
            }
        )
    }

    errorMessage?.let { message ->
        ErrorDialog(message = message, isDark = isDark) {
            AnalyticsEvents.logButtonClick("editor_error_ok", HOME_SCREEN)
            errorMessage = null
        }
    }
}

/**
 * The script's title, whether it has changes to save, and the saved one's
 * version, in small text on one line at the bottom edge, below the controls.
 * The title is cut short after 20 characters. "Saved" for a moment after
 * saving. The title opens to be renamed, the version its history.
 */
@Composable
private fun StatusFooter(
    note: SavedNote?,
    isCardsMode: Boolean,
    isUnsaved: Boolean,
    showsSaved: Boolean,
    version: Int?,
    isDark: Boolean,
    onRename: () -> Unit,
    onVersions: () -> Unit,
    modifier: Modifier = Modifier
) {
    val title = note?.title ?: stringResource(if (isCardsMode) R.string.new_deck else R.string.new_script)
    // Kept short, so the version beside it always has room.
    val shown = if (title.length > FOOTER_TITLE_LIMIT) title.take(FOOTER_TITLE_LIMIT).trim() + "…" else title
    val state = when {
        isUnsaved -> stringResource(R.string.unsaved)
        showsSaved -> stringResource(R.string.saved)
        else -> null
    }
    val versionText = version?.let { stringResource(R.string.version_number, it) }
    val details = listOfNotNull(state, versionText).joinToString(" · ")
    val renames = stringResource(R.string.renames_the_script)
    val opensHistory = stringResource(R.string.opens_version_history)
    val color = AppColors.textSecondary(isDark)

    Row(
        modifier = modifier
            .height(STATUS_HEIGHT)
            .padding(horizontal = 24.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            text = shown,
            fontSize = 11.sp,
            color = color,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier
                .weight(1f, fill = false)
                .then(
                    if (note != null) {
                        Modifier
                            .clickableWithoutRipple(onRename)
                            .semantics { onClick(label = renames, action = null) }
                    } else {
                        Modifier
                    }
                )
        )
        if (details.isNotEmpty()) {
            Text(
                text = " · $details",
                fontSize = 11.sp,
                color = color,
                maxLines = 1,
                modifier = if (versionText != null) {
                    Modifier
                        .clickableWithoutRipple(onVersions)
                        .semantics { onClick(label = opensHistory, action = null) }
                } else {
                    Modifier
                }
            )
        }
    }
}

/**
 * The timer's length, or that none is set, with its clock drawn in the color it
 * starts in. Opens the timer.
 */
@Composable
private fun TimerButton(settings: TeleprompterSettings, isDark: Boolean, onClick: () -> Unit) {
    val duration = settings.activeTimerDurationSeconds
    val timerDescription = if (duration > 0) {
        stringResource(R.string.timer_description, formatTimer(duration))
    } else {
        stringResource(R.string.timer_not_set)
    }
    Row(
        modifier = Modifier
            .height(CONTROLS_ROW_HEIGHT)
            .glassed(Capsule, isDark)
            .clickableWithoutRipple(onClick)
            .semantics {
                contentDescription = timerDescription
            }
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Icon(
            imageVector = Icons.Filled.Timer,
            contentDescription = null,
            tint = if (duration > 0) {
                AppColors.timer(TimerStage.NORMAL, isDark)
            } else {
                AppColors.textSecondary(isDark)
            },
            modifier = Modifier.size(18.dp)
        )
        Text(
            text = if (duration > 0) formatTimer(duration) else stringResource(R.string.no_timer),
            fontSize = 15.sp,
            fontWeight = FontWeight.SemiBold,
            fontFamily = if (duration > 0) FontFamily.Monospace else null,
            color = AppColors.textPrimary(isDark)
        )
    }
}

/** Play, for the teleprompter and for a deck alike. */
@Composable
private fun StartButton(isCardsMode: Boolean, isEnabled: Boolean, isDark: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val onGreen = if (isDark) Color.Black else Color.White
    val label = stringResource(if (isCardsMode) R.string.open_cards else R.string.start_teleprompter)
    Box(
        modifier = modifier
            .size(CONTROLS_ROW_HEIGHT)
            .alpha(if (isEnabled) 1f else 0.4f)
            .glassed(CircleShape, isDark, tint = AppColors.green(isDark))
            .clickableWithoutRipple { if (isEnabled) onClick() }
            .semantics { contentDescription = label },
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = Icons.Filled.PlayArrow,
            contentDescription = null,
            tint = onGreen,
            modifier = Modifier.size(24.dp)
        )
    }
}

/**
 * Notes editor with live syntax highlighting for `[…]` cues, and the
 * placeholder that says how to write one.
 */
@Composable
fun NotesEditorView(
    text: String,
    onTextChange: (String) -> Unit,
    isFocused: Boolean,
    onFocusChange: (Boolean) -> Unit,
    controller: CueEditorController,
    cueColor: Color,
    isDark: Boolean,
    fontSize: TextUnit,
    bottomOverlayHeight: Dp,
    /** Suggestions being reviewed, shown in the script. */
    suggestionMarks: SuggestionMarks? = null,
    modifier: Modifier = Modifier
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .scriptEdgeFade(isDark = isDark, top = CUE_EDITOR_EDGE_FADE, bottom = EDITOR_BOTTOM_FADE)
    ) {
        if (text.isEmpty()) {
            // Set on the editor's own font and insets, so the first line sits
            // exactly where the caret waiting in front of it does.
            Text(
                text = stringResource(R.string.script_placeholder),
                fontSize = fontSize,
                fontWeight = FontWeight.Medium,
                color = AppColors.textSecondary(isDark).copy(alpha = 0.6f),
                modifier = Modifier
                    .padding(horizontal = 20.dp)
                    .padding(top = CUE_EDITOR_EDGE_FADE)
            )
        }

        CueTextEditor(
            text = text,
            onTextChange = onTextChange,
            isFocused = isFocused,
            onFocusChange = onFocusChange,
            controller = controller,
            cueColor = cueColor,
            isDark = isDark,
            fontSize = fontSize,
            bottomOverlayHeight = bottomOverlayHeight,
            suggestionMarks = suggestionMarks
        )
    }
}

private val CARD_EDITOR_CORNER_RADIUS = 22.dp

/** The first card starts below the top fade, never inside it. */
private val CARDS_TOP_FADE = 20.dp

/** A card being written, kept by an identity of its own while its text changes. */
private data class EditableCard(val id: Long, val text: String)

/** The deck before and after cards were moved. */
private data class CardMove(val before: String, val after: String)

/**
 * Cards mode's editor: every card its own page, written on separately, with a
 * button below the last one to start another. A swipe removes a card.
 *
 * The deck is stored as one script with a separator between cards; the
 * separators are only ever written here, never shown.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun CardsEditorView(
    text: String,
    onTextChange: (String) -> Unit,
    isFocused: Boolean,
    onFocusChange: (Boolean) -> Unit,
    controller: CueEditorController,
    cueColor: Color,
    isDark: Boolean,
    fontSize: TextUnit,
    /** The characters a card holds before the rest is marked. */
    cardLimit: Int,
    /** Room kept clear below the last card for what floats over the list. */
    bottomInset: Dp,
    /** What starts a new card as it's typed or pasted. */
    split: CardSplit,
    /**
     * Cards are being picked, to remove them together. A tap picks a card
     * instead of writing in it.
     */
    isSelecting: Boolean,
    onSelectingChange: (Boolean) -> Unit,
    /** The cards picked so far, removed from the top bar once confirmed here. */
    selection: Set<Long>,
    onSelectionChange: (Set<Long>) -> Unit,
    confirmingRemoval: Boolean,
    onConfirmingRemovalChange: (Boolean) -> Unit,
    /**
     * Suggestions being reviewed, shown in the cards they're on. The deck
     * can't be changed meanwhile, other than by taking one.
     */
    suggestionMarks: SuggestionMarks? = null,
    /** The deck before and after cards were moved, so the move can be undone. */
    onMoveWritten: (before: String, after: String) -> Unit = { _, _ -> },
    walkthrough: Walkthrough? = null,
    modifier: Modifier = Modifier
) {
    val isReviewing = suggestionMarks != null
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    var nextId by remember { mutableLongStateOf(0L) }
    val haptics = LocalHapticFeedback.current

    fun editable(texts: List<String>): List<EditableCard> =
        texts.map { EditableCard(nextId++, it) }

    var cards by remember { mutableStateOf(editable(CueCards.editableCards(text))) }
    /**
     * The script last written from `cards`, so an edit made here isn't read back
     * in as a whole new deck.
     */
    var writtenText by remember { mutableStateOf(text) }
    var focusedCard by remember { mutableStateOf<Long?>(null) }
    /** Where the caret starts in a card made by a split, by card. */
    val carets = remember { mutableStateMapOf<Long, Int>() }

    LaunchedEffect(text) {
        if (text != writtenText) {
            val texts = CueCards.editableCards(text)
            cards = if (isReviewing && texts.size == cards.size) {
                // A suggestion taken in: the same cards, one of them changed.
                cards.zip(texts) { card, new -> card.copy(text = new) }
            } else {
                // The cards are new, and none of them picked.
                onSelectionChange(emptySet())
                editable(texts)
            }
            writtenText = text
        }
    }

    LaunchedEffect(isReviewing) {
        if (isReviewing) focusedCard = null
    }

    /** Where each card starts in the deck's script, as `CueCards.script` writes it. */
    val cardStarts = remember(cards) {
        var location = 0
        cards.map { card -> location.also { location += card.text.length + CueCards.SEPARATOR_TAG.length + 2 } }
    }

    LaunchedEffect(isSelecting) {
        if (isSelecting) focusedCard = null
    }

    LaunchedEffect(focusedCard) {
        val hasFocus = focusedCard != null
        if (isFocused != hasFocus) onFocusChange(hasFocus)
    }

    LaunchedEffect(isFocused) {
        if (!isFocused) {
            focusedCard = null
        } else if (focusedCard == null) {
            focusedCard = cards.lastOrNull()?.id
        }
    }

    fun writeScript() {
        val script = CueCards.script(cards.map { it.text })
        writtenText = script
        if (text != script) onTextChange(script)
    }

    /**
     * Start writing in a new card after the last, or in the last one if it hasn't
     * been written in yet.
     */
    fun addCard() {
        val last = cards.lastOrNull()
        if (last == null || last.text.isNotBlank()) {
            val card = EditableCard(nextId++, "")
            cards = cards + card
            writeScript()
            focusedCard = card.id
        } else {
            focusedCard = last.id
        }
        scope.launch { listState.animateScrollToItem(cards.size) }
    }

    /**
     * Take a card out of the deck. The last one left is emptied instead, so there
     * is always a card to write in.
     */
    fun remove(id: Long) {
        if (focusedCard == id) focusedCard = null
        cards = if (cards.size == 1) editable(listOf("")) else cards.filter { it.id != id }
        writeScript()
    }

    val allSelected = cards.isNotEmpty() && cards.all { it.id in selection }

    fun toggleSelection(id: Long) {
        onSelectionChange(if (id in selection) selection - id else selection + id)
    }

    /** Starts picking cards with this one, as holding it does. Only ever adds. */
    fun startSelecting(id: Long) {
        haptics.performHapticFeedback(HapticFeedbackType.LongPress)
        if (!isSelecting) AnalyticsEvents.logButtonClick("select_cards_long_press", "home")
        onSelectionChange(selection + id)
        onSelectingChange(true)
    }
    val hasWords = cards.any { it.text.isNotBlank() }

    /**
     * Takes the picked cards out of the deck. With none left, an empty one
     * stays, so there is always a card to write in.
     */
    fun removeSelected() {
        val removing = selection
        cards = cards.filter { it.id !in removing }.ifEmpty { editable(listOf("")) }
        writeScript()
        onSelectingChange(false)
    }

    /** Write in a card, from a place in its text, and bring it into view. */
    fun focus(id: Long, at: Int) {
        carets[id] = maxOf(at, 0)
        focusedCard = id
        val index = cards.indexOfFirst { it.id == id }
        if (index >= 0) scope.launch { listState.animateScrollToItem(index) }
    }

    /**
     * A card's new text. A [separator] pasted or typed in starts a new card
     * there and then, not only once the script is opened again. So does
     * whatever was chosen to start one.
     */
    fun change(id: Long, newText: String) {
        val position = cards.indexOfFirst { it.id == id }
        if (position == -1 || cards[position].text == newText) return
        val old = CueCards.normalizingLineBreaks(cards[position].text)
        val new = CueCards.normalizingLineBreaks(newText)
        var pieces = CardSplitting.pieces(new, CardSplitting.breaks(new, old, split))
        if (split != CardSplit.MANUAL && pieces.size > 1) {
            // No empty cards from blank lines at the start; one at the end is
            // the next card, which return begins.
            pieces = pieces.dropLast(1).filter { !it.isBlank } + pieces.last()
        }
        if (pieces.size <= 1) {
            cards = cards.toMutableList().also { it[position] = it[position].copy(text = newText) }
            writeScript()
            return
        }
        val added = editable(pieces.drop(1).map { it.text })
        cards = cards.toMutableList().also {
            it[position] = it[position].copy(text = pieces.first().text)
            it.addAll(position + 1, added)
        }
        writeScript()
        // Writing goes on where the caret was: after what was added.
        val end = CardSplitting.editedSpan(old, new).end
        val written = pieces.indexOfLast { it.span.start <= end }.takeIf { it >= 0 } ?: (pieces.size - 1)
        if (written > 0) {
            focus(added[written - 1].id, minOf(end - pieces[written].span.start, pieces[written].span.length))
        }
    }

    /**
     * Cut a card in two at `location`, and go on in the second. With nothing
     * after the caret that's an empty card, and with nothing before it, the
     * empty one goes ahead of this one.
     */
    fun splitCard(id: Long, location: Int) {
        val index = cards.indexOfFirst { it.id == id }
        if (index == -1) return
        val (before, after) = CardSplitting.splitting(cards[index].text, location)
        when {
            // It's an empty card already.
            before.isBlank() && after.isBlank() -> return
            after.isBlank() -> {
                val next = cards.getOrNull(index + 1)
                if (next != null && next.text.isBlank()) {
                    focus(next.id, 0)
                    return
                }
                val card = EditableCard(nextId++, "")
                cards = cards.toMutableList().also { it.add(index + 1, card) }
                writeScript()
                focus(card.id, 0)
            }
            before.isBlank() -> {
                val card = EditableCard(nextId++, "")
                cards = cards.toMutableList().also { it.add(index, card) }
                writeScript()
                focus(card.id, 0)
            }
            else -> {
                val card = EditableCard(nextId++, after)
                cards = cards.toMutableList().also {
                    it[index] = it[index].copy(text = before)
                    it.add(index + 1, card)
                }
                writeScript()
                focus(card.id, 0)
            }
        }
    }

    // MARK: Moving cards

    /** There's somewhere to move a card to, and nothing else going on. */
    val canReorder = cards.size > 1 && !isSelecting && !isReviewing
    var draggedId by remember { mutableStateOf<Long?>(null) }
    /** Where the moving card's summary is, from the top of the list. */
    var dragTop by remember { mutableFloatStateOf(0f) }
    var orderBeforeMove by remember { mutableStateOf<List<Long>>(emptyList()) }
    var lastSwap by remember { mutableLongStateOf(0L) }
    var summaryHeight by remember { mutableIntStateOf(0) }
    val density = LocalDensity.current

    /** Keep the order the cards are in now, to be undone. */
    fun writeMove() {
        val before = text
        writeScript()
        val after = CueCards.script(cards.map { it.text })
        if (after != before) onMoveWritten(before, after)
    }

    fun beginMove(id: Long, top: Float) {
        AnalyticsEvents.logButtonClick("move_card", "home")
        focusedCard = null
        orderBeforeMove = cards.map { it.id }
        draggedId = id
        dragTop = top
    }

    /** Swap the moving card with a neighbour once its middle has passed theirs. */
    fun settleMove() {
        val id = draggedId ?: return
        val now = System.currentTimeMillis()
        // A moment between swaps, so one drag doesn't flick it past several.
        if (now - lastSwap < 120) return
        val index = cards.indexOfFirst { it.id == id }
        if (index == -1) return
        val items = listState.layoutInfo.visibleItemsInfo
        val middle = dragTop + summaryHeight / 2f
        val above = items.firstOrNull { it.key == cards.getOrNull(index - 1)?.id }
        val below = items.firstOrNull { it.key == cards.getOrNull(index + 1)?.id }
        val target = when {
            above != null && middle < above.offset + above.size / 2f -> index - 1
            below != null && middle > below.offset + below.size / 2f -> index + 1
            else -> return
        }
        cards = cards.toMutableList().also { it.add(target, it.removeAt(index)) }
        lastSwap = now
    }

    fun endMove() {
        if (draggedId != null && cards.map { it.id } != orderBeforeMove) writeMove()
        draggedId = null
    }

    /** One place up or down, for TalkBack. */
    fun moveCard(id: Long, by: Int) {
        val index = cards.indexOfFirst { it.id == id }
        if (index == -1 || index + by !in cards.indices) return
        AnalyticsEvents.logButtonClick("move_card_accessibility", "home")
        cards = cards.toMutableList().also { it.add(index + by, it.removeAt(index)) }
        writeMove()
    }

    // Near the top or bottom, the list scrolls on under the moving card.
    LaunchedEffect(draggedId) {
        if (draggedId == null) return@LaunchedEffect
        val zone = with(density) { 70.dp.toPx() }
        val speed = with(density) { 700.dp.toPx() }
        val covered = with(density) { (bottomInset + 16.dp).toPx() }
        var last = withFrameNanos { it }
        while (draggedId != null) {
            val frame = withFrameNanos { it }
            val seconds = (frame - last) / 1e9f
            last = frame
            val height = listState.layoutInfo.viewportSize.height.toFloat()
            val bottom = height - covered
            val distance = when {
                dragTop < zone -> -speed * seconds * (1 - (dragTop / zone).coerceIn(0f, 1f))
                dragTop + summaryHeight > bottom - zone ->
                    speed * seconds * ((dragTop + summaryHeight - (bottom - zone)) / zone).coerceIn(0f, 1f)
                else -> 0f
            }
            if (distance != 0f) {
                listState.scrollBy(distance)
                settleMove()
            }
        }
    }

    if (confirmingRemoval) {
        ConfirmDialog(
            title = stringResource(R.string.remove_selected_cards_title),
            message = "",
            confirmLabel = stringResource(R.string.remove_cards),
            isDark = isDark,
            onDismiss = { onConfirmingRemovalChange(false) },
            onConfirm = {
                onConfirmingRemovalChange(false)
                AnalyticsEvents.logButtonClick(
                    "remove_selected_cards", "home", mapOf("count" to selection.size.toString())
                )
                removeSelected()
            }
        )
    }

    /** Room the buttons for picking cards take at the bottom. */
    val listBottom = if (isSelecting) maxOf(bottomInset, SELECTION_BAR_ROOM) else bottomInset

    Box(modifier = modifier.fillMaxSize()) {
        LazyColumn(
            state = listState,
            contentPadding = PaddingValues(top = CARDS_TOP_FADE, bottom = listBottom + 16.dp),
            modifier = Modifier
                .fillMaxSize()
                .imePadding()
                // The bottom fade reaches up past what floats over the list, so a card
                // is gone before it passes behind the controls or the cue bar.
                .scriptEdgeFade(isDark = isDark, top = CARDS_TOP_FADE, bottom = listBottom)
        ) {
            itemsIndexed(cards, key = { _, card -> card.id }) { index, card ->
                val dismissState = rememberSwipeToDismissBoxState(
                    confirmValueChange = { value ->
                        if (value == SwipeToDismissBoxValue.EndToStart && !isSelecting && !isReviewing) {
                            AnalyticsEvents.logButtonClick("remove_card", "home")
                            remove(card.id)
                            true
                        } else {
                            false
                        }
                    }
                )

                SwipeToDismissBox(
                    state = dismissState,
                    enableDismissFromStartToEnd = false,
                    enableDismissFromEndToStart = !isSelecting && !isReviewing,
                    backgroundContent = {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .clip(RoundedCornerShape(CARD_EDITOR_CORNER_RADIUS))
                                .background(AppColors.red(isDark))
                                .padding(horizontal = 20.dp),
                            contentAlignment = Alignment.CenterEnd
                        ) {
                            Text(text = stringResource(R.string.remove), color = Color.White, fontWeight = FontWeight.SemiBold)
                        }
                    },
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp)
                ) {
                    CardEditorRow(
                        card = card,
                        number = index + 1,
                        isFocused = focusedCard == card.id,
                        onFocusChange = { focused ->
                            if (focused) {
                                focusedCard = card.id
                            } else if (focusedCard == card.id) {
                                focusedCard = null
                            }
                        },
                        onTextChange = { newText -> change(card.id, newText) },
                        onSplit = { location -> splitCard(card.id, location) },
                        initialCaret = carets[card.id],
                        controller = controller,
                        cueColor = cueColor,
                        isDark = isDark,
                        fontSize = fontSize,
                        cardLimit = cardLimit,
                        isSelecting = isSelecting,
                        isSelected = isSelecting && card.id in selection,
                        onToggleSelection = { toggleSelection(card.id) },
                        // Not in the card being written in, where holding the
                        // text selects it.
                        canPick = hasWords && !isReviewing && focusedCard != card.id,
                        onPick = { startSelecting(card.id) },
                        // Every card gets marks while reviewing, none or some,
                        // so none can be typed in.
                        suggestionMarks = suggestionMarks?.let { marks ->
                            val start = cardStarts.getOrElse(index) { 0 }
                            marks.within(start, start + card.text.length)
                        },
                        canReorder = canReorder,
                        isMoving = draggedId == card.id,
                        canMoveUp = index > 0,
                        canMoveDown = index < cards.size - 1,
                        onMoveBy = { by -> moveCard(card.id, by) },
                        onMoveStart = { handleTop ->
                            val item = listState.layoutInfo.visibleItemsInfo.firstOrNull { it.key == card.id }
                            beginMove(card.id, (item?.offset ?: 0) + handleTop)
                        },
                        onMoveDrag = { delta ->
                            dragTop += delta
                            settleMove()
                        },
                        onMoveEnd = ::endMove,
                        walkthrough = walkthrough.takeIf { index == 0 },
                        modifier = Modifier.walkthroughSpot(WalkthroughSpot.CARD, walkthrough.takeIf { index == 0 })
                    )
                }
            }

            item(key = "new-card") {
                val outline = AppColors.textSecondary(isDark).copy(alpha = 0.35f)
                Row(
                    modifier = Modifier
                        .padding(horizontal = 20.dp, vertical = 8.dp)
                        .fillMaxWidth()
                        .height(52.dp)
                        .drawBehind {
                            val radius = CARD_EDITOR_CORNER_RADIUS.toPx()
                            drawRoundRect(
                                color = outline,
                                cornerRadius = CornerRadius(radius, radius),
                                style = Stroke(
                                    width = 1.dp.toPx(),
                                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 6.dp.toPx()))
                                )
                            )
                        }
                        .alpha(if (isSelecting || isReviewing) 0.4f else 1f)
                        .clickableWithoutRipple {
                            if (isSelecting || isReviewing) return@clickableWithoutRipple
                            AnalyticsEvents.logButtonClick("insert_card", "home")
                            addCard()
                        },
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally)
                ) {
                    Icon(
                        imageVector = Icons.Filled.Add,
                        contentDescription = null,
                        tint = AppColors.textPrimary(isDark),
                        modifier = Modifier.walkthroughSpot(WalkthroughSpot.NEW_CARD, walkthrough).size(16.dp)
                    )
                    Text(
                        text = stringResource(R.string.create_new_card),
                        fontSize = 15.sp,
                        fontWeight = FontWeight.SemiBold,
                        color = AppColors.textPrimary(isDark)
                    )
                }
            }
        }

        // The card being moved, following the finger.
        val moving = cards.firstOrNull { it.id == draggedId }
        if (moving != null) {
            DraggedCard(
                card = moving,
                number = cards.indexOf(moving) + 1,
                cueColor = cueColor,
                isDark = isDark,
                fontSize = fontSize,
                modifier = Modifier
                    .padding(horizontal = 20.dp)
                    .offset { IntOffset(0, dragTop.roundToInt()) }
                    .onSizeChanged { summaryHeight = it.height }
            )
        }

        // Done and Select All, in place of the editor's own controls.
        AnimatedVisibility(
            visible = isSelecting,
            enter = slideInVertically(initialOffsetY = { it }) + fadeIn(),
            exit = slideOutVertically(targetOffsetY = { it }) + fadeOut(),
            modifier = Modifier.align(Alignment.BottomCenter)
        ) {
            Row(
                modifier = Modifier
                    .widthIn(max = 680.dp)
                    .fillMaxWidth()
                    .padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 30.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                SelectionBarButton(text = stringResource(R.string.done), color = AppColors.textPrimary(isDark), isDark = isDark) {
                    AnalyticsEvents.logButtonClick("select_cards_done", "home")
                    onSelectingChange(false)
                }
                Spacer(modifier = Modifier.weight(1f))
                SelectionBarButton(
                    text = stringResource(if (allSelected) R.string.deselect_all else R.string.select_all),
                    color = AppColors.textPrimary(isDark),
                    isDark = isDark
                ) {
                    AnalyticsEvents.logButtonClick(if (allSelected) "deselect_all_cards" else "select_all_cards", "home")
                    onSelectionChange(if (allSelected) emptySet() else cards.map { it.id }.toSet())
                }
            }
        }
    }
}

/** Room the buttons for picking cards take at the bottom. */
private val SELECTION_BAR_ROOM = 52.dp + 12.dp + 30.dp

/** One of Select Cards' buttons, on a capsule of glass. */
@Composable
private fun SelectionBarButton(
    text: String,
    color: Color,
    isDark: Boolean,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .height(52.dp)
            .glassed(Capsule, isDark)
            .clickableWithoutRipple(onClick)
            .semantics { role = Role.Button }
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(text = text, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, color = color, maxLines = 1)
    }
}

@Composable
private fun CardEditorRow(
    card: EditableCard,
    number: Int,
    isFocused: Boolean,
    onFocusChange: (Boolean) -> Unit,
    onTextChange: (String) -> Unit,
    onSplit: (Int) -> Unit,
    initialCaret: Int?,
    controller: CueEditorController,
    cueColor: Color,
    isDark: Boolean,
    fontSize: TextUnit,
    cardLimit: Int,
    isSelecting: Boolean,
    isSelected: Boolean,
    onToggleSelection: () -> Unit,
    /** Holding the card starts picking cards, with this one picked. */
    canPick: Boolean,
    onPick: () -> Unit,
    suggestionMarks: SuggestionMarks? = null,
    /** The handle shows, to drag the card somewhere else. */
    canReorder: Boolean = false,
    /** It's being moved: only a faint place for it is left here. */
    isMoving: Boolean = false,
    canMoveUp: Boolean = false,
    canMoveDown: Boolean = false,
    onMoveBy: (Int) -> Unit = {},
    /** The handle was taken hold of, this far down the card. */
    onMoveStart: (Float) -> Unit = {},
    onMoveDrag: (Float) -> Unit = {},
    onMoveEnd: () -> Unit = {},
    walkthrough: Walkthrough? = null,
    modifier: Modifier = Modifier
) {
    val measure = remember(card.text, cardLimit) { CueCards.measure(card.text, cardLimit) }
    val moveUp = stringResource(R.string.move_up)
    val moveDown = stringResource(R.string.move_down)
    val selectLabel = stringResource(R.string.select)
    val deselectLabel = stringResource(R.string.deselect)
    val isOver = measure.overflow != null
    // The count only shows once a card is getting close to full.
    val showsCount = measure.length * 5 >= cardLimit * 4
    val secondary = AppColors.textSecondary(isDark)
    val shape = RoundedCornerShape(CARD_EDITOR_CORNER_RADIUS)
    val viewConfiguration = LocalViewConfiguration.current
    // Where holding the card picks it, its text mustn't be selected as well.
    val withoutLongPress = remember(viewConfiguration) {
        object : ViewConfiguration by viewConfiguration {
            override val longPressTimeoutMillis: Long get() = Int.MAX_VALUE.toLong()
        }
    }

    Box(modifier = modifier.alpha(if (isMoving) 0.3f else 1f)) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .onHold(enabled = canPick, onHold = onPick)
            .clip(shape)
            .background(cardBackground(isDark))
            .border(
                width = if (isSelected) 2.dp else if (isOver) 1.dp else 0.7.dp,
                color = when {
                    isSelected -> AppColors.green(isDark)
                    isOver -> AppColors.red(isDark).copy(alpha = 0.6f)
                    else -> secondary.copy(alpha = 0.2f)
                },
                shape = shape
            )
            // A tap on the card around the text still starts writing in it,
            // and while picking, picks it.
            .clickableWithoutRipple {
                when {
                    isSelecting -> onToggleSelection()
                    suggestionMarks == null -> onFocusChange(true)
                }
            }
            .semantics {
                if (isSelecting) {
                    selected = isSelected
                    customActions = listOf(
                        CustomAccessibilityAction(if (isSelected) deselectLabel else selectLabel) {
                            onToggleSelection()
                            true
                        }
                    )
                } else {
                    customActions = buildList {
                        if (canPick) add(CustomAccessibilityAction(selectLabel) { onPick(); true })
                        if (canReorder && canMoveUp) add(CustomAccessibilityAction(moveUp) { onMoveBy(-1); true })
                        if (canReorder && canMoveDown) add(CustomAccessibilityAction(moveDown) { onMoveBy(1); true })
                    }
                }
            }
            .padding(18.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Row(
            modifier = Modifier.semantics(mergeDescendants = true) {},
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (isSelecting) {
                Icon(
                    imageVector = if (isSelected) Icons.Filled.CheckCircle else Icons.Outlined.Circle,
                    contentDescription = null,
                    tint = if (isSelected) AppColors.green(isDark) else secondary,
                    modifier = Modifier
                        .padding(end = 8.dp)
                        .size(18.dp)
                )
            }
            Text(
                text = stringResource(R.string.card_number, number),
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = secondary
            )
            Spacer(modifier = Modifier.weight(1f))
            if (showsCount) {
                Text(
                    text = "${measure.length}/$cardLimit",
                    fontSize = 12.sp,
                    fontWeight = FontWeight.SemiBold,
                    fontFamily = FontFamily.Monospace,
                    color = if (isOver) AppColors.red(isDark) else secondary,
                    // Clear of the handle.
                    modifier = Modifier.padding(end = if (canReorder) 26.dp else 0.dp)
                )
            }
        }

        Box(modifier = Modifier.heightIn(min = with(LocalDensity.current) { (fontSize * 3).toDp() })) {
            if (card.text.isEmpty()) {
                // The first card explains the deck. Later ones only ask for the
                // next thought, since by then it's clear what a card is.
                Text(
                    text = if (number == 1) {
                        stringResource(R.string.first_card_hint)
                    } else {
                        stringResource(R.string.next_card_placeholder)
                    },
                    fontSize = fontSize,
                    fontWeight = FontWeight.Medium,
                    color = secondary.copy(alpha = 0.6f)
                )
            }

            CompositionLocalProvider(
                LocalViewConfiguration provides if (canPick || isSelecting) withoutLongPress else viewConfiguration
            ) {
                CueTextEditor(
                    text = card.text,
                    onTextChange = onTextChange,
                    isFocused = isFocused,
                    onFocusChange = onFocusChange,
                    controller = controller,
                    cueColor = cueColor,
                    isDark = isDark,
                    fontSize = fontSize,
                    cardLimit = cardLimit,
                    growsWithText = true,
                    suggestionMarks = suggestionMarks,
                    initialCaret = initialCaret,
                    onSplitAtCaret = onSplit
                )
            }
            // While picking, a tap anywhere on the card picks it.
            if (isSelecting) {
                Box(
                    modifier = Modifier
                        .matchParentSize()
                        .clickableWithoutRipple(onToggleSelection)
                )
            }
        }
    }

    if (canReorder) {
        CardHandle(
            isDark = isDark,
            onStart = onMoveStart,
            onDrag = onMoveDrag,
            onEnd = onMoveEnd,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(top = 2.dp, end = 6.dp)
                .walkthroughSpot(WalkthroughSpot.CARD_HANDLE, walkthrough)
        )
    }
    }
}

/** The ≡ at a card's top right, to drag it somewhere else in the deck. */
@Composable
private fun CardHandle(
    isDark: Boolean,
    onStart: (Float) -> Unit,
    onDrag: (Float) -> Unit,
    onEnd: () -> Unit,
    modifier: Modifier = Modifier
) {
    val start by rememberUpdatedState(onStart)
    val drag by rememberUpdatedState(onDrag)
    val end by rememberUpdatedState(onEnd)
    var top by remember { mutableFloatStateOf(0f) }
    Box(
        modifier = modifier
            .size(44.dp)
            .onGloballyPositioned { top = it.positionInParent().y }
            .pointerInput(Unit) {
                detectDragGestures(
                    onDragStart = { offset -> start(top + offset.y - 30.dp.toPx()) },
                    onDragEnd = { end() },
                    onDragCancel = { end() }
                ) { change, amount ->
                    change.consume()
                    drag(amount.y)
                }
            }
            // TalkBack moves it with the card's own Move Up and Move Down.
            .clearAndSetSemantics {},
        contentAlignment = Alignment.Center
    ) {
        Icon(
            imageVector = Icons.Filled.DragHandle,
            contentDescription = null,
            tint = AppColors.textSecondary(isDark),
            modifier = Modifier.size(20.dp)
        )
    }
}

/** The first lines of a card, as it looks while it's being moved. */
@Composable
private fun DraggedCard(
    card: EditableCard,
    number: Int,
    cueColor: Color,
    isDark: Boolean,
    fontSize: TextUnit,
    modifier: Modifier = Modifier
) {
    val shape = RoundedCornerShape(CARD_EDITOR_CORNER_RADIUS)
    val secondary = AppColors.textSecondary(isDark)
    val summary = remember(card.text, cueColor, isDark, fontSize, CurrentTheme.theme) {
        CueCards.runs(card.text.trim()).annotated(
            primary = AppColors.textPrimary(isDark),
            cue = cueColor,
            cueFontSize = fontSize
        )
    }
    Box(
        modifier = modifier
            .fillMaxWidth()
            .shadow(12.dp, shape)
            .clip(shape)
            .background(cardBackground(isDark))
            .border(0.7.dp, secondary.copy(alpha = 0.35f), shape)
            .padding(18.dp)
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(
                text = stringResource(R.string.card_number, number),
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                color = secondary
            )
            Text(
                text = summary,
                fontSize = fontSize,
                fontWeight = FontWeight.Medium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.heightIn(min = with(LocalDensity.current) { (fontSize * 2.6f).toDp() })
            )
        }
        Icon(
            imageVector = Icons.Filled.DragHandle,
            contentDescription = null,
            tint = secondary,
            modifier = Modifier
                .align(Alignment.TopEnd)
                .offset(x = 10.dp, y = (-10).dp)
                .size(20.dp)
        )
    }
}

/**
 * Does `onHold` once a finger has rested on this for as long as a long press.
 * It sees the touch before what's inside does, and takes the rest of it, so
 * letting go isn't a tap. Moving away, as a scroll or a swipe, calls it off.
 */
@Composable
private fun Modifier.onHold(enabled: Boolean, onHold: () -> Unit): Modifier {
    val isEnabled by rememberUpdatedState(enabled)
    val held by rememberUpdatedState(onHold)
    // Not started over as `enabled` changes, which holding itself does.
    return pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            if (!isEnabled) return@awaitEachGesture
            val wasLetGo = withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                while (true) {
                    val event = awaitPointerEvent(PointerEventPass.Initial)
                    val change = event.changes.singleOrNull() ?: break
                    if (!change.pressed || (change.position - down.position).getDistance() > viewConfiguration.touchSlop) break
                }
                true
            }
            if (wasLetGo != null || !isEnabled) return@awaitEachGesture
            held()
            do {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                event.changes.forEach { it.consume() }
            } while (event.changes.any { it.pressed })
        }
    }
}

/** The activity behind a composable's context, for the Play review flow. */
internal fun Context.findActivity(): Activity? {
    var context = this
    while (context is ContextWrapper) {
        if (context is Activity) return context
        context = context.baseContext
    }
    return null
}

