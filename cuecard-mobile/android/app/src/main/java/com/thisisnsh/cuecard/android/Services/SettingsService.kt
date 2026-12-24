package com.thisisnsh.cuecard.android.services

import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.AppStrings
import androidx.annotation.StringRes
import android.content.Context
import android.os.Build
import android.view.accessibility.AccessibilityManager
import android.content.res.Resources
import android.net.Uri
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.doublePreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.floatPreferencesKey
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.models.CueCards
import com.thisisnsh.cuecard.android.models.AppTheme
import com.thisisnsh.cuecard.android.models.CardSplit
import com.thisisnsh.cuecard.android.models.CurrentTheme
import com.thisisnsh.cuecard.android.models.ScriptFile
import com.thisisnsh.cuecard.android.models.ScriptMode
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import com.thisisnsh.cuecard.android.models.TimerStyle
import com.thisisnsh.cuecard.android.views.LibraryText
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.IOException
import java.util.UUID
import kotlin.math.roundToInt

private val Context.dataStore: DataStore<Preferences> by preferencesDataStore(name = "cuecard_settings")

/** Which side of the theme the app shows: light, dark, or whichever the phone is. */
@Serializable
enum class ThemePreference(val rawValue: String) {
    SYSTEM("System"),
    LIGHT("Light"),
    DARK("Dark");

    /** The name Settings shows. The raw value is what's saved, so it stays English. */
    val displayName: String
        get() = AppStrings.get(
            when (this) {
                SYSTEM -> R.string.theme_system
                LIGHT -> R.string.theme_light
                DARK -> R.string.theme_dark
            }
        )

    companion object {
        fun fromString(value: String): ThemePreference =
            entries.find { it.rawValue == value } ?: SYSTEM
    }
}

/**
 * The Small / Medium / Large text sizes settings used to be saved as. Only read,
 * to carry an older choice over to the size it stood for.
 */
private enum class LegacyFontSizePreset(val displayName: String, val fontSize: Int, val pipFontSize: Int) {
    SMALL("Small", 20, 12),
    MEDIUM("Medium", 28, 16),
    LARGE("Large", 40, 22);

    companion object {
        fun fromString(value: String?): LegacyFontSizePreset? =
            entries.find { it.displayName == value }
    }
}

/**
 * Overlay dimension ratio presets. `displayName` is what's saved, so it stays
 * the bare ratio; `label` is what Settings shows.
 */
@Serializable
enum class OverlayAspectRatio(val displayName: String, @StringRes private val labelRes: Int, val ratio: Float) {
    RATIO_16X9("16:9", R.string.ratio_16x9, 16f / 9f),
    RATIO_4X3("4:3", R.string.ratio_4x3, 4f / 3f),
    RATIO_1X1("1:1", R.string.ratio_1x1, 1f);

    val label: String get() = AppStrings.get(labelRes)

    companion object {
        fun fromString(value: String): OverlayAspectRatio =
            entries.find { it.displayName == value } ?: TeleprompterSettings.DEFAULT.overlayAspectRatio
    }
}

/** How the teleprompter sets its lines across the screen. */
@Serializable
enum class TeleprompterTextAlignment(val rawValue: String, @StringRes private val labelRes: Int) {
    /** Follows the script's language, as the teleprompter always has. */
    LEFT("left", R.string.alignment_left),
    CENTER("center", R.string.alignment_center),
    RIGHT("right", R.string.alignment_right);

    /** The name Settings shows. The raw value is what's saved, so it stays English. */
    val displayName: String get() = AppStrings.get(labelRes)

    companion object {
        fun fromString(value: String?): TeleprompterTextAlignment =
            entries.find { it.rawValue == value } ?: TeleprompterSettings.DEFAULT.textAlignment
    }
}

/**
 * How the floating window's page turns with the phone. The window is laid out
 * the way the app in front is, which needn't turn with the phone, so Auto
 * turns the page to stay upright to the reader and the other two say.
 */
@Serializable
enum class FloatingWindowRotation(val rawValue: String, @StringRes private val labelRes: Int) {
    /** Turns the page to how the phone is held. */
    AUTO("auto", R.string.rotation_auto),
    /** Never turns the page: it reads upright on the screen it's over. */
    PORTRAIT("portrait", R.string.rotation_portrait),
    /** Always turns the page to read with the phone sideways. */
    LANDSCAPE("landscape", R.string.rotation_landscape);

    /** The name Settings shows. The raw value is what's saved, so it stays English. */
    val displayName: String get() = AppStrings.get(labelRes)

    companion object {
        fun fromString(value: String?): FloatingWindowRotation =
            entries.find { it.rawValue == value } ?: TeleprompterSettings.DEFAULT.pipRotation
    }
}

/** One of the named sizes a text size setting offers in its menu. */
data class SettingPreset(val label: String, val value: Int)

/**
 * How much bigger text needs to be on this device to look the size it does on a
 * phone. Sizes are designed on a 393-dp-wide phone, and every other screen is
 * measured by its short side, so turning the device doesn't change them.
 */
object ScreenTextScale {
    private const val REFERENCE_WIDTH = 393.0

    /**
     * Grows with the screen, so a line holds about as many words on a tablet as
     * on a phone. What the teleprompter needs, since it's read from a distance.
     */
    val teleprompter: Double by lazy {
        val metrics = Resources.getSystem().displayMetrics
        minOf(metrics.widthPixels, metrics.heightPixels) / metrics.density / REFERENCE_WIDTH
    }

    /**
     * Grows half as fast: the editor is read up close, where a phone's size times
     * two is more than anyone writes in.
     */
    val editor: Double by lazy { 1 + (teleprompter - 1) / 2 }

    fun scaled(size: Int, by: Double): Int = (size * by).roundToInt()

    fun scaled(range: IntRange, by: Double): IntRange =
        scaled(range.first, by)..scaled(range.last, by)

    fun scaled(presets: List<SettingPreset>, by: Double): List<SettingPreset> =
        presets.map { it.copy(value = scaled(it.value, by)) }
}

/**
 * Cards mode's own values for everything it has in common with the
 * teleprompter, so setting one up never changes the other.
 */
@Serializable
data class CardsSettings(
    /** Text size in the cards editor, in sp. */
    val editorFontSize: Int = ScreenTextScale.scaled(16, ScreenTextScale.editor),
    /** Text size on a card being read, in sp. */
    val fontSize: Int = ScreenTextScale.scaled(28, ScreenTextScale.teleprompter),
    val timerMinutes: Int = 1,
    val timerSeconds: Int = 0,
    /** When the cards timer changes color. */
    val timerStyle: TimerStyle = TimerStyle.DEFAULT,
    /** The timer shows while a deck is read, and its button in the editor. */
    val showsTimer: Boolean = true,
    /**
     * What starts a new card, as one is typed or pasted. Nothing does unless
     * it's chosen: a card can hold lines and paragraphs of its own.
     */
    val split: CardSplit = CardSplit.MANUAL,
    /** How far a card being read sits in from each side of the screen, in dp. */
    val margin: Float = MARGIN_RANGE.start,
    /**
     * How far it sits down from the top, and up from the bottom, of the room
     * there is for it, as shares of that room's height.
     */
    val topMargin: Float = 0f,
    val bottomMargin: Float = 0f
) {
    val timerDurationSeconds: Int
        get() = timerMinutes * 60 + timerSeconds

    /** Margins held to what they can be, for settings saved by hand or long ago. */
    fun clamped(): CardsSettings = copy(
        margin = margin.coerceIn(MARGIN_RANGE),
        topMargin = topMargin.coerceIn(0f, 1f),
        bottomMargin = bottomMargin.coerceIn(0f, 1f)
    )

    companion object {
        /** The margins a card is held to. The least is the room it always had. */
        val MARGIN_RANGE = 20f..400f
    }
}

