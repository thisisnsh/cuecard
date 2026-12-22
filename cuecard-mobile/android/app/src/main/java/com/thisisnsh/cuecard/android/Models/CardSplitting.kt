package com.thisisnsh.cuecard.android.models

import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/**
 * What starts a new card as a deck is typed or pasted.
 *
 * The raw value is saved with the settings, so it has to stay the same.
 */
@Serializable(with = CardSplitSerializer::class)
enum class CardSplit(val rawValue: String) {
    /** Only where the writer adds one. */
    MANUAL("manual"),
    NEW_LINE("newLine"),
    BLANK_LINE("blankLine");

    val displayName: String
        get() = AppStrings.get(
            when (this) {
                MANUAL -> R.string.split_manually
                NEW_LINE -> R.string.split_after_new_line
                BLANK_LINE -> R.string.split_after_blank_line
            }
        )

    companion object {
        fun fromString(value: String?): CardSplit = entries.find { it.rawValue == value } ?: MANUAL
    }
}

object CardSplitSerializer : KSerializer<CardSplit> {
    override val descriptor = PrimitiveSerialDescriptor("CardSplit", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: CardSplit) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): CardSplit = CardSplit.fromString(decoder.decodeString())
}

/** A stretch of text, from `start` up to but not including `end`. */
data class TextSpan(val start: Int, val end: Int) {
    val length: Int get() = end - start
}

/** Splitting text into cards. */
object CardSplitting {
    /** One card's worth of a longer text, and where it was in that text. */
    data class Piece(val text: String, val span: TextSpan) {
        val isBlank: Boolean get() = text.isBlank()
    }

    private val blankLineRegex = Regex("""\n[ \t]*\n\s*""")
    private val lineBreakRegex = Regex("""\n\s*""")

    /** The text cut at its separators and at `breaks`, with the line breaks around each piece left out. */
    fun pieces(text: String, breaks: List<TextSpan>): List<Piece> {
        val cuts = (CueCards.separatorRanges(text).map { TextSpan(it.first, it.last + 1) } + breaks).sortedBy { it.start }
        val pieces = mutableListOf<Piece>()
        var start = 0

        fun add(end: Int) {
            var from = start
            var to = maxOf(end, start)
            while (from < to && text[from] == '\n') from++
            while (to > from && text[to - 1] == '\n') to--
            pieces.add(Piece(text.substring(from, to), TextSpan(from, to)))
        }

        for (cut in cuts) {
            if (cut.start < start) continue
            add(cut.start)
            start = cut.end
        }
        add(text.length)
        return pieces
    }

    /** Where `text` would be cut into cards, as the blank space each cut replaces. */
    fun breaks(text: String, split: CardSplit): List<TextSpan> = when (split) {
        CardSplit.MANUAL -> emptyList()
        CardSplit.NEW_LINE -> lineBreakRegex.findAll(text).map { TextSpan(it.range.first, it.range.last + 1) }.toList()
        CardSplit.BLANK_LINE -> blankLineRegex.findAll(text).map { TextSpan(it.range.first, it.range.last + 1) }.toList()
    }

    /**
     * The cuts an edit from `old` to `new` asks for: only those in what was
     * just typed or pasted. The rest of the card stays as it was written.
     */
    fun breaks(new: String, old: String, split: CardSplit): List<TextSpan> {
        val edit = editedSpan(old, new)
        return breaks(new, split).filter { cut ->
            val start = maxOf(cut.start, edit.start)
            val end = minOf(cut.end, edit.end)
            end > start && new.substring(start, end).contains('\n')
        }
    }

    /** What's new in `new`: everything between the start and the end it shares with `old`. */
    fun editedSpan(old: String, new: String): TextSpan {
        val shortest = minOf(old.length, new.length)
        var prefix = 0
        while (prefix < shortest && old[prefix] == new[prefix]) prefix++
        var suffix = 0
        while (suffix < shortest - prefix && old[old.length - 1 - suffix] == new[new.length - 1 - suffix]) suffix++
        return TextSpan(prefix, new.length - suffix)
    }

    /**
     * A card cut in two at `location`, with the blank space there left out.
     * A cue, image or anchor isn't cut but stays on the first card, and
     * emphasis that runs across the cut is closed on one and opened on the other.
     */
    fun splitting(card: String, location: Int): Pair<String, String> {
        var at = location.coerceIn(0, card.length)
        val tags = tagRanges(card)
        tags.firstOrNull { it.first < at && at <= it.last }?.let { at = it.last + 1 }

        val emphases = RichText.emphases(card, skipping = tags).filter { it.isClosed }
        fun isBlank(start: Int, end: Int) = card.substring(start, maxOf(end, start)).isBlank()
        fun Emphasis.start() = range.first
        fun Emphasis.end() = range.last + 1
        fun Emphasis.contentStart() = content.first
        fun Emphasis.contentEnd() = content.last + 1

        // With nothing to emphasize on one side, the markers stay with the words.
        // Innermost first, as stepping out of one can land at the edge of the next.
        for (emphasis in emphases.sortedBy { it.end() - it.start() }) {
            if (!(emphasis.start() < at && at < emphasis.end())) continue
            if (isBlank(minOf(emphasis.contentStart(), at), at) || at <= emphasis.contentStart()) {
                at = emphasis.start()
            } else if (at >= emphasis.contentEnd() || isBlank(at, emphasis.contentEnd())) {
                at = emphasis.end()
            }
        }
        val across = emphases
            .filter { it.start() < at && at < it.end() }
            .sortedBy { it.open.first }

        var before = card.substring(0, at).trimEnd()
        var after = card.substring(at).trimStart()
        before += across.reversed().joinToString("") { card.substring(it.close!!.first, it.close.last + 1) }
        after = across.joinToString("") { card.substring(it.open.first, it.open.last + 1) } + after
        return before to after
    }

    /** Cues, images and anchors: nothing is cut inside one. */
    private fun tagRanges(text: String): List<IntRange> =
        TeleprompterParser.cueMatches(text).map { it.range } +
            TeleprompterParser.imageMatches(text).map { it.range } +
            TeleprompterParser.anchorRanges(text)
}
