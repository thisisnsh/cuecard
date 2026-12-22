package com.thisisnsh.cuecard.android.views

import android.content.Context
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.firebase.analytics.ktx.analytics
import com.google.firebase.analytics.logEvent
import com.google.firebase.ktx.Firebase
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.LocalIsDarkTheme
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.models.ScriptMode
import com.thisisnsh.cuecard.android.services.WhatsNewService
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

// Add a spot and a step to introduce a feature on its screen, and mark its
// view with `walkthroughSpot`.

/** A control or area a tip points at. The key is saved, so it has to stay the same. */
enum class WalkthroughSpot(val key: String) {
    MODE_MENU("modeMenu"), STORAGE_TIP("storageTip"), COLLECTIONS("collections"), SCRIPTS("scripts"),
    SEARCH("search"), NEW_SCRIPT("newScript"),
    SCRIPT("script"), CARD("card"), CARD_HANDLE("cardHandle"), NEW_CARD("newCard"),
    CUE_BUTTON("cueButton"), SAMPLE_TEXT("sampleText"), SUGGESTIONS("suggestions"), TAKES("takes"),
    TIMER("timer"), PLAY("play"), STATUS("status"),
    READING_AREA("readingArea"), READING_GUIDE("readingGuide"), PLAYBACK("playback"),
    FLOATING_WINDOW("floatingWindow"), ANCHORS("anchors"),
    TOP_CARD("topCard"), VOICE_CONTROL("voiceControl"),
    OPTIONS("options"), SETTINGS("settings"), REPLAY_TIPS("replayTips");

    /** Shown only while writing, when the keyboard and its bar are up. */
    val isOnCueBar: Boolean get() = this == CUE_BUTTON

    /** A big area: the tip points at its top rather than its middle. */
    val isContentArea: Boolean
        get() = this == SCRIPT || this == SCRIPTS || this == READING_AREA || this == CARD || this == TOP_CARD
}

/** One tip: what it points at, and what it says. */
data class WalkthroughStep(
    val spot: WalkthroughSpot,
    @StringRes val title: Int,
    @StringRes val detail: Int,
    /** The names of the settings that go with it, as their rows show them. */
    val settings: List<Int> = emptyList(),
    /** Increase this when a changed feature needs to be introduced again. */
    val revision: Int = 1
)

/** A screen's tips, in order. */
data class WalkthroughCatalog(val page: HelpPage, val steps: List<WalkthroughStep>) {
    fun key(step: WalkthroughStep): String = "${page.rawValue}|${step.spot.key}|${step.revision}"
}

object WalkthroughGuide {
    fun library(showsStorageTip: Boolean, hasCollections: Boolean, hasScripts: Boolean): List<WalkthroughStep> = buildList {
        add(WalkthroughStep(WalkthroughSpot.MODE_MENU, R.string.tip_mode_menu_title, R.string.tip_mode_menu_detail))
        if (showsStorageTip) {
            add(WalkthroughStep(WalkthroughSpot.STORAGE_TIP, R.string.tip_storage_title, R.string.tip_storage_detail))
        }
        if (hasCollections) {
            add(WalkthroughStep(WalkthroughSpot.COLLECTIONS, R.string.tip_collections_title, R.string.tip_collections_detail))
        }
        if (hasScripts) {
            add(WalkthroughStep(WalkthroughSpot.SCRIPTS, R.string.tip_scripts_title, R.string.tip_scripts_detail))
        }
        add(WalkthroughStep(WalkthroughSpot.SEARCH, R.string.tip_search_title, R.string.tip_search_detail))
        add(WalkthroughStep(WalkthroughSpot.NEW_SCRIPT, R.string.tip_new_script_title, R.string.tip_new_script_detail))
        add(WalkthroughStep(WalkthroughSpot.OPTIONS, R.string.tip_options_title, R.string.tip_library_options_detail))
        add(WalkthroughStep(WalkthroughSpot.SETTINGS, R.string.settings, R.string.tip_library_settings_detail))
        add(replayTips)
    }