/** Settings for the teleprompter */
@Serializable
data class TeleprompterSettings(
    /** Text size in the script editor, in sp. */
    val editorFontSize: Int = ScreenTextScale.scaled(16, ScreenTextScale.editor),
    /** Text size in the in-app prompter, in sp. */
    val fontSize: Int = ScreenTextScale.scaled(28, ScreenTextScale.teleprompter),
    /** Text size in the floating prompter, in sp. */
    val pipFontSize: Int = 16,
    val overlayAspectRatio: OverlayAspectRatio = OverlayAspectRatio.RATIO_16X9,
    /** How the floating window's page turns with the phone. */
    val pipRotation: FloatingWindowRotation = FloatingWindowRotation.AUTO,
    val scrollSpeed: Double = 1.0,
    /** Scroll speed, in lines of the script as the teleprompter renders them. */
    val linesPerMinute: Int = 34,
    val timerMinutes: Int = 1,
    val timerSeconds: Int = 0,
    /** When the teleprompter's timer changes color. */
    val timerStyle: TimerStyle = TimerStyle.DEFAULT,
    /**
     * The timer shows in the teleprompter and floating window, and its button
     * in the editor.
     */
    val showsTimer: Boolean = true,
    /** Whether the theme's light or dark colors show. */
    val themePreference: ThemePreference = ThemePreference.SYSTEM,
    /** The theme in use, by ID. One that's gone is Default. */
    val themeId: String = "classic",
    /** The themes the user made, in the order they were made. */
    val customThemes: List<AppTheme> = emptyList(),
    val countdownSeconds: Int = 5,
    /** Flips the teleprompter's text left to right, for reading off a mirror. */
    val mirrorsText: Boolean = false,
    /**
     * Turns the teleprompter's text upside down, for a glass that reflects a
     * screen lying the other way up.
     */
    val flipsTextVertically: Boolean = false,
    /**
     * The teleprompter draws a pointer on the reading line, which the reader
     * drags up or down to read wherever suits their eyes.
     */
    val showsReadingGuide: Boolean = true,
    /**
     * Where the reading line sits, as a fraction of the teleprompter's height.
     * As high as the guide goes by default — the teleprompter holds it just
     * below the top fade — so the most of the script is in view under it.
     */
    val readingGuidePosition: Float = 0f,
    /**
     * How far the script sits in from each side of the teleprompter, in dp.
     * The same on both sides, so the lines stay centred on the screen and on
     * a teleprompter's glass.
     */
    val scriptMargin: Float = SCRIPT_MARGIN_RANGE.start,
    /**
     * How far the script stops short of the top and the bottom of the
     * teleprompter, as shares of its height. The floating window, too small
     * for them, has none.
     */
    val scriptTopMargin: Float = 0f,
    val scriptBottomMargin: Float = 0f,
    /** How the teleprompter and floating window set the script's lines. */
    val textAlignment: TeleprompterTextAlignment = TeleprompterTextAlignment.LEFT,
    /**
     * The teleprompter's play and pause start and pause the floating camera's
     * recording, and the camera's own buttons play and pause the script.
     */
    val syncsCamera: Boolean = true,
    /**
     * How strongly the camera's picture shows behind the script, from 0 (not
     * at all: the plain background) to 1 (the picture as it is). Both modes
     * share it, like the camera's recording settings.
     */
    val cameraVisibility: Float = 1f,
    /**
     * How strongly the teleprompter's script shows, from barely to full. Not
     * what's behind it: the background or the camera.
     */
    val textVisibility: Float = 1f,
    /**
     * What the editor writes and the Play button opens. Chosen on the home
     * screen, like the timer.
     */
    val scriptMode: ScriptMode = ScriptMode.TELEPROMPTER,
    /** Cards mode's own text sizes, margins and timer. */
    val cards: CardsSettings = CardsSettings()
) {
    /** Get timer duration in seconds */
    val timerDurationSeconds: Int
        get() = timerMinutes * 60 + timerSeconds

    // MARK: Themes

    /** The theme in use. */
    val theme: AppTheme
        get() = (customThemes + AppTheme.builtIns).firstOrNull { it.id == themeId } ?: AppTheme.classic

    /** Keep a theme the user made, or the changes to it, and use it. */
    fun keeping(theme: AppTheme): TeleprompterSettings {
        val index = customThemes.indexOfFirst { it.id == theme.id }
        val themes = if (index >= 0) customThemes.toMutableList().also { it[index] = theme } else customThemes + theme
        return copy(customThemes = themes, themeId = theme.id)
    }

    fun removingTheme(id: String): TeleprompterSettings = copy(
        customThemes = customThemes.filter { it.id != id },
        themeId = if (themeId == id) "classic" else themeId
    )

    // MARK: Mode's own values

    private val isCards: Boolean
        get() = scriptMode == ScriptMode.CARDS

    /** The editor text size for the mode being written in. */
    val activeEditorFontSize: Int
        get() = if (isCards) cards.editorFontSize else editorFontSize

    /** The timer length, in seconds, for the mode being written in. */
    val activeTimerDurationSeconds: Int
        get() = if (isCards) cards.timerDurationSeconds else timerDurationSeconds

    /** When the timer warns, for the mode being written in. */
    val activeTimerStyle: TimerStyle
        get() = if (isCards) cards.timerStyle else timerStyle

    /** Whether the mode being written in shows its timer. */
    val activeShowsTimer: Boolean
        get() = if (isCards) cards.showsTimer else showsTimer

    fun withActiveEditorFontSize(size: Int): TeleprompterSettings =
        if (isCards) copy(cards = cards.copy(editorFontSize = size)) else copy(editorFontSize = size)

    fun withActiveTimer(minutes: Int, seconds: Int): TeleprompterSettings =
        if (isCards) {
            copy(cards = cards.copy(timerMinutes = minutes, timerSeconds = seconds))
        } else {
            copy(timerMinutes = minutes, timerSeconds = seconds)
        }

    fun withActiveTimerStyle(style: TimerStyle): TeleprompterSettings =
        if (isCards) copy(cards = cards.copy(timerStyle = style)) else copy(timerStyle = style)

    companion object {
        val DEFAULT = TeleprompterSettings()

        /** Scroll speed range (multiplier) */
        val SCROLL_SPEED_RANGE = 0.5..3.0

        /**
         * The margins a dragged margin is held to, in dp. The teleprompter also
         * keeps the script at least 40% of the screen wide, whatever this allows.
         */
        /** The script never goes so faint that it can\'t be found. */
        val TEXT_VISIBILITY_RANGE = 0.1f..1f
        val SCRIPT_MARGIN_RANGE = 24f..400f

        /** The speeds a typed lines-a-minute figure is held to. */
        val LPM_RANGE = 1..300

        /** The countdowns a typed start delay is held to. */
        val COUNTDOWN_RANGE = 0..60

        /** The editor's text sizes a typed size is held to. Sized for this screen, like its presets. */
        val EDITOR_FONT_SIZE_RANGE = ScreenTextScale.scaled(12..40, ScreenTextScale.editor)

        /** The in-app text sizes a typed size is held to. Sized for this screen, like its presets. */
        val FONT_SIZE_RANGE = ScreenTextScale.scaled(16..72, ScreenTextScale.teleprompter)

        /**
         * The floating prompter's text sizes a typed size is held to. The overlay
         * window is about the same size on every device, so these aren't scaled.
         */
        val PIP_FONT_SIZE_RANGE = 10..32

        /**
         * The editor's text sizes offered as presets, around the 16 sp it has
         * always been set in on a phone, and scaled up for bigger screens.
         */
        val EDITOR_FONT_SIZE_PRESETS = ScreenTextScale.scaled(
            listOf(
                SettingPreset("XS", 12),
                SettingPreset("S", 14),
                SettingPreset("M", 16),
                SettingPreset("L", 20),
                SettingPreset("XL", 24)
            ),
            ScreenTextScale.editor
        )

        /**
         * The in-app text sizes offered as presets, as a phone sees them and scaled
         * to this screen. Past 40 sp a phone line holds fewer than three words, so
         * the larger sizes are left to Advanced.
         */
        val FONT_SIZE_PRESETS = ScreenTextScale.scaled(
            listOf(
                SettingPreset("XS", 20),
                SettingPreset("S", 24),
                SettingPreset("M", 28),
                SettingPreset("L", 34),
                SettingPreset("XL", 40)
            ),
            ScreenTextScale.teleprompter
        )

        /**
         * The floating prompter's text sizes offered as presets, spaced like the
         * in-app ones around its own default. Not scaled: see `PIP_FONT_SIZE_RANGE`.
         */
        val PIP_FONT_SIZE_PRESETS = listOf(
            SettingPreset("XS", 12),
            SettingPreset("S", 14),
            SettingPreset("M", 16),
            SettingPreset("L", 19),
            SettingPreset("XL", 22)
        )
    }
}

/** Saved note model */
data class SavedNote(
    val id: String = UUID.randomUUID().toString(),
    val title: String,
    val content: String,
    /** The mode it was written in, and opens back up in. */
    val mode: ScriptMode,
    /** The collection it's in, or null for none. */
    val collection: String? = null,
    val createdAt: Long = System.currentTimeMillis(),
    val updatedAt: Long = System.currentTimeMillis()
) {
    companion object {
        /** The most characters a title is saved with, so it fits on one line of the library. */
        const val TITLE_LIMIT = 40

        /** The title cut down to `TITLE_LIMIT` characters. */
        fun limitedTitle(title: String): String = title.take(TITLE_LIMIT)

        /**
         * The title cut down to `TITLE_LIMIT` characters at the last word that
         * fits, for one saved before there was a limit. One long word is cut
         * where the limit falls.
         */
        fun shortenedTitle(title: String): String {
            if (title.length <= TITLE_LIMIT) return title
            val cut = title.take(TITLE_LIMIT + 1)
            val lastSpace = cut.indexOfLast { it.isWhitespace() }
            val words = if (lastSpace >= 0) cut.substring(0, lastSpace) else cut.take(TITLE_LIMIT)
            val shortened = words.trim { it.isWhitespace() || it.category.name.endsWith("PUNCTUATION") }
            return shortened.ifEmpty { title.take(TITLE_LIMIT) }
        }

        private val idPattern =
            Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")

        /** Whether `id` is the UUID every note is filed under, and nothing else. */
        fun isValidId(id: String): Boolean = idPattern.matches(id)
    }
}

/**
 * Service for persisting user settings using DataStore
 */
class SettingsService(private val context: Context) {

