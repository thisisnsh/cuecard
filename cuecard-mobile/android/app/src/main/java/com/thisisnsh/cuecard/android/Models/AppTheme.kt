package com.thisisnsh.cuecard.android.models

import android.graphics.Typeface
import androidx.annotation.StringRes
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.font.FontFamily
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.util.UUID

// MARK: - Fonts

/**
 * The fonts a theme can set the app in. All come with Android. Cues keep their
 * own condensed one in every theme, so they never read as part of the script,
 * and timers their even-width digits.
 *
 * The raw value is saved with the theme, so it has to stay the same.
 */
@Serializable(with = ThemeFontSerializer::class)
enum class ThemeFont(val rawValue: String, @StringRes private val nameRes: Int) {
    SYSTEM("system", R.string.font_sans_serif),
    SERIF("serif", R.string.font_serif),
    MONO("mono", R.string.font_monospace),
    TYPEWRITER("typewriter", R.string.font_typewriter),
    CASUAL("casual", R.string.font_casual),
    HANDWRITING("handwriting", R.string.font_handwriting);

    val displayName: String get() = AppStrings.get(nameRes)

    val fontFamily: FontFamily
        get() = when (this) {
            SYSTEM -> FontFamily.SansSerif
            SERIF -> FontFamily.Serif
            MONO -> FontFamily.Monospace
            TYPEWRITER -> FontFamily(Typeface.create("serif-monospace", Typeface.NORMAL))
            CASUAL -> FontFamily(Typeface.create("casual", Typeface.NORMAL))
            HANDWRITING -> FontFamily.Cursive
        }

    companion object {
        fun fromString(value: String?): ThemeFont = entries.find { it.rawValue == value } ?: SYSTEM
    }
}

object ThemeFontSerializer : KSerializer<ThemeFont> {
    override val descriptor = PrimitiveSerialDescriptor("ThemeFont", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ThemeFont) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): ThemeFont = ThemeFont.fromString(decoder.decodeString())
}

// MARK: - Themes

/**
 * The look of the app: a font, and colors for when it's light and when it's
 * dark. Which of the two shows is up to `ThemePreference`.
 */