    /** What the editor is showing besides what's always there. */
    data class Editor(
        val mode: ScriptMode,
        val hasText: Boolean = false,
        val hasCardHandle: Boolean = false,
        val showsSuggestions: Boolean = false,
        val hasTakes: Boolean = false,
        val showsTimer: Boolean = false
    )

    fun editor(editor: Editor): List<WalkthroughStep> = buildList {
        val isCards = editor.mode == ScriptMode.CARDS
        if (isCards) {
            add(WalkthroughStep(WalkthroughSpot.CARD, R.string.tip_card_title, R.string.tip_card_detail,
                settings = listOf(R.string.editor_text_size)))
            if (editor.hasCardHandle) {
                add(WalkthroughStep(WalkthroughSpot.CARD_HANDLE, R.string.tip_card_handle_title, R.string.tip_card_handle_detail))
            }
            add(WalkthroughStep(WalkthroughSpot.NEW_CARD, R.string.create_new_card, R.string.tip_new_card_detail,
                settings = listOf(R.string.start_a_new_card)))
        } else {
            add(WalkthroughStep(WalkthroughSpot.SCRIPT, R.string.tip_script_title, R.string.tip_script_detail,
                settings = listOf(R.string.editor_text_size)))
        }

        add(WalkthroughStep(WalkthroughSpot.CUE_BUTTON, R.string.tip_cue_bar_title,
            if (isCards) R.string.tip_cue_bar_cards_detail else R.string.tip_cue_bar_detail))

        if (editor.showsSuggestions) {
            add(WalkthroughStep(WalkthroughSpot.SUGGESTIONS, R.string.suggestions_ai, R.string.tip_suggestions_detail))
        }
        if (editor.hasTakes) {
            add(WalkthroughStep(WalkthroughSpot.TAKES, R.string.tip_takes_title, R.string.tip_takes_detail))
        }
        if (editor.hasText) {
            if (editor.showsTimer) {
                add(WalkthroughStep(WalkthroughSpot.TIMER, R.string.tip_timer_title,
                    if (isCards) R.string.tip_timer_cards_detail else R.string.tip_timer_detail,
                    settings = listOf(R.string.show_timer)))
            }
            add(WalkthroughStep(WalkthroughSpot.PLAY, R.string.tip_play_title,
                if (isCards) R.string.tip_play_cards_detail else R.string.tip_play_detail))
        } else {
            add(WalkthroughStep(WalkthroughSpot.SAMPLE_TEXT, R.string.add_sample_text, R.string.tip_sample_text_detail))
        }

        add(WalkthroughStep(WalkthroughSpot.STATUS, R.string.tip_status_title, R.string.tip_status_detail))
        add(WalkthroughStep(WalkthroughSpot.OPTIONS, R.string.tip_options_title,
            if (isCards) R.string.tip_editor_options_cards_detail else R.string.tip_editor_options_detail))
        add(WalkthroughStep(WalkthroughSpot.SETTINGS, R.string.settings,
            if (isCards) R.string.tip_editor_settings_cards_detail else R.string.tip_editor_settings_detail))
        add(replayTips)
    }

    fun teleprompter(showsGuide: Boolean, showsFloatingWindow: Boolean, hasAnchors: Boolean): List<WalkthroughStep> = buildList {
        add(WalkthroughStep(WalkthroughSpot.READING_AREA, R.string.tip_reading_area_title, R.string.tip_reading_area_detail,
            settings = listOf(R.string.viewer_text_size, R.string.margins)))
        if (showsGuide) {
            add(WalkthroughStep(WalkthroughSpot.READING_GUIDE, R.string.tip_reading_guide_title, R.string.tip_reading_guide_detail,
                settings = listOf(R.string.reading_guide_line)))
        }
        add(WalkthroughStep(WalkthroughSpot.PLAYBACK, R.string.tip_playback_title, R.string.tip_playback_detail,
            settings = listOf(R.string.scroll_speed)))
        if (showsFloatingWindow) {
            add(WalkthroughStep(WalkthroughSpot.FLOATING_WINDOW, R.string.tip_floating_window_title, R.string.tip_floating_window_detail,
                settings = listOf(R.string.floating_window_layout)))
        }
        if (hasAnchors) {
            add(WalkthroughStep(WalkthroughSpot.ANCHORS, R.string.tip_anchors_title, R.string.tip_anchors_detail))
        }
        add(WalkthroughStep(WalkthroughSpot.VOICE_CONTROL, R.string.voice_control, R.string.tip_voice_control_detail))
        add(recordingOptions)
        add(WalkthroughStep(WalkthroughSpot.SETTINGS, R.string.settings, R.string.tip_teleprompter_settings_detail))
        add(replayTips)
    }