    companion object {
        /** Sample text for teleprompter mode: a short talk about the teleprompter. */
        val DEFAULT_NOTE_TEXT: String get() = AppStrings.get(R.string.sample_script)

        /** Sample text for cards mode: a short talk about cards. */
        val DEFAULT_CARDS_TEXT: String get() = AppStrings.get(R.string.sample_deck)

        /** The samples Add Sample Text put in before the library started with them. */
        private val LEGACY_SAMPLES: Map<ScriptMode, String>
            get() = mapOf(
                ScriptMode.TELEPROMPTER to AppStrings.get(R.string.sample_teleprompter),
                ScriptMode.CARDS to AppStrings.get(R.string.sample_cards)
            )

        fun sampleText(mode: ScriptMode): String = if (mode == ScriptMode.CARDS) DEFAULT_CARDS_TEXT else DEFAULT_NOTE_TEXT

        /** What the sample is called in a new library. */
        fun sampleTitle(mode: ScriptMode): String =
            AppStrings.get(if (mode == ScriptMode.CARDS) R.string.sample_deck_title else R.string.sample_script_title)

        fun isSampleText(text: String, mode: ScriptMode): Boolean =
            text == sampleText(mode) || text == LEGACY_SAMPLES[mode]

        // Preference keys
        private val EDITOR_FONT_SIZE = intPreferencesKey("editor_font_size")
        private val FONT_SIZE = intPreferencesKey("font_size")
        private val PIP_FONT_SIZE = intPreferencesKey("pip_font_size")
        private val OVERLAY_ASPECT_RATIO = stringPreferencesKey("overlay_aspect_ratio")
        private val PIP_ROTATION = stringPreferencesKey("pip_rotation")
        private val TEXT_ALIGNMENT = stringPreferencesKey("text_alignment")
        private val SCROLL_SPEED = doublePreferencesKey("scroll_speed")
        private val LINES_PER_MINUTE = intPreferencesKey("lines_per_minute")
        private val TIMER_MINUTES = intPreferencesKey("timer_minutes")
        private val TIMER_SECONDS = intPreferencesKey("timer_seconds")
        private val TIMER_STYLE = stringPreferencesKey("timer_style")
        private val THEME_PREFERENCE = stringPreferencesKey("theme_preference")
        private val COUNTDOWN_SECONDS = intPreferencesKey("countdown_seconds")
        /** Cue colors were picked before themes. Settings from then start on Default. */
        private val RETIRED_CUE_COLOR = stringPreferencesKey("cue_color")
        private val THEME_ID = stringPreferencesKey("theme_id")
        private val CUSTOM_THEMES = stringPreferencesKey("custom_themes")
        private val SCRIPT_TOP_MARGIN = floatPreferencesKey("script_top_margin")
        private val SCRIPT_BOTTOM_MARGIN = floatPreferencesKey("script_bottom_margin")
        private val SCRIPT_MODE = stringPreferencesKey("script_mode")
        private val MIRRORS_TEXT = booleanPreferencesKey("mirrors_text")
        private val FLIPS_TEXT_VERTICALLY = booleanPreferencesKey("flips_text_vertically")
        private val SHOWS_READING_GUIDE = booleanPreferencesKey("shows_reading_guide")
        private val READING_GUIDE_POSITION = floatPreferencesKey("reading_guide_position")
        private val SCRIPT_MARGIN = floatPreferencesKey("script_margin")
        private val SYNCS_CAMERA = booleanPreferencesKey("syncs_camera")
        private val CAMERA_VISIBILITY = floatPreferencesKey("camera_visibility")
        private val TEXT_VISIBILITY = floatPreferencesKey("text_visibility")
        private val SHOWS_TIMER = booleanPreferencesKey("shows_timer")
        /** Replaced by `CAMERA_VISIBILITY`, with the camera filling the screen. */
        private val RETIRED_SHOWS_TEXT_ABOVE_CAMERA = booleanPreferencesKey("shows_text_above_camera")
        private val CARDS = stringPreferencesKey("cards")
        /** The teleprompter's script. Named from when it was the only one. */
        private val NOTES = stringPreferencesKey("notes")
        private val CARDS_NOTES = stringPreferencesKey("cards_notes")
        private val SAVED_NOTES = stringPreferencesKey("saved_notes")
        /** The teleprompter's open note. Named from when it was the only one. */
        private val CURRENT_NOTE_ID = stringPreferencesKey("current_note_id")
        private val CARDS_NOTE_ID = stringPreferencesKey("cards_note_id")
        private val TELEPROMPTER_DRAFT_ID = stringPreferencesKey("teleprompter_draft_id")
        private val CARDS_DRAFT_ID = stringPreferencesKey("cards_draft_id")
        /** Set once the scripts kept here have had their `[cue …]` tags rewritten to `[…]`. */
        private val BARE_CUES = booleanPreferencesKey("bare_cues")
        /** The library's collections, in the order they were made. */
        private val COLLECTIONS = stringPreferencesKey("collections")
        /** The collection each mode's draft is saved into, where it was started from one. */
        private val TELEPROMPTER_DRAFT_COLLECTION = stringPreferencesKey("teleprompter_draft_collection")
        private val CARDS_DRAFT_COLLECTION = stringPreferencesKey("cards_draft_collection")
        /** Set once titles saved before `SavedNote.TITLE_LIMIT` was 40 have been cut down to it. */
        private val TITLES_LIMITED = booleanPreferencesKey("titles_limited_40")
        /** Set once the collections every library starts with have been made. */
        private val DEFAULT_COLLECTIONS_ADDED = booleanPreferencesKey("default_collections_added")

        /** The collections every library starts with, in the order they're made. */
        val defaultCollections: List<String>
            get() = listOf(
                AppStrings.get(R.string.collection_pitch),
                AppStrings.get(R.string.collection_talks),
                AppStrings.get(R.string.collection_reel),
                AppStrings.get(R.string.collection_shorts)
            )

        /**
         * Speed used to be set in words a minute, back when a highlight ran along
         * the words, and scrolling was a switch rather than a rate. Both keys are
         * only ever read, and only once — see `settingsFrom`.
         */
        private val RETIRED_WORDS_PER_MINUTE = intPreferencesKey("words_per_minute")
        private val RETIRED_AUTO_SCROLL = booleanPreferencesKey("auto_scroll")

        /**
         * Text size used to be one of three presets. Settings saved then carry the
         * preset and no size — see `settingsFrom`.
         */
        private val RETIRED_FONT_SIZE_PRESET = stringPreferencesKey("font_size_preset")
        private val RETIRED_PIP_FONT_SIZE_PRESET = stringPreferencesKey("pip_font_size_preset")

        /** How long a deleted note can be brought back. */
        private const val UNDO_MILLIS = 6_000L
        private const val UNDO_MILLIS_TALKBACK = 20_000L

        @Volatile
        private var instance: SettingsService? = null

        fun getInstance(context: Context): SettingsService {
            return instance ?: synchronized(this) {
                instance ?: SettingsService(context.applicationContext).also { instance = it }
            }
        }
    }

    private val _settings = MutableStateFlow(TeleprompterSettings.DEFAULT)
    val settings: StateFlow<TeleprompterSettings> = _settings.asStateFlow()

    /**
     * Each mode keeps its own script, so switching modes never shows one written
     * for the other. `notes` is the one for the mode the editor is in.
     */
    private var teleprompterNotes = ""
    private var cardsNotes = ""
    private val _notes = MutableStateFlow("")
    val notes: StateFlow<String> = _notes.asStateFlow()

    private val _savedNotes = MutableStateFlow<List<SavedNote>>(emptyList())
    val savedNotes: StateFlow<List<SavedNote>> = _savedNotes.asStateFlow()

    private val noteFolder = NoteFolder(context)
    private val noteVersions = NoteVersions(context)

    /** How many versions each saved note has, for notes that have any. */
    private val _versionCounts = MutableStateFlow<Map<String, Int>>(emptyMap())
    val versionCounts: StateFlow<Map<String, Int>> = _versionCounts.asStateFlow()

    /** Whether saved notes are also kept in a folder the user picked. */
    private val _hasNotesFolder = MutableStateFlow(false)
    val hasNotesFolder: StateFlow<Boolean> = _hasNotesFolder.asStateFlow()

    /** That folder's name, or null while it can't be reached. */
    private val _notesFolderName = MutableStateFlow<String?>(null)
    val notesFolderName: StateFlow<String?> = _notesFolderName.asStateFlow()

    /** Files in the notes folder too large to read, by name. */
    private val _notesFolderOversizedFiles = MutableStateFlow<List<String>>(emptyList())
    val notesFolderOversizedFiles: StateFlow<List<String>> = _notesFolderOversizedFiles.asStateFlow()

    /** Files of deleted notes still in the notes folder, by name. Each sync tries again to delete them. */
    private val _notesFolderUndeletedFiles = MutableStateFlow<List<String>>(emptyList())
    val notesFolderUndeletedFiles: StateFlow<List<String>> = _notesFolderUndeletedFiles.asStateFlow()

    /**
     * Saved notes are written to files off the main thread, so a save and a
     * sync of the notes folder take turns rather than crossing over.
     */
    private val notesLock = Mutex()

    /** Done once the saved notes are read in, which a sync waits for. */
    private val notesLoaded = CompletableDeferred<Unit>()

    /** Deletes for good what wasn't undone, whichever screen is up. */
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** A note just deleted, kept whole until it can't be undone any more. */
    data class DeletedNote(
        val note: SavedNote,
        /**
         * What the editor held, if the note was open there: it may have had
         * changes that weren't saved.
         */
        val openText: String?
    )

