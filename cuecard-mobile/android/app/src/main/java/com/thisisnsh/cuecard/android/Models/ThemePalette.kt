package com.thisisnsh.cuecard.android.models

import androidx.compose.ui.graphics.Color
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlin.math.pow
import kotlin.math.roundToInt

/** A color a theme is made of. Saved as "#RRGGBB". */
@Serializable(with = ThemeColorSerializer::class)
@JvmInline
value class ThemeColor(val rgb: Int) {
    val red: Double get() = (rgb shr 16 and 0xFF) / 255.0
    val green: Double get() = (rgb shr 8 and 0xFF) / 255.0
    val blue: Double get() = (rgb and 0xFF) / 255.0

    val color: Color get() = Color(0xFF000000.toInt() or (rgb and 0xFFFFFF))

    /** How light it looks, from 0 to 1, as accessibility guidelines measure it. */
    val luminance: Double
        get() {
            fun linear(value: Double) = if (value <= 0.04045) value / 12.92 else ((value + 0.055) / 1.055).pow(2.4)
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

    /** White reads better on it than black does. */
    val isDark: Boolean get() = luminance < 0.179

    /** From 1, the same, to 21, black on white. */
    fun contrast(other: ThemeColor): Double {
        val lighter = maxOf(luminance, other.luminance)
        val darker = minOf(luminance, other.luminance)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /** This color, with `amount` of `other` in it, from 0 to 1. */
    fun mixed(other: ThemeColor, amount: Double): ThemeColor = of(
        red + (other.red - red) * amount,
        green + (other.green - green) * amount,
        blue + (other.blue - blue) * amount
    )

    /** Moved toward black or white until it reads on each of `backgrounds`. */
    fun readable(background: ThemeColor, others: List<ThemeColor> = emptyList()): ThemeColor {
        val target = if (background.isDark) WHITE else BLACK
        val backgrounds = listOf(background) + others
        for (step in 0..10) {
            val color = mixed(target, step / 10.0)
            if (backgrounds.all { color.contrast(it) >= READABLE_CONTRAST }) return color
        }
        return target
    }

    /** "#RRGGBB". */
    val hex: String get() = String.format("#%06X", rgb and 0xFFFFFF)

    companion object {
        val BLACK = ThemeColor(0x000000)
        val WHITE = ThemeColor(0xFFFFFF)

        /** The least contrast text is easy to read at. */
        const val READABLE_CONTRAST = 4.5

        fun of(red: Double, green: Double, blue: Double): ThemeColor {
            fun byte(value: Double) = (value.coerceIn(0.0, 1.0) * 255).roundToInt()
            return ThemeColor(byte(red) shl 16 or (byte(green) shl 8) or byte(blue))
        }

        fun of(color: Color): ThemeColor = of(color.red.toDouble(), color.green.toDouble(), color.blue.toDouble())

        /** One written "#RRGGBB" or "RRGGBB", or null. */
        fun parse(hex: String): ThemeColor? {
            val digits = hex.trim().removePrefix("#")
            if (digits.length != 6) return null
            return digits.toIntOrNull(16)?.let { ThemeColor(it) }
        }
    }
}

object ThemeColorSerializer : KSerializer<ThemeColor> {
    override val descriptor = PrimitiveSerialDescriptor("ThemeColor", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: ThemeColor) = encoder.encodeString(value.hex)
    override fun deserialize(decoder: Decoder): ThemeColor =
        ThemeColor.parse(decoder.decodeString()) ?: ThemeColor.BLACK
}

/** How far along a timer is, which sets its color in the theme. */
enum class TimerStage {
    /** The start delay, before the script scrolls. */
    COUNTDOWN,
    NORMAL,
    WARNING,
    OVERTIME
}

/** One side of a theme: its colors when the app is light, or when it's dark. */
@Serializable
data class ThemePalette(
    val background: ThemeColor,
    /** The script, and the app's own text. */
    val text: ThemeColor,
    /** Quieter text: dates, descriptions, the markers around styled words. */
    val secondaryText: ThemeColor,
    /** Every cue in every script and deck. */
    val cue: ThemeColor,
    /** The timer while there's time, and during the start delay. */
    val timer: ThemeColor,
    /** The timer near the end, and past it. */
    val warning: ThemeColor,
    val overtime: ThemeColor,
    /** Left out, sheets and cards take a shade of the background. */
    val sheetColor: ThemeColor? = null,
    val cardColor: ThemeColor? = null
) {
    val sheet: ThemeColor get() = sheetColor ?: background.mixed(surfaceTint, 0.09)
    val card: ThemeColor get() = cardColor ?: background.mixed(surfaceTint, 0.18)

    private val surfaceTint: ThemeColor
        get() {
            val tint = if (background.isDark) ThemeColor.WHITE else ThemeColor.BLACK
            if (background.mixed(tint, 0.18).isDark == background.isDark) return tint
            return if (background.isDark) ThemeColor.BLACK else ThemeColor.WHITE
        }

    fun color(stage: TimerStage): ThemeColor = when (stage) {
        TimerStage.COUNTDOWN, TimerStage.NORMAL -> timer
        TimerStage.WARNING -> warning
        TimerStage.OVERTIME -> overtime
    }

    companion object {
        /**
         * The app's own colors, as they were before themes, and what's drawn
         * wherever no theme is known yet.
         */
        val CLASSIC_LIGHT = ThemePalette(
            background = ThemeColor(0xF7F4EF), text = ThemeColor(0x141312), secondaryText = ThemeColor(0x5F5B55),
            cue = ThemeColor(0xB82A82), timer = ThemeColor(0x0C7A29),
            warning = ThemeColor(0xB36A00), overtime = ThemeColor(0xC23A36),
            sheetColor = ThemeColor(0xF2F2F7), cardColor = ThemeColor(0xFFFFFF)
        )

        val CLASSIC_DARK = ThemePalette(
            background = ThemeColor(0x000000), text = ThemeColor(0xFFFFFF), secondaryText = ThemeColor(0xA8A6A6),
            cue = ThemeColor(0xFF6ADF), timer = ThemeColor(0x19C332),
            warning = ThemeColor(0xFEBC2E), overtime = ThemeColor(0xFF605C),
            sheetColor = ThemeColor(0x1C1C1E), cardColor = ThemeColor(0x2C2C2E)
        )
    }
}