    fun cards(): List<WalkthroughStep> = listOf(
        WalkthroughStep(WalkthroughSpot.TOP_CARD, R.string.tip_top_card_title, R.string.tip_top_card_detail,
            settings = listOf(R.string.viewer_text_size, R.string.margins)),
        WalkthroughStep(WalkthroughSpot.VOICE_CONTROL, R.string.voice_control, R.string.tip_voice_control_cards_detail),
        recordingOptions,
        WalkthroughStep(WalkthroughSpot.SETTINGS, R.string.settings, R.string.tip_cards_settings_detail),
        replayTips
    )

    /** The last tip on every screen. */
    private val replayTips = WalkthroughStep(WalkthroughSpot.REPLAY_TIPS, R.string.tip_replay_title, R.string.tip_replay_detail)

    private val recordingOptions = WalkthroughStep(WalkthroughSpot.OPTIONS, R.string.recording_options, R.string.tip_recording_options_detail)
}

/**
 * Tips are remembered one by one, by screen and feature rather than by the
 * translated title. A new feature needs only a new tip to be shown once.
 */
object WalkthroughProgress {
    private const val PREFS = "walkthrough"
    private const val SEEN_KEY = "walkthrough_seen_tips"

    private var seen: MutableSet<String>? = null

    private fun seen(context: Context): MutableSet<String> = seen ?: context
        .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        .getStringSet(SEEN_KEY, emptySet())!!.toMutableSet()
        .also { seen = it }

    fun hasSeen(context: Context, step: WalkthroughStep, catalog: WalkthroughCatalog): Boolean =
        catalog.key(step) in seen(context)

    /** True the first time it's shown. */
    fun didShow(context: Context, step: WalkthroughStep, catalog: WalkthroughCatalog): Boolean {
        val seen = seen(context)
        if (!seen.add(catalog.key(step))) return false
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putStringSet(SEEN_KEY, seen.toSet()).apply()
        return true
    }
}

/**
 * Where the controls on one screen are, so a tip can point at them, and
 * whether Settings asked for its tips again.
 */
class Walkthrough {
    internal val frames = mutableStateMapOf<Any, Pair<WalkthroughSpot, Rect>>()
    var replayRequested by mutableStateOf(false)
        private set

    fun requestReplay() {
        replayRequested = true
    }

    internal fun consumeReplay() {
        replayRequested = false
    }

    /** Where `spot` is in `viewport`, both in the window: the most of it there is to see. */
    internal fun anchor(spot: WalkthroughSpot, viewport: Rect, maxContentHeight: Float): Rect? {
        val visible = Rect(0f, 0f, viewport.width, viewport.height)
        val best = frames.values
            .filter { it.first == spot }
            .map { it.second.translate(-viewport.left, -viewport.top).intersect(visible) }
            .filter { it.width > 4 && it.height > 4 }
            .maxWithOrNull(compareBy<Rect> { it.width * it.height }.thenByDescending { it.top })
            ?: return null
        return if (spot.isContentArea) best.copy(bottom = best.top + minOf(best.height, maxContentHeight)) else best
    }
}

@Composable
fun rememberWalkthrough(): Walkthrough = remember { Walkthrough() }