    /** The last note deleted, while Undo is offered. */
    private val _recentlyDeleted = MutableStateFlow<DeletedNote?>(null)
    val recentlyDeleted: StateFlow<DeletedNote?> = _recentlyDeleted.asStateFlow()
    private var deletionJob: Job? = null
    /** The note being taken out of the library right now. */
    private var deletingId: String? = null

    /** The saved note open in each mode, and in the one the editor is in. */
    private var teleprompterNoteId: String? = null
    private var cardsNoteId: String? = null
    private val _currentNoteId = MutableStateFlow<String?>(null)
    val currentNoteId: StateFlow<String?> = _currentNoteId.asStateFlow()

    /**
     * The ID each mode's script is saved under once it's saved, so takes
     * recorded while it was still a draft go with the note.
     */
    private val _draftIds = MutableStateFlow<Map<ScriptMode, String>>(emptyMap())
    val draftIds: StateFlow<Map<ScriptMode, String>> = _draftIds.asStateFlow()

    /** The library's collections, in the order they were made. */
    private val _collections = MutableStateFlow<List<String>>(emptyList())
    val collections: StateFlow<List<String>> = _collections.asStateFlow()

    /**
     * Each mode's script, its open note and the collection its draft goes
     * into, whichever mode the editor is in, for the library to show.
     */
    private val _scripts = MutableStateFlow<Map<ScriptMode, String>>(emptyMap())
    val scripts: StateFlow<Map<ScriptMode, String>> = _scripts.asStateFlow()
    private val _noteIds = MutableStateFlow<Map<ScriptMode, String?>>(emptyMap())
    val noteIds: StateFlow<Map<ScriptMode, String?>> = _noteIds.asStateFlow()
    private val _draftCollections = MutableStateFlow<Map<ScriptMode, String?>>(emptyMap())
    val draftCollections: StateFlow<Map<ScriptMode, String?>> = _draftCollections.asStateFlow()

    private val takeStore = TakeStore.getInstance(context)

    private val json = Json { ignoreUnknownKeys = true }

    /**
     * Read the settings out of a preferences snapshot, carrying an older
     * words-a-minute speed over — a line holds about five words at these sizes —
     * and an older text size preset over to the size it drew at.
     */
    private fun settingsFrom(prefs: Preferences): TeleprompterSettings {
        val storedLines = prefs[LINES_PER_MINUTE]
        val retiredWords = prefs[RETIRED_WORDS_PER_MINUTE]

        val linesPerMinute = when {
            storedLines != null -> storedLines
            retiredWords != null -> (retiredWords / 5).coerceIn(
                TeleprompterSettings.LPM_RANGE.first,
                TeleprompterSettings.LPM_RANGE.last
            )
            else -> TeleprompterSettings.DEFAULT.linesPerMinute
        }

        val defaults = TeleprompterSettings.DEFAULT
        val editorFontSize = prefs[EDITOR_FONT_SIZE]?.coerceIn(TeleprompterSettings.EDITOR_FONT_SIZE_RANGE)
            ?: defaults.editorFontSize
        val fontSize = prefs[FONT_SIZE]?.coerceIn(TeleprompterSettings.FONT_SIZE_RANGE)
            ?: LegacyFontSizePreset.fromString(prefs[RETIRED_FONT_SIZE_PRESET])?.fontSize
            ?: defaults.fontSize
        val pipFontSize = prefs[PIP_FONT_SIZE]?.coerceIn(TeleprompterSettings.PIP_FONT_SIZE_RANGE)
            ?: LegacyFontSizePreset.fromString(prefs[RETIRED_PIP_FONT_SIZE_PRESET])?.pipFontSize
            ?: defaults.pipFontSize
        val timerMinutes = prefs[TIMER_MINUTES] ?: 1
        val timerSeconds = prefs[TIMER_SECONDS] ?: 0

        return TeleprompterSettings(
            editorFontSize = editorFontSize,
            fontSize = fontSize,
            pipFontSize = pipFontSize,
            overlayAspectRatio = OverlayAspectRatio.fromString(prefs[OVERLAY_ASPECT_RATIO] ?: TeleprompterSettings.DEFAULT.overlayAspectRatio.displayName),
            pipRotation = FloatingWindowRotation.fromString(prefs[PIP_ROTATION]),
            scrollSpeed = prefs[SCROLL_SPEED] ?: 1.0,
            linesPerMinute = linesPerMinute,
            timerMinutes = timerMinutes,
            timerSeconds = timerSeconds,
            timerStyle = decodeOrNull<TimerStyle>(prefs[TIMER_STYLE]) ?: TimerStyle.DEFAULT,
            showsTimer = prefs[SHOWS_TIMER] ?: defaults.showsTimer,
            themePreference = ThemePreference.fromString(prefs[THEME_PREFERENCE] ?: ThemePreference.SYSTEM.rawValue),
            themeId = prefs[THEME_ID] ?: defaults.themeId,
            // Themes that can't be read aren't worth every other setting.
            customThemes = decodeOrNull<List<AppTheme>>(prefs[CUSTOM_THEMES]) ?: emptyList(),
            countdownSeconds = prefs[COUNTDOWN_SECONDS] ?: 5,
            mirrorsText = prefs[MIRRORS_TEXT] ?: defaults.mirrorsText,
            flipsTextVertically = prefs[FLIPS_TEXT_VERTICALLY] ?: defaults.flipsTextVertically,
            showsReadingGuide = prefs[SHOWS_READING_GUIDE] ?: defaults.showsReadingGuide,
            readingGuidePosition = (prefs[READING_GUIDE_POSITION] ?: defaults.readingGuidePosition).coerceIn(0f, 1f),
            scriptMargin = (prefs[SCRIPT_MARGIN] ?: defaults.scriptMargin).coerceIn(TeleprompterSettings.SCRIPT_MARGIN_RANGE),
            scriptTopMargin = (prefs[SCRIPT_TOP_MARGIN] ?: 0f).coerceIn(0f, 1f),
            scriptBottomMargin = (prefs[SCRIPT_BOTTOM_MARGIN] ?: 0f).coerceIn(0f, 1f),
            textAlignment = TeleprompterTextAlignment.fromString(prefs[TEXT_ALIGNMENT]),
            syncsCamera = prefs[SYNCS_CAMERA] ?: defaults.syncsCamera,
            cameraVisibility = (prefs[CAMERA_VISIBILITY] ?: defaults.cameraVisibility).coerceIn(0f, 1f),
            textVisibility = (prefs[TEXT_VISIBILITY] ?: defaults.textVisibility).coerceIn(TeleprompterSettings.TEXT_VISIBILITY_RANGE),
            scriptMode = ScriptMode.fromString(prefs[SCRIPT_MODE]),
            // From before cards kept their own: start them on what both used.
            cards = cardsFrom(prefs[CARDS]) ?: CardsSettings(
                editorFontSize = editorFontSize,
                fontSize = fontSize,
                timerMinutes = timerMinutes,
                timerSeconds = timerSeconds
            )
        )
    }

    /**
     * The cards' settings, with a blank line starting a card for anyone who
     * turned on Paragraphs Become Cards before there was more than that.
     */
    private fun cardsFrom(value: String?): CardsSettings? {
        val cards = decodeOrNull<CardsSettings>(value) ?: return null
        val saved = runCatching { json.parseToJsonElement(value!!).jsonObject }.getOrNull() ?: return cards.clamped()
        val splitParagraphs = saved["splitsParagraphs"]?.jsonPrimitive?.booleanOrNull == true
        return if ("split" !in saved && splitParagraphs) cards.copy(split = CardSplit.BLANK_LINE).clamped() else cards.clamped()
    }

    private inline fun <reified T> decodeOrNull(value: String?): T? =
        value?.let { runCatching { json.decodeFromString<T>(it) }.getOrNull() }