@Serializable
data class AppTheme(
    /**
     * Saved as the one chosen. A theme that comes with the app has a name
     * here, and one the user made has a UUID.
     */
    val id: String,
    val name: String,
    val font: ThemeFont,
    val light: ThemePalette,
    val dark: ThemePalette
) {
    fun palette(isDark: Boolean): ThemePalette = if (isDark) dark else light

    /** The same look under a name and ID of its own, to be changed. */
    fun duplicate(named: String): AppTheme = copy(id = UUID.randomUUID().toString(), name = named)

    val isBuiltIn: Boolean get() = builtIns.any { it.id == id }

    /**
     * A side of it as the app draws it: its own colors, with its text made
     * easy to read on its background, sheets and cards. A background on the
     * wrong side, too light for dark or too dark for light, would leave the
     * system's bars and keyboard hard to see on it, so Default's side stands
     * in for it there. Cue and timer colors are left as they were picked.
     */
    fun shown(isDark: Boolean): ThemePalette {
        var palette = palette(isDark)
        if (palette.background.isDark != isDark) {
            return if (isDark) ThemePalette.CLASSIC_DARK else ThemePalette.CLASSIC_LIGHT
        }
        if (palette.sheet.isDark != palette.background.isDark) palette = palette.copy(sheetColor = null)
        if (palette.card.isDark != palette.background.isDark) palette = palette.copy(cardColor = null)
        return palette.copy(
            text = palette.text.readable(palette.background, listOf(palette.sheet, palette.card)),
            secondaryText = palette.secondaryText.readable(palette.background, listOf(palette.sheet, palette.card))
        )
    }

    companion object {
        /** The colors the app had before themes. */
        val classic: AppTheme
            get() = AppTheme(
                id = "classic", name = AppStrings.get(R.string.theme_default),
                font = ThemeFont.SYSTEM, light = ThemePalette.CLASSIC_LIGHT, dark = ThemePalette.CLASSIC_DARK
            )

        val builtIns: List<AppTheme>
            get() = listOf(classic, rose, ocean, forest, sun, graphite)

        private val rose: AppTheme
            get() = AppTheme(
                id = "rose", name = AppStrings.get(R.string.theme_rose), font = ThemeFont.SYSTEM,
                light = ThemePalette(
                    background = ThemeColor(0xFAEBEF), text = ThemeColor(0x33141D), secondaryText = ThemeColor(0x754D59),
                    cue = ThemeColor(0xB4236A), timer = ThemeColor(0x1A6643),
                    warning = ThemeColor(0x855000), overtime = ThemeColor(0xB3201F),
                    sheetColor = ThemeColor(0xF4E0E6), cardColor = ThemeColor(0xFFF9FA)
                ),
                dark = ThemePalette(
                    background = ThemeColor(0x1A0E12), text = ThemeColor(0xF7E3E8), secondaryText = ThemeColor(0xB8949E),
                    cue = ThemeColor(0xFF8FB8), timer = ThemeColor(0x7FD6A4),
                    warning = ThemeColor(0xF5C060), overtime = ThemeColor(0xFF8070),
                    sheetColor = ThemeColor(0x29171F), cardColor = ThemeColor(0x3A222C)
                )
            )

        private val ocean: AppTheme
            get() = AppTheme(
                id = "ocean", name = AppStrings.get(R.string.theme_ocean), font = ThemeFont.SYSTEM,
                light = ThemePalette(
                    background = ThemeColor(0xE6F0F8), text = ThemeColor(0x0F2537), secondaryText = ThemeColor(0x486074),
                    cue = ThemeColor(0x0B5CAD), timer = ThemeColor(0x086354),
                    warning = ThemeColor(0x7F5200), overtime = ThemeColor(0xB52934),
                    sheetColor = ThemeColor(0xDAE7F2), cardColor = ThemeColor(0xF7FBFE)
                ),
                dark = ThemePalette(
                    background = ThemeColor(0x081521), text = ThemeColor(0xE2EDF7), secondaryText = ThemeColor(0x97AEC1),
                    cue = ThemeColor(0x5CC8FF), timer = ThemeColor(0x4FD8B0),
                    warning = ThemeColor(0xFFC45C), overtime = ThemeColor(0xFF7A7A),
                    sheetColor = ThemeColor(0x0F2233), cardColor = ThemeColor(0x183147)
                )
            )

        private val forest: AppTheme
            get() = AppTheme(
                id = "forest", name = AppStrings.get(R.string.theme_forest), font = ThemeFont.SERIF,
                light = ThemePalette(
                    background = ThemeColor(0xECF1E8), text = ThemeColor(0x18261A), secondaryText = ThemeColor(0x52624F),
                    cue = ThemeColor(0x4F6512), timer = ThemeColor(0x1E6B2E),
                    warning = ThemeColor(0x7D5200), overtime = ThemeColor(0xB0302A),
                    sheetColor = ThemeColor(0xE0E8DA), cardColor = ThemeColor(0xF9FBF6)
                ),
                dark = ThemePalette(
                    background = ThemeColor(0x0F1612), text = ThemeColor(0xE3ECDF), secondaryText = ThemeColor(0xA3B39F),
                    cue = ThemeColor(0xB5D46A), timer = ThemeColor(0x7FD08A),
                    warning = ThemeColor(0xE9C063), overtime = ThemeColor(0xFF8A78),
                    sheetColor = ThemeColor(0x18221B), cardColor = ThemeColor(0x233026)
                )
            )

        private val sun: AppTheme
            get() = AppTheme(
                id = "sun", name = AppStrings.get(R.string.theme_sun), font = ThemeFont.SYSTEM,
                light = ThemePalette(
                    background = ThemeColor(0xFFF6DC), text = ThemeColor(0x2E2205), secondaryText = ThemeColor(0x6E5A2A),
                    cue = ThemeColor(0x7A5A00), timer = ThemeColor(0x2D6A1E),
                    warning = ThemeColor(0xA83E12), overtime = ThemeColor(0xB42318),
                    sheetColor = ThemeColor(0xFBEBC2), cardColor = ThemeColor(0xFFFCF1)
                ),
                dark = ThemePalette(
                    background = ThemeColor(0x1A1408), text = ThemeColor(0xFAEED0), secondaryText = ThemeColor(0xC2B08A),
                    cue = ThemeColor(0xFFD54A), timer = ThemeColor(0x8BD67A),
                    warning = ThemeColor(0xFF9F4A), overtime = ThemeColor(0xFF7B6B),
                    sheetColor = ThemeColor(0x2A2110), cardColor = ThemeColor(0x3A2E17)
                )
            )

        private val graphite: AppTheme
            get() = AppTheme(
                id = "graphite", name = AppStrings.get(R.string.theme_graphite), font = ThemeFont.SYSTEM,
                light = ThemePalette(
                    background = ThemeColor(0xE9EBEE), text = ThemeColor(0x23272D), secondaryText = ThemeColor(0x545B65),
                    cue = ThemeColor(0x4B5563), timer = ThemeColor(0x1B6636),
                    warning = ThemeColor(0x7C4E00), overtime = ThemeColor(0xAD2B2B),
                    sheetColor = ThemeColor(0xDDE1E6), cardColor = ThemeColor(0xF7F8FA)
                ),
                dark = ThemePalette(
                    background = ThemeColor(0x16181C), text = ThemeColor(0xE1E4E8), secondaryText = ThemeColor(0xA9B0BA),
                    cue = ThemeColor(0xB8C0CC), timer = ThemeColor(0x7FCF95),
                    warning = ThemeColor(0xE8BD62), overtime = ThemeColor(0xFF9A92),
                    sheetColor = ThemeColor(0x22252B), cardColor = ThemeColor(0x30343B)
                )
            )
    }
}

// MARK: - The theme in use

/**
 * The theme the app is drawn in. Held as Compose state, so anything that takes
 * a color from `AppColors` or the theme's font is drawn again when it changes.
 *
 * `SettingsService` keeps it up to date; nothing else sets it.
 */
object CurrentTheme {
    var theme by mutableStateOf(
        AppTheme(
            id = "classic", name = "", font = ThemeFont.SYSTEM,
            light = ThemePalette.CLASSIC_LIGHT, dark = ThemePalette.CLASSIC_DARK
        )
    )
        private set

    /** Each side as it's shown, worked out once for every color drawn with it. */
    private var light by mutableStateOf(ThemePalette.CLASSIC_LIGHT)
    private var dark by mutableStateOf(ThemePalette.CLASSIC_DARK)

    fun use(theme: AppTheme) {
        if (theme == this.theme) return
        this.theme = theme
        light = theme.shown(isDark = false)
        dark = theme.shown(isDark = true)
    }

    fun palette(isDark: Boolean): ThemePalette = if (isDark) dark else light

    /** The theme's font, for the app's own text and the script. */
    val fontFamily: FontFamily get() = theme.font.fontFamily
}