/** Marks what a tip about `spot` points at. */
fun Modifier.walkthroughSpot(spot: WalkthroughSpot, walkthrough: Walkthrough?): Modifier =
    if (walkthrough == null) this else composed {
        val id = remember { Any() }
        DisposableEffect(walkthrough) { onDispose { walkthrough.frames.remove(id) } }
        onGloballyPositioned { coordinates ->
            if (coordinates.isAttached) walkthrough.frames[id] = spot to coordinates.boundsInWindow()
        }
    }

/**
 * A screen's tips, over the whole of it: the ones not seen yet a moment after
 * it opens, or all of them when Settings asks. Tips about the bar above the
 * keyboard only show while writing, and the rest only while not.
 */
@Composable
fun WalkthroughTips(
    catalog: WalkthroughCatalog,
    walkthrough: Walkthrough,
    available: Boolean,
    isWriting: Boolean = false,
    allowsAutomatic: Boolean = true
) {
    val context = LocalContext.current
    val whatsNewShowing by remember { WhatsNewService.getInstance(context).isPresented }.collectAsState()
    val visit = if (available && !whatsNewShowing) Visit(catalog.page, isWriting) else null
    var shownVisits by remember { mutableStateOf(setOf<Visit>()) }
    val queues = remember { mutableStateMapOf<Visit, Queue>() }

    val presentation = when {
        visit == null -> null
        walkthrough.replayRequested -> Presentation(visit, replay = true)
        !allowsAutomatic || visit in shownVisits -> null
        else -> Presentation(visit, replay = false)
    }

    val latestCatalog by androidx.compose.runtime.rememberUpdatedState(catalog)
    LaunchedEffect(presentation) {
        val shown = presentation ?: return@LaunchedEffect
        // Let navigation, the keyboard or a closing sheet finish.
        delay(650)
        val catalogNow = latestCatalog
        val steps = if (shown.replay) catalogNow.steps else catalogNow.steps.filter { step ->
            step.spot.isOnCueBar == isWriting && !WalkthroughProgress.hasSeen(context, step, catalogNow)
        }
        queues[shown.visit] = Queue(steps)
        shownVisits = shownVisits + shown.visit
        if (shown.replay) walkthrough.consumeReplay()
    }

    DisposableEffect(Unit) {
        onDispose {
            shownVisits = emptySet()
            queues.clear()
        }
    }

    val queue = visit?.let { queues[it] } ?: return
    val step = queue.steps.getOrNull(queue.index) ?: return

    LaunchedEffect(step) {
        if (WalkthroughProgress.didShow(context, step, catalog)) {
            Firebase.analytics.logEvent("walkthrough_tip_shown") {
                param("screen_name", catalog.page.rawValue)
                param("tip", step.spot.key)
            }
        }
    }

    TipOverlay(
        step = step,
        walkthrough = walkthrough,
        number = queue.index + 1,
        count = queue.steps.size,
        previous = if (queue.index > 0) {
            {
                AnalyticsEvents.logButtonClick("walkthrough_previous", catalog.page.rawValue)
                queues[visit] = queue.copy(index = queue.index - 1)
            }
        } else null,
        next = if (queue.index + 1 < queue.steps.size) {
            {
                AnalyticsEvents.logButtonClick("walkthrough_next", catalog.page.rawValue)
                queues[visit] = queue.copy(index = queue.index + 1)
            }
        } else null,
        close = {
            AnalyticsEvents.logButtonClick("walkthrough_close", catalog.page.rawValue)
            queues.remove(visit)
        }
    )
}

private data class Visit(val page: HelpPage, val isWriting: Boolean)

private data class Queue(val steps: List<WalkthroughStep>, val index: Int = 0)

private data class Presentation(val visit: Visit, val replay: Boolean)

private val TIP_INSET = 12.dp
private val TIP_GAP = 13.dp
private val TIP_ARROW_HEIGHT = 10.dp
private val TIP_MAX_WIDTH = 288.dp