    /**
     * Load settings from DataStore
     */
    suspend fun loadSettings() {
        val prefs = context.dataStore.data.first()
        val loaded = settingsFrom(prefs)
        _settings.value = loaded
        CurrentTheme.use(loaded.theme)
        teleprompterNotes = prefs[NOTES] ?: ""
        cardsNotes = prefs[CARDS_NOTES] ?: ""
        teleprompterNoteId = prefs[CURRENT_NOTE_ID]
        cardsNoteId = prefs[CARDS_NOTE_ID]
        _draftIds.value = mapOf(
            ScriptMode.TELEPROMPTER to (prefs[TELEPROMPTER_DRAFT_ID] ?: UUID.randomUUID().toString()),
            ScriptMode.CARDS to (prefs[CARDS_DRAFT_ID] ?: UUID.randomUUID().toString())
        )
        if (prefs[TELEPROMPTER_DRAFT_ID] == null || prefs[CARDS_DRAFT_ID] == null) saveDraftIds()
        showScript(loaded.scriptMode)

        prefs[SAVED_NOTES]?.let { jsonStr ->
            try {
                _savedNotes.value = json.decodeFromString<List<SavedNoteJson>>(jsonStr)
                    .map { it.toSavedNote() }
            } catch (e: Exception) {
                _savedNotes.value = emptyList()
            }
        }
        if (prefs[BARE_CUES] != true) rewriteCueTags()
        if (prefs[TITLES_LIMITED] != true) shortenTitles()
        _draftCollections.value = mapOf(
            ScriptMode.TELEPROMPTER to prefs[TELEPROMPTER_DRAFT_COLLECTION],
            ScriptMode.CARDS to prefs[CARDS_DRAFT_COLLECTION]
        )
        // Every collection a note is in is listed, even if the list was lost.
        val collections = (decodeOrNull<List<String>>(prefs[COLLECTIONS]) ?: emptyList()).toMutableList()
        for (collection in _savedNotes.value.mapNotNull { it.collection }) {
            if (!collections.containsCollection(collection)) collections += collection
        }
        // Every library starts with a few collections, made once. Ones deleted
        // after that stay deleted.
        val addsDefaults = prefs[DEFAULT_COLLECTIONS_ADDED] != true
        if (addsDefaults) {
            for (name in defaultCollections) if (!collections.containsCollection(name)) collections += name
        }
        _collections.value = collections
        if (addsDefaults) {
            runCatching {
                context.dataStore.edit {
                    it[COLLECTIONS] = json.encodeToString(collections.toList())
                    it[DEFAULT_COLLECTIONS_ADDED] = true
                }
            }
        }
        _versionCounts.value = withContext(Dispatchers.IO) { noteVersions.counts() }
        removeUnusedImages()
        _hasNotesFolder.value = noteFolder.isChosen
        notesLoaded.complete(Unit)

        // A speed or size carried over from an old setting is written back
        // straight away, so the retired keys are gone before anything else reads them.
        if (prefs[LINES_PER_MINUTE] == null || prefs[FONT_SIZE] == null) {
            saveSettings(loaded)
        }
    }

    /**
     * Cues used to be written `[cue …]`. Bring the drafts and saved notes up to
     * `[…]`, keeping each note's date so nothing looks edited.
     */
    private suspend fun rewriteCueTags() {
        teleprompterNotes = TeleprompterParser.normalizingTags(teleprompterNotes)
        cardsNotes = TeleprompterParser.normalizingTags(cardsNotes)
        _notes.value = if (_settings.value.scriptMode == ScriptMode.CARDS) cardsNotes else teleprompterNotes
        publishModes()
        val rewritten = _savedNotes.value.map { it.copy(content = TeleprompterParser.normalizingTags(it.content)) }
        // Only written back if a note changed, so notes that couldn't be read are left alone.
        val savedNotesJson = if (rewritten != _savedNotes.value) {
            _savedNotes.value = rewritten
            json.encodeToString(rewritten.map { SavedNoteJson.fromSavedNote(it) })
        } else {
            null
        }
        try {
            context.dataStore.edit { prefs ->
                prefs[NOTES] = teleprompterNotes
                prefs[CARDS_NOTES] = cardsNotes
                savedNotesJson?.let { prefs[SAVED_NOTES] = it }
                prefs[BARE_CUES] = true
            }
        } catch (e: IOException) {
            // Tried again on the next launch; the old tags read the same meanwhile.
        }
    }

    /**
     * Titles were once kept to 64 characters. Cut longer ones down to the limit
     * at a word, keeping each note's date so nothing looks edited, and rename
     * their files in the notes folder to match.
     */
    private suspend fun shortenTitles() {
        val notes = _savedNotes.value
        val shortened = notes.map { it.copy(title = SavedNote.shortenedTitle(it.title)) }
        val changed = shortened.filterIndexed { index, note -> note.title != notes[index].title }
        if (changed.isNotEmpty()) {
            if (!persist(shortened)) return
            _savedNotes.value = shortened
            withContext(Dispatchers.IO) { changed.forEach(noteFolder::write) }
        }
        runCatching { context.dataStore.edit { it[TITLES_LIMITED] = true } }
    }

    /**
     * Save settings to DataStore
     */
    suspend fun saveSettings(newSettings: TeleprompterSettings) {
        val modeChanged = newSettings.scriptMode != _settings.value.scriptMode
        _settings.value = newSettings
        CurrentTheme.use(newSettings.theme)
        if (modeChanged) showScript(newSettings.scriptMode)
        context.dataStore.edit { prefs ->
            prefs[EDITOR_FONT_SIZE] = newSettings.editorFontSize
            prefs[FONT_SIZE] = newSettings.fontSize
            prefs[PIP_FONT_SIZE] = newSettings.pipFontSize
            prefs[OVERLAY_ASPECT_RATIO] = newSettings.overlayAspectRatio.displayName
            prefs[PIP_ROTATION] = newSettings.pipRotation.rawValue
            prefs[SCROLL_SPEED] = newSettings.scrollSpeed
            prefs[LINES_PER_MINUTE] = newSettings.linesPerMinute
            prefs[TIMER_MINUTES] = newSettings.timerMinutes
            prefs[TIMER_SECONDS] = newSettings.timerSeconds
            prefs[TIMER_STYLE] = json.encodeToString(newSettings.timerStyle)
            prefs[SHOWS_TIMER] = newSettings.showsTimer
            prefs[THEME_PREFERENCE] = newSettings.themePreference.rawValue
            prefs[COUNTDOWN_SECONDS] = newSettings.countdownSeconds
            prefs[THEME_ID] = newSettings.themeId
            prefs[CUSTOM_THEMES] = json.encodeToString(newSettings.customThemes)
            prefs[SCRIPT_MODE] = newSettings.scriptMode.rawValue
            prefs[MIRRORS_TEXT] = newSettings.mirrorsText
            prefs[FLIPS_TEXT_VERTICALLY] = newSettings.flipsTextVertically
            prefs[SHOWS_READING_GUIDE] = newSettings.showsReadingGuide
            prefs[READING_GUIDE_POSITION] = newSettings.readingGuidePosition
            prefs[SCRIPT_MARGIN] = newSettings.scriptMargin
            prefs[SCRIPT_TOP_MARGIN] = newSettings.scriptTopMargin
            prefs[SCRIPT_BOTTOM_MARGIN] = newSettings.scriptBottomMargin
            prefs[TEXT_ALIGNMENT] = newSettings.textAlignment.rawValue
            prefs[SYNCS_CAMERA] = newSettings.syncsCamera
            prefs[CAMERA_VISIBILITY] = newSettings.cameraVisibility
            prefs[TEXT_VISIBILITY] = newSettings.textVisibility
            prefs[CARDS] = json.encodeToString(newSettings.cards)
            prefs.remove(RETIRED_WORDS_PER_MINUTE)
            prefs.remove(RETIRED_AUTO_SCROLL)
            prefs.remove(RETIRED_FONT_SIZE_PRESET)
            prefs.remove(RETIRED_PIP_FONT_SIZE_PRESET)
            prefs.remove(RETIRED_SHOWS_TEXT_ABOVE_CAMERA)
            prefs.remove(RETIRED_CUE_COLOR)
        }
    }

    /** Put the script and open note of `mode` in front of the editor. */
    private fun showScript(mode: ScriptMode) {
        _notes.value = if (mode == ScriptMode.CARDS) cardsNotes else teleprompterNotes
        _currentNoteId.value = if (mode == ScriptMode.CARDS) cardsNoteId else teleprompterNoteId
        publishModes()
    }

    /** Hand each mode's script and open note to the library. */
    private fun publishModes() {
        _scripts.value = mapOf(ScriptMode.TELEPROMPTER to teleprompterNotes, ScriptMode.CARDS to cardsNotes)
        _noteIds.value = mapOf(ScriptMode.TELEPROMPTER to teleprompterNoteId, ScriptMode.CARDS to cardsNoteId)
    }

    /**
     * Save the script for the mode the editor is in. It's kept as it's written,
     * so it survives the app closing; it only goes into the saved note when the
     * user saves.
     */
    suspend fun saveNotes(newNotes: String) {
        setNotes(newNotes, _settings.value.scriptMode)
    }

    private suspend fun setNotes(text: String, mode: ScriptMode) {
        val isCards = mode == ScriptMode.CARDS
        if (isCards) cardsNotes = text else teleprompterNotes = text
        if (_settings.value.scriptMode == mode) _notes.value = text
        publishModes()
        context.dataStore.edit { prefs ->
            prefs[if (isCards) CARDS_NOTES else NOTES] = text
        }
    }

    /** What's written in `mode`, whichever mode the editor is in. */
    fun notes(mode: ScriptMode): String =
        if (mode == ScriptMode.CARDS) cardsNotes else teleprompterNotes

    /** The saved note open in `mode`, whichever mode the editor is in. */
    fun noteId(mode: ScriptMode): String? =
        if (mode == ScriptMode.CARDS) cardsNoteId else teleprompterNoteId

    /**
     * Put everything Settings shows back to its default. The timer's length and
     * the mode are set on the home screen, not in Settings, so they are left as
     * they are.
     */
    suspend fun resetSettings() {
        saveSettings(defaultsKeepingTimer(_settings.value))
    }

    /** Whether Reset to Defaults has anything to reset. */
    fun canResetSettings(settings: TeleprompterSettings): Boolean =
        settings != defaultsKeepingTimer(settings)