/** A tip in a bubble, with an arrow at what it's about, above or below it. */
@Composable
private fun TipOverlay(
    step: WalkthroughStep,
    walkthrough: Walkthrough,
    number: Int,
    count: Int,
    previous: (() -> Unit)?,
    next: (() -> Unit)?,
    close: () -> Unit
) {
    val isDark = LocalIsDarkTheme.current
    val density = LocalDensity.current
    var viewport by remember { mutableStateOf<Rect?>(null) }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .onGloballyPositioned { viewport = it.boundsInWindow() }
    ) {
        val room = viewport ?: return@Box
        val placement = with(density) {
            val anchor = walkthrough.anchor(step.spot, room, maxContentHeight = 44.dp.toPx())
            val candidate = TipPlacement(room.size, anchor, this)
            // With no room either way, the tip shows at the top, pointing at nothing.
            if (candidate.maxHeight >= 110.dp.toPx()) candidate else TipPlacement(room.size, null, this)
        }
        val arrowPx = with(density) { TIP_ARROW_HEIGHT.toPx() }
        val shape = remember(placement.arrowX, placement.pointsDown, placement.anchor) {
            TipBubbleShape(placement.arrowX, placement.pointsDown, arrowPx)
        }

        Layout(
            content = {
                Box(
                    modifier = Modifier
                        .shadow(9.dp, shape, ambientColor = Color.Black, spotColor = Color.Black)
                        .background(AppColors.card(isDark), shape)
                        .padding(
                            top = if (placement.anchor != null && !placement.pointsDown) TIP_ARROW_HEIGHT else 0.dp,
                            bottom = if (placement.pointsDown) TIP_ARROW_HEIGHT else 0.dp
                        )
                ) {
                    TipCard(step, number, count, previous, next, close, isDark)
                }
            }
        ) { measurables, constraints ->
            val width = placement.width.roundToInt()
            val maxHeight = (placement.maxHeight + arrowPx).roundToInt().coerceAtLeast(0)
            val card = measurables.first().measure(Constraints(minWidth = width, maxWidth = width, maxHeight = maxHeight))
            layout(constraints.maxWidth, constraints.maxHeight) {
                val top = when {
                    placement.anchor == null -> placement.inset
                    placement.pointsDown -> placement.above - card.height
                    else -> placement.below - arrowPx
                }
                card.place(placement.leading.roundToInt(), top.roundToInt())
            }
        }
    }
}

/** Where a tip goes in `room`, pointing at `anchor`. In pixels. */
private class TipPlacement(room: Size, val anchor: Rect?, density: Density) {
    val inset = with(density) { TIP_INSET.toPx() }
    private val gap = with(density) { TIP_GAP.toPx() }
    val above = minOf(room.height - inset, (anchor?.top ?: 0f) - gap)
    val below = maxOf(inset, (anchor?.bottom ?: 0f) + gap)
    val pointsDown = anchor != null && above > room.height - below
    val maxHeight = if (anchor == null) maxOf(0f, room.height - 2 * inset) else maxOf(0f, above - inset, room.height - below - inset)
    val width = maxOf(0f, minOf(with(density) { TIP_MAX_WIDTH.toPx() }, room.width - 2 * inset))
    val leading = if (anchor == null) inset else minOf(maxOf(inset, anchor.center.x - width / 2), room.width - width - inset)
    val arrowX: Float? = anchor?.let { minOf(maxOf(with(density) { 18.dp.toPx() }, it.center.x - leading), width - with(density) { 18.dp.toPx() }) }
}

/** A rounded card with room for its arrow, above or below, inside its bounds. */
private class TipBubbleShape(private val arrowX: Float?, private val pointsDown: Boolean, private val arrowHeight: Float) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val radius = with(density) { 18.dp.toPx() }
        val halfWidth = with(density) { 9.dp.toPx() }
        val top = if (arrowX != null && !pointsDown) arrowHeight else 0f
        val bottom = if (pointsDown) size.height - arrowHeight else size.height
        val path = Path().apply {
            addRoundRect(RoundRect(Rect(0f, top, size.width, bottom), CornerRadius(radius)))
            if (arrowX != null) {
                // Overlapping the body a little, so the two share a seam.
                if (pointsDown) {
                    moveTo(arrowX - halfWidth, bottom - 1)
                    lineTo(arrowX + halfWidth, bottom - 1)
                    lineTo(arrowX, size.height)
                } else {
                    moveTo(arrowX - halfWidth, top + 1)
                    lineTo(arrowX + halfWidth, top + 1)
                    lineTo(arrowX, 0f)
                }
                close()
            }
        }
        return Outline.Generic(path)
    }
}

@Composable
private fun TipCard(
    step: WalkthroughStep,
    number: Int,
    count: Int,
    previous: (() -> Unit)?,
    next: (() -> Unit)?,
    close: () -> Unit,
    isDark: Boolean
) {
    Box {
        Column {
            // A long title wraps under itself, clear of the close button.
            Text(
                text = stringResource(step.title),
                fontSize = 17.sp,
                fontWeight = FontWeight.SemiBold,
                color = AppColors.textPrimary(isDark),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 14.dp, start = 16.dp, end = 48.dp)
                    .semantics { heading() }
            )
            Column(
                modifier = Modifier
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState())
                    .padding(top = 6.dp, start = 16.dp, end = 16.dp)
            ) {
                Text(text = stringResource(step.detail), fontSize = 15.sp, color = AppColors.textPrimary(isDark))
                if (step.settings.isNotEmpty()) {
                    val names = listFormatted(step.settings.map { stringResource(it) })
                    Text(
                        text = stringResource(R.string.tip_in_settings, names),
                        fontSize = 12.sp,
                        color = AppColors.textSecondary(isDark),
                        modifier = Modifier.padding(top = 6.dp)
                    )
                }
            }
            if (count > 1) {
                // The count on the left, then the arrows on the right. Both
                // arrows stay, dimmed at either end, so neither moves.
                val progress = stringResource(R.string.tip_progress, number, count)
                Row(
                    modifier = Modifier.padding(start = 16.dp, end = 4.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        text = "$number/$count",
                        fontSize = 12.sp,
                        color = AppColors.textSecondary(isDark),
                        modifier = Modifier.semantics { contentDescription = progress }
                    )
                    Spacer(modifier = Modifier.weight(1f))
                    TipArrow(Icons.AutoMirrored.Filled.KeyboardArrowLeft, stringResource(R.string.previous_tip), previous, isDark)
                    TipArrow(Icons.AutoMirrored.Filled.KeyboardArrowRight, stringResource(R.string.next_tip), next, isDark)
                }
            } else {
                Spacer(modifier = Modifier.height(14.dp))
            }
        }

        val dismiss = stringResource(R.string.dismiss_tip)
        Box(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(top = 2.dp, end = 4.dp)
                .size(44.dp)
                .clickableWithoutRipple(close)
                .semantics { contentDescription = dismiss },
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Filled.Close, contentDescription = null, tint = AppColors.textSecondary(isDark), modifier = Modifier.size(16.dp))
        }
    }
}

@Composable
private fun TipArrow(icon: ImageVector, label: String, action: (() -> Unit)?, isDark: Boolean) {
    Box(
        modifier = Modifier
            .size(44.dp)
            .alpha(if (action == null) 0.3f else 1f)
            .clickableWithoutRipple { action?.invoke() }
            .semantics {
                contentDescription = label
                if (action == null) disabled()
            },
        contentAlignment = Alignment.Center
    ) {
        Icon(icon, contentDescription = null, tint = AppColors.green(isDark), modifier = Modifier.size(24.dp))
    }
}

/** "A, B and C", in the app's language. */
@Composable
private fun listFormatted(items: List<String>): String = when (items.size) {
    0 -> ""
    1 -> items[0]
    else -> stringResource(R.string.list_and, items.dropLast(1).joinToString(", "), items.last())
}