    private fun defaultsKeepingTimer(settings: TeleprompterSettings): TeleprompterSettings {
        val defaults = TeleprompterSettings.DEFAULT
        return defaults.copy(
            timerMinutes = settings.timerMinutes,
            timerSeconds = settings.timerSeconds,
            scriptMode = settings.scriptMode,
            // The user's own themes are theirs, not settings to reset.
            customThemes = settings.customThemes,
            cards = defaults.cards.copy(
                timerMinutes = settings.cards.timerMinutes,
                timerSeconds = settings.cards.timerSeconds
            )
        )
    }

    /**
     * Clear all stored data
     */
    suspend fun clearAllData() = notesLock.withLock {
        deletionJob?.cancel()
        deletionJob = null
        _recentlyDeleted.value = null
        _settings.value = TeleprompterSettings.DEFAULT
        CurrentTheme.use(TeleprompterSettings.DEFAULT.theme)
        teleprompterNotes = ""
        cardsNotes = ""
        teleprompterNoteId = null
        cardsNoteId = null
        _notes.value = ""
        withContext(Dispatchers.IO) { noteVersions.removeAll() }
        _versionCounts.value = emptyMap()
        _savedNotes.value = emptyList()
        _currentNoteId.value = null
        _collections.value = emptyList()
        _draftCollections.value = emptyMap()
        publishModes()
        takeStore.removeAll()
        withContext(Dispatchers.IO) { ScriptImages.removeAll() }
        context.dataStore.edit { prefs ->
            prefs.clear()
        }
        startNewDraft(ScriptMode.TELEPROMPTER)
        startNewDraft(ScriptMode.CARDS)
        ReviewPromptService.getInstance(context).reset()
    }

    /**
     * Update individual setting properties
     */
    suspend fun update(change: (TeleprompterSettings) -> TeleprompterSettings) {
        saveSettings(change(_settings.value))
    }

    suspend fun updateScriptMode(mode: ScriptMode) {
        saveSettings(_settings.value.copy(scriptMode = mode))
    }

    suspend fun updateFontSize(size: Int) {
        saveSettings(_settings.value.copy(fontSize = size))
    }

    suspend fun updatePipFontSize(size: Int) {
        saveSettings(_settings.value.copy(pipFontSize = size))
    }

    suspend fun updateOverlayAspectRatio(ratio: OverlayAspectRatio) {
        saveSettings(_settings.value.copy(overlayAspectRatio = ratio))
    }

    suspend fun updateLinesPerMinute(lines: Int) {
        saveSettings(_settings.value.copy(linesPerMinute = lines))
    }

    suspend fun updateThemePreference(theme: ThemePreference) {
        saveSettings(_settings.value.copy(themePreference = theme))
    }

    suspend fun updateCountdownSeconds(seconds: Int) {
        saveSettings(_settings.value.copy(countdownSeconds = seconds))
    }

    /**
     * Delete the images nothing places any more: not the scripts being
     * written, nor the saved notes or their versions. Run at launch, when no
     * edit can be undone to bring one back.
     */
    private suspend fun removeUnusedImages() {
        val texts = listOf(teleprompterNotes, cardsNotes) + _savedNotes.value.map { it.content }
        withContext(Dispatchers.IO) {
            val names = (texts + noteVersions.allContents())
                .flatMapTo(mutableSetOf()) { TeleprompterParser.imageNames(it) }
            ScriptImages.removeUnused(names)
        }
    }

    /** Add sample text to current note, written for the mode the editor is in. */
    suspend fun addSampleText() {
        saveNotes(if (_settings.value.scriptMode == ScriptMode.CARDS) DEFAULT_CARDS_TEXT else DEFAULT_NOTE_TEXT)
    }

    /**
     * Leave the welcome screen behind, giving a library with nothing in it a
     * script and a deck to try. Anything already written is left alone.
     */
    suspend fun completeWelcome() {
        if (_savedNotes.value.isNotEmpty() || ScriptMode.entries.any { hasUnsavedChanges(it) }) return
        ScriptMode.entries.forEach { addSampleNote(it) }
    }

    /**
     * Put the sample in the library, open in its mode. It's saved, so a new
     * script can be started without being asked about one never written.
     */
    private suspend fun addSampleNote(mode: ScriptMode) {
        val note = SavedNote(title = SavedNote.limitedTitle(sampleTitle(mode)), content = sampleText(mode), mode = mode)
        setNotes(note.content, mode)
        if (notesLock.withLock { store(note) }) setNoteId(note.id, mode)
    }

    /**
     * The draft in `mode` is the sample just as it was put in, so there's
     * nothing of the user's to lose with it.
     */
    fun isDraftUntouchedSample(mode: ScriptMode): Boolean =
        noteId(mode) == null && isSampleText(notes(mode), mode)

    // ==================== Saved Notes Methods ====================

    /**
     * Keep a note in the store, the notes folder, and the list the views read.
     * If the store can't take it, nothing changes and false is returned.
     */
    private suspend fun store(note: SavedNote, restoredFrom: Int? = null): Boolean {
        val notes = _savedNotes.value
        val updated = if (notes.any { it.id == note.id }) {
            notes.map { if (it.id == note.id) note else it }
        } else {
            listOf(note) + notes
        }
        if (!persist(updated)) return false
        val previous = notes.find { it.id == note.id }
        withContext(Dispatchers.IO) { noteFolder.write(note) }
        keep(note, restoredFrom)
        // New, or put in another collection: the notes folder's list of how
        // they're filed follows.
        if (previous == null || previous.collection != note.collection) {
            val saved = _savedNotes.value
            val collections = _collections.value
            withContext(Dispatchers.IO) { noteFolder.arrange(saved, collections) }
        }
        return true
    }

    /**
     * Put `note` in the list the views read, and keep its text as a new
     * version if it changed.
     */
    private suspend fun keep(note: SavedNote, restoredFrom: Int? = null) {
        val previous = _savedNotes.value.find { it.id == note.id }
        val count = withContext(Dispatchers.IO) { noteVersions.record(note, previous, restoredFrom) }
        _versionCounts.value = _versionCounts.value + (note.id to count)
        _savedNotes.value = if (previous != null) {
            _savedNotes.value.map { if (it.id == note.id) note else it }
        } else {
            listOf(note) + _savedNotes.value
        }
    }

    /** Save current notes as a new note. Returns false if it couldn't be saved. */
    suspend fun saveCurrentNote(title: String): Boolean =
        saveCurrentNote(title, draftCollection(_settings.value.scriptMode))

    /**
     * Save what's written as a note of its own, in the same collection as the
     * one open, which stays as it was last saved. The editor carries on in the
     * new one. Returns false if it couldn't be saved.
     */
    suspend fun saveCurrentNoteAsNew(title: String): Boolean =
        saveCurrentNote(title, currentNote?.collection ?: draftCollection(_settings.value.scriptMode))

    private suspend fun saveCurrentNote(title: String, collection: String?): Boolean =
        saveNew(_settings.value.scriptMode, title, collection)

    private suspend fun saveNew(mode: ScriptMode, title: String, collection: String?): Boolean {
        val content = notes(mode)
        if (content.isBlank()) return true

        val note = SavedNote(
            id = draftId(mode),
            title = SavedNote.limitedTitle(title),
            content = content,
            mode = mode,
            collection = collection
        )
        if (!notesLock.withLock { store(note) }) return false
        setNoteId(note.id, mode)
        startNewDraft(mode)
        return true
    }

    /** A name for a script from its first words, for one saved without being given a name. */
    fun titleFrom(content: String, mode: ScriptMode): String {
        val line = LibraryText.plain(TeleprompterParser.removingCues(content)).lines()
            .firstOrNull { it.isNotBlank() }?.trim().orEmpty()
        return SavedNote.shortenedTitle(line).trim { it.isWhitespace() || it in ".,;:" }.ifEmpty {
            AppStrings.get(if (mode == ScriptMode.CARDS) R.string.new_deck else R.string.new_script)
        }
    }

    /** The collection the mode's draft goes into once it's saved. Not one deleted since. */
    fun draftCollection(mode: ScriptMode): String? =
        _draftCollections.value[mode]?.let { name -> _collections.value.firstOrNull { it.equals(name, ignoreCase = true) } }

    private fun draftId(mode: ScriptMode): String =
        _draftIds.value[mode] ?: UUID.randomUUID().toString().also { id ->
            _draftIds.value = _draftIds.value + (mode to id)
        }

    /**
     * What `mode`'s script is filed under for its takes: the note it was
     * opened from, or the ID it will be saved under.
     */
    fun scriptId(mode: ScriptMode): String = noteId(mode) ?: draftId(mode)

    /**
     * The mode's draft was saved or let go of. What's written next is a new
     * script, with no takes of its own yet.
     */
    private suspend fun startNewDraft(mode: ScriptMode, collection: String? = null) {
        _draftIds.value = _draftIds.value + (mode to UUID.randomUUID().toString())
        saveDraftIds()
        setDraftCollection(mode, collection)
    }

    private suspend fun setDraftCollection(mode: ScriptMode, collection: String?) {
        _draftCollections.value = _draftCollections.value + (mode to collection)
        val key = if (mode == ScriptMode.CARDS) CARDS_DRAFT_COLLECTION else TELEPROMPTER_DRAFT_COLLECTION
        runCatching {
            context.dataStore.edit { prefs -> if (collection != null) prefs[key] = collection else prefs.remove(key) }
        }
    }

    private suspend fun saveDraftIds() {
        val drafts = _draftIds.value
        context.dataStore.edit { prefs ->
            drafts[ScriptMode.TELEPROMPTER]?.let { prefs[TELEPROMPTER_DRAFT_ID] = it }
            drafts[ScriptMode.CARDS]?.let { prefs[CARDS_DRAFT_ID] = it }
        }
    }

    /** Update an existing saved note. Returns false if it couldn't be saved. */
    suspend fun updateNote(id: String, title: String? = null, content: String? = null): Boolean = notesLock.withLock {
        val currentNote = _savedNotes.value.find { it.id == id } ?: return@withLock false
        store(
            currentNote.copy(
                title = title?.let(SavedNote::limitedTitle) ?: currentNote.title,
                content = content ?: currentNote.content,
                updatedAt = System.currentTimeMillis()
            )
        )
    }

    /**
     * Save current changes to the currently loaded note. Returns false if they
     * couldn't be saved.
     */
    suspend fun saveChangesToCurrentNote(): Boolean = saveChanges(_settings.value.scriptMode)

    /**
     * Save what's written in `mode`, whichever mode the editor is in: to the
     * note open in it, or as a new note named after its first words. False if
     * it couldn't be saved.
     */
    suspend fun saveChanges(mode: ScriptMode): Boolean {
        val id = noteId(mode) ?: return saveNew(mode, titleFrom(notes(mode), mode), draftCollection(mode))
        return updateNote(id, content = notes(mode))
    }

    /** A saved note's versions, oldest first. */
    suspend fun versions(id: String): List<NoteVersion> =
        withContext(Dispatchers.IO) { noteVersions.versions(id) }

    /**
     * Bring back an old version as the note's newest, and into the editor
     * wherever the note is open. Anything unsaved there is replaced.
     * Returns false if it couldn't be saved, leaving everything as it was.
     */
    suspend fun restoreVersion(version: NoteVersion, id: String): Boolean = notesLock.withLock {
        val note = _savedNotes.value.find { it.id == id } ?: return@withLock false
        val stored = store(
            note.copy(content = version.content, updatedAt = System.currentTimeMillis()),
            restoredFrom = version.number
        )
        if (!stored) return@withLock false
        for (mode in ScriptMode.entries) {
            if (noteId(mode) == id) setNotes(version.content, mode)
        }
        true
    }

    /**
     * Load a saved note into the editor, switching to the mode it was written in.
     */
    suspend fun loadNote(note: SavedNote) {
        updateScriptMode(note.mode)
        setCurrentNoteId(note.id)
        saveNotes(note.content)
        startNewDraft(note.mode)
    }

    /**
     * Take a note out of the library, to be deleted for good in a moment unless
     * that's undone. Until then it stays in the store, so an app that's closed
     * first opens with it still there.
     */
    suspend fun deleteNote(id: String) {
        // A swipe can ask twice, and the second would delete it for good.
        if (deletingId == id || _savedNotes.value.none { it.id == id }) return
        deletingId = id
        try {
            finishDeleting()
            takeOut(id)
        } finally {
            deletingId = null
        }
        deletionJob = scope.launch {
            delay(undoMillis())
            deletionJob = null
            finishDeleting()
        }
    }

    private suspend fun takeOut(id: String) {
        notesLock.withLock {
            val note = _savedNotes.value.find { it.id == id } ?: return
            val isOpen = noteId(note.mode) == id
            _recentlyDeleted.value = DeletedNote(note, openText = if (isOpen) notes(note.mode) else null)
            _savedNotes.value = _savedNotes.value.filter { it.id != id }
            close(setOf(id))
            if (isOpen) setNoteId(null, note.mode)
        }
    }

    /** How long Undo is offered: longer with TalkBack, which takes a while to get to it. */
    private fun undoMillis(): Long {
        val accessibility = context.getSystemService(AccessibilityManager::class.java) ?: return UNDO_MILLIS
        if (accessibility.isTouchExplorationEnabled) return UNDO_MILLIS_TALKBACK
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return UNDO_MILLIS
        return accessibility.getRecommendedTimeoutMillis(
            UNDO_MILLIS.toInt(), AccessibilityManager.FLAG_CONTENT_CONTROLS or AccessibilityManager.FLAG_CONTENT_TEXT
        ).toLong()
    }

    /**
     * Put the note just deleted back as it was, open in the editor again with
     * whatever wasn't saved. If something else has been started there since,
     * those changes are saved to the note instead.
     */
    suspend fun undoDelete() {
        deletionJob?.cancel()
        deletionJob = null
        notesLock.withLock {
            val deleted = _recentlyDeleted.value ?: return
            // Its collection may have been deleted meanwhile.
            val note = deleted.note.copy(
                collection = deleted.note.collection?.takeIf { _collections.value.containsCollection(it) }
            )
            _savedNotes.value = _savedNotes.value + note
            _recentlyDeleted.value = null
            saveSavedNotes()
            val text = deleted.openText ?: return@withLock
            if (noteId(note.mode) == null && notes(note.mode).isEmpty()) {
                setNotes(text, note.mode)
                setNoteId(note.id, note.mode)
            } else if (text != note.content) {
                store(note.copy(content = text, updatedAt = System.currentTimeMillis()))
            }
        }
        syncNotesFolder()
    }

    /**
     * Delete the note for good: its versions, its takes' details, and its file
     * in the notes folder. A file that can't be deleted now is tried again on
     * every sync, and the library says so.
     */
    suspend fun finishDeleting() {
        deletionJob?.cancel()
        deletionJob = null
        notesLock.withLock {
            val id = _recentlyDeleted.value?.note?.id ?: return
            withContext(Dispatchers.IO) { noteFolder.remove(setOf(id)) }
            _recentlyDeleted.value = null
            forget(id)
            saveSavedNotes()
        }
        syncNotesFolder()
    }

    /** The app may not come back from the background, so there's no more undoing. */
    fun appWentToBackground() {
        scope.launch { finishDeleting() }
    }

    /**
     * Take deleted notes out of the editor, so their text isn't left behind
     * in its saved draft.
     */
    private suspend fun close(ids: Set<String>) {
        for (mode in ScriptMode.entries) {
            if (noteId(mode)?.let { it in ids } == true) setNotes("", mode)
        }
    }

    private suspend fun forget(id: String) {
        withContext(Dispatchers.IO) { noteVersions.remove(id) }
        takeStore.remove(id)
        _versionCounts.value = _versionCounts.value - id
        _savedNotes.value = _savedNotes.value.filter { it.id != id }
        if (teleprompterNoteId == id || cardsNoteId == id) {
            context.dataStore.edit { prefs ->
                if (teleprompterNoteId == id) prefs.remove(CURRENT_NOTE_ID)
                if (cardsNoteId == id) prefs.remove(CARDS_NOTE_ID)
            }
            if (teleprompterNoteId == id) teleprompterNoteId = null
            if (cardsNoteId == id) cardsNoteId = null
            if (_currentNoteId.value == id) _currentNoteId.value = null
            publishModes()
        }
    }

    /**
     * Delete every saved note, and its file in the notes folder. Returns false
     * if some of those files couldn't be deleted yet.
     */
    suspend fun deleteAllNotes(): Boolean {
        finishDeleting()
        return notesLock.withLock { deleteEveryNote() }
    }

    private suspend fun deleteEveryNote(): Boolean {
        val ids = _savedNotes.value.map { it.id }.toSet()
        val removed = withContext(Dispatchers.IO) { noteFolder.remove(ids) }
        close(ids)
        withContext(Dispatchers.IO) { noteVersions.removeAll() }
        for (id in ids) takeStore.remove(id)
        _versionCounts.value = emptyMap()
        _savedNotes.value = emptyList()
        teleprompterNoteId = null
        cardsNoteId = null
        _currentNoteId.value = null
        publishModes()
        context.dataStore.edit { prefs ->
            prefs.remove(CURRENT_NOTE_ID)
            prefs.remove(CARDS_NOTE_ID)
        }
        saveSavedNotes()
        return removed
    }

    /**
     * Keep saved notes in `uri` too, a folder picked in Files, and take in any
     * notes already there. Throws if the folder can't be used.
     */
    suspend fun chooseNotesFolder(uri: Uri) {
        finishDeleting()
        notesLock.withLock {
            withContext(Dispatchers.IO) { noteFolder.choose(uri) }
        }
        syncNotesFolder(justChosen = true)
    }

    /**
     * Stop keeping notes in the folder. The files already in it stay, so
     * they're still there if it was stopped by mistake and the app deleted.
     */
    suspend fun stopUsingNotesFolder() {
        finishDeleting()
        notesLock.withLock {
            withContext(Dispatchers.IO) { noteFolder.forget() }
            _hasNotesFolder.value = false
            _notesFolderName.value = null
            _notesFolderOversizedFiles.value = emptyList()
            _notesFolderUndeletedFiles.value = emptyList()
        }
    }

    /**
     * Take in what changed in the notes folder outside the app, and write out
     * any notes it's missing.
     */
    suspend fun syncNotesFolder(justChosen: Boolean = false) {
        notesLoaded.await()
        notesLock.withLock {
            // The file of a note that can still be brought back would come in as
            // a new one. The folder is looked at once it's gone for good.
            if (_recentlyDeleted.value != null) return@withLock
            _hasNotesFolder.value = noteFolder.isChosen
            if (!_hasNotesFolder.value) {
                _notesFolderName.value = null
                _notesFolderOversizedFiles.value = emptyList()
                _notesFolderUndeletedFiles.value = emptyList()
                return@withLock
            }

            val saved = _savedNotes.value
            val collections = _collections.value
            val (name, changes) = withContext(Dispatchers.IO) { noteFolder.name to noteFolder.sync(saved, collections, justChosen) }
            _notesFolderName.value = name
            _notesFolderUndeletedFiles.value = changes.undeletable
            if (changes.tooLarge != _notesFolderOversizedFiles.value) {
                _notesFolderOversizedFiles.value = changes.tooLarge
                // Once for each set of files, not on every sync that finds them.
                if (changes.tooLarge.isNotEmpty()) {
                    AnalyticsEvents.logEvent(
                        "file_too_large",
                        mapOf("source" to "notes_folder", "count" to changes.tooLarge.size)
                    )
                }
            }
            changes.collections?.let { synced -> if (synced != _collections.value) setCollections(synced) }
            // A collection is named as the library names it, whatever its case
            // in the notes folder's list.
            val updated = changes.updated.map { note ->
                note.copy(collection = note.collection?.let { name ->
                    _collections.value.firstOrNull { it.equals(name, ignoreCase = true) } ?: name
                })
            }
            for (note in updated) {
                // A note open in the editor with nothing unsaved follows its file.
                val old = _savedNotes.value.find { it.id == note.id }
                for (mode in ScriptMode.entries) {
                    if (noteId(mode) == note.id && old != null && notes(mode) == old.content) {
                        setNotes(note.content, mode)
                    }
                }
                keep(note)
            }
            for (id in changes.deleted) {
                forget(id)
            }
            if (updated.isNotEmpty() || changes.deleted.isNotEmpty()) {
                saveSavedNotes()
            }
            // Notes in a collection deleted elsewhere are left in none.
            for (note in _savedNotes.value) {
                if (note.collection != null && !_collections.value.containsCollection(note.collection)) {
                    store(note.copy(collection = null))
                }
            }
        }
    }

    // MARK: - Collections

    private suspend fun setCollections(collections: List<String>) {
        _collections.value = collections
        runCatching { context.dataStore.edit { it[COLLECTIONS] = json.encodeToString(collections) } }
    }

    /**
     * Make a collection, in the notes folder's list too if there is one.
     * Returns its name, cleaned up, or null if nothing's left of it or a
     * collection has it already.
     */
    suspend fun createCollection(name: String): String? {
        val cleaned = ScriptFile.collectionName(name)
        if (cleaned.isEmpty() || _collections.value.containsCollection(cleaned)) return null
        setCollections(_collections.value + cleaned)
        syncNotesFolder()
        return cleaned
    }

    /**
     * Rename a collection, moving its notes with it. False if the new name
     * can't be used, or another collection has it.
     */
    suspend fun renameCollection(name: String, newName: String): Boolean {
        val cleaned = ScriptFile.collectionName(newName)
        val index = _collections.value.indexOf(name)
        if (cleaned.isEmpty() || index < 0) return false
        if (cleaned == name) return true
        // A change of case alone is the same collection.
        if (_collections.value.filter { it != name }.containsCollection(cleaned)) return false
        setCollections(_collections.value.toMutableList().also { it[index] = cleaned })
        refile(name, cleaned)
        syncNotesFolder()
        return true
    }

    /** Delete a collection. Its notes aren't deleted: they're left in none. */
    suspend fun deleteCollection(name: String) {
        setCollections(_collections.value.filter { it != name })
        refile(name, null)
        syncNotesFolder()
    }

    /** Put a saved note in a collection, or in none for null. Its date stays: moving it isn't editing it. */
    suspend fun moveNote(id: String, collection: String?): Boolean = notesLock.withLock {
        val note = _savedNotes.value.find { it.id == id } ?: return@withLock true
        if (note.collection == collection) return@withLock true
        store(note.copy(collection = collection))
    }

    private suspend fun refile(name: String, newName: String?) {
        for (note in _savedNotes.value.filter { it.collection == name }) moveNote(note.id, newName)
        for (mode in ScriptMode.entries) {
            if (_draftCollections.value[mode] == name) setDraftCollection(mode, newName)
        }
    }

    /**
     * Save a copy of a note beside it, titled as a copy, with none of the
     * original's versions or takes. Returns the copy, or null if it couldn't be saved.
     */
    suspend fun duplicateNote(id: String): SavedNote? = notesLock.withLock {
        val note = _savedNotes.value.find { it.id == id } ?: return@withLock null
        val copy = SavedNote(
            title = SavedNote.limitedTitle(AppStrings.get(R.string.title_copy, note.title)),
            content = note.content,
            mode = note.mode,
            collection = note.collection
        )
        if (store(copy)) copy else null
    }

    /** Start a new script in `mode`, saved into `collection` once it's saved. */
    suspend fun createNewNote(mode: ScriptMode, collection: String? = null) {
        updateScriptMode(mode)
        setCurrentNoteId(null)
        saveNotes("")
        startNewDraft(mode, collection)
    }

    /** Let go of `mode`'s unsaved new script, leaving the editor in the mode it's in. */
    suspend fun discardDraft(mode: ScriptMode) {
        val current = _settings.value.scriptMode
        createNewNote(mode)
        updateScriptMode(current)
    }

    /**
     * Keep an imported file as a saved note in `collection`, leaving the editor
     * as it is. The file already carries a name, so there's nothing to prompt
     * the user for. A file split into cards is a deck. Returns the note, or null
     * if it couldn't be saved.
     */
    suspend fun importNote(title: String, content: String, collection: String?): SavedNote? {
        val mode = if (CueCards.separatorRanges(content).isEmpty()) ScriptMode.TELEPROMPTER else ScriptMode.CARDS
        val note = SavedNote(title = SavedNote.limitedTitle(title), content = content, mode = mode, collection = collection)
        return if (notesLock.withLock { store(note) }) note else null
    }

    /**
     * Get the currently loaded note if any
     */
    val currentNote: SavedNote?
        get() {
            val id = _currentNoteId.value ?: return null
            return _savedNotes.value.find { it.id == id }
        }

    /**
     * Check if current notes have unsaved changes
     */
    val hasUnsavedChanges: Boolean
        get() {
            val current = currentNote ?: return _notes.value.trim().isNotEmpty()
            return current.content != _notes.value
        }

    /**
     * Whether the script of `mode` has changes its note doesn't, or is
     * something written and never saved.
     */
    fun hasUnsavedChanges(mode: ScriptMode): Boolean {
        val text = notes(mode)
        val note = noteId(mode)?.let { id -> _savedNotes.value.find { it.id == id } }
            ?: return text.trim().isNotEmpty()
        return note.content != text
    }

    private suspend fun saveSavedNotes() {
        persist(_savedNotes.value)
    }

    /**
     * Write `notes` to the store, with the one that can still be brought back.
     * False if it couldn't take them.
     */
    private suspend fun persist(notes: List<SavedNote>): Boolean {
        val stored = notes + listOfNotNull(_recentlyDeleted.value?.note)
        val jsonStr = json.encodeToString(stored.map { SavedNoteJson.fromSavedNote(it) })
        return try {
            context.dataStore.edit { prefs ->
                prefs[SAVED_NOTES] = jsonStr
            }
            true
        } catch (e: IOException) {
            false
        }
    }

    /** Open `id` in the mode the editor is in, and remember it there. */
    private suspend fun setCurrentNoteId(id: String?) = setNoteId(id, _settings.value.scriptMode)

    private suspend fun setNoteId(id: String?, mode: ScriptMode) {
        val isCards = mode == ScriptMode.CARDS
        if (isCards) cardsNoteId = id else teleprompterNoteId = id
        if (_settings.value.scriptMode == mode) _currentNoteId.value = id
        publishModes()
        context.dataStore.edit { prefs ->
            val key = if (isCards) CARDS_NOTE_ID else CURRENT_NOTE_ID
            if (id != null) {
                prefs[key] = id
            } else {
                prefs.remove(key)
            }
        }
    }
}

/**
 * JSON serializable version of SavedNote
 */
@Serializable
private data class SavedNoteJson(
    val id: String,
    val title: String,
    val content: String,
    /** Missing from notes saved before each mode kept its own. */
    val mode: String? = null,
    /** The collection it's in, or null for none. */
    val collection: String? = null,
    val createdAt: Long,
    val updatedAt: Long
) {
    fun toSavedNote() = SavedNote(
        id = id,
        title = title,
        content = content,
        // Notes saved before each mode kept its own are cards if they were
        // split into any.
        mode = mode?.let { ScriptMode.fromString(it) }
            ?: if (CueCards.separatorRanges(content).isEmpty()) ScriptMode.TELEPROMPTER else ScriptMode.CARDS,
        collection = collection,
        createdAt = createdAt,
        updatedAt = updatedAt
    )

    companion object {
        fun fromSavedNote(note: SavedNote) = SavedNoteJson(
            id = note.id,
            title = note.title,
            content = note.content,
            mode = note.mode.rawValue,
            collection = note.collection,
            createdAt = note.createdAt,
            updatedAt = note.updatedAt
        )
    }
}
