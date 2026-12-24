package com.thisisnsh.cuecard.android.models

/**
 * Puts the lines of a PDF back together into paragraphs. A PDF only knows
 * lines, broken where they ran out of room.
 */
internal object DocumentParagraphs {
    /** A line as it's set on the page. */
    class Line(
        val text: String,
        val x: Double,
        val width: Double,
        /** Up from the bottom of the page. */
        val y: Double
    )

    /** Written, typeset, and only shown where a word breaks. */
    private const val HYPHENS = "-\u2010\u00AD"

    private val listItem = Regex("""^([•◦▪‣●○–-]\s|\d{1,3}[.)]\s)""")
    private val wordPattern = Regex("""\p{L}+(?:[-\u2010]\p{L}+)*""")

    /**
     * A new paragraph shows on the page by more space above it, its first line
     * set in, or a line before it that stops short.
     */
    fun text(allPages: List<List<Line>>): String {
        val pages = allPages.map { page ->
            val lines = page.toMutableList()
            // The page's number, at its top or bottom.
            if (lines.lastOrNull()?.let { isPageNumber(it.text) } == true) lines.removeAt(lines.size - 1)
            if (lines.firstOrNull()?.let { isPageNumber(it.text) } == true) lines.removeAt(0)
            lines
        }
        val widths = pages.flatten().map { it.width }.sortedDescending()
        if (widths.isEmpty()) return ""
        // Past the few widest, which can be a title across two columns.
        val fullWidth = widths[widths.size / 10]
        val spacings = pages.flatMap { page -> page.zipWithNext { a, b -> a.y - b.y } }.filter { it > 0 }.sorted()
        val spacing = if (spacings.isEmpty()) Double.POSITIVE_INFINITY else spacings[spacings.size / 2]
        /** The words written whole somewhere, to tell a word split over a line from one with a hyphen. */
        val known = pages.flatten().flatMapTo(HashSet()) { line ->
            wordPattern.findAll(line.text).filter { it.range.last < line.text.lastIndex }.map { it.value.lowercase() }
        }
        /**
         * Whether words are split to fill the lines, as in a book. Word and
         * Google Docs don't, so the odd hyphen that ends a line there is the
         * word's own.
         */
        val broken = pages.flatten().map { it.text }.filter { it.last() in HYPHENS }.distinctBy { it.substringAfterLast(' ') }.size
        val splitsWords = broken >= 2 && broken >= widths.size * 0.03

        fun startsParagraph(line: Line, last: Line, onSamePage: Boolean): Boolean {
            if (listItem.containsMatchIn(line.text)) return true
            if (onSamePage && last.y - line.y > spacing * 1.35) return true
            // Set in, but not so far that it's the next column.
            if (onSamePage && last.y > line.y && line.x - last.x in spacing * 0.5..spacing * 4) return true
            if (last.text.last() in HYPHENS) return false
            if (last.width < fullWidth * 0.7) return true
            // Room was left for the next word, so the line was ended there.
            // Measured roughly, so only where a sentence ends too.
            val word = line.text.takeWhile { !it.isWhitespace() }.length + 1
            val wordWidth = line.width * word / line.text.length
            return last.width + wordWidth < fullWidth && endsSentence(last.text)
        }

        val paragraphs = mutableListOf<String>()
        var last: Line? = null
        for (page in pages) {
            for ((index, line) in page.withIndex()) {
                val before = last
                if (before != null && !startsParagraph(line, before, onSamePage = index > 0)) {
                    paragraphs[paragraphs.lastIndex] = join(paragraphs.last(), line.text, known, splitsWords)
                } else {
                    paragraphs += line.text
                }
                last = line
            }
        }
        return paragraphs.joinToString("\n\n")
    }

    private fun endsSentence(text: String): Boolean =
        text.lastOrNull { it !in "\"'”’»)]" }?.let { it in ".!?:…。！？" } == true

    private fun isPageNumber(line: String): Boolean = line.length <= 4 && line.all { it.isDigit() }

    /**
     * Two lines of a paragraph as one. A word split over the break with a
     * hyphen is made whole; a hyphen of its own stays. How the text writes the
     * word elsewhere tells which it is, or else whether it splits words at all.
     */
    private fun join(first: String, second: String, known: Set<String>, splitsWords: Boolean): String {
        val last = first.last()
        val next = second.first()
        if (last in HYPHENS) {
            val start = first.dropLast(1)
            if (start.lastOrNull()?.isLetter() != true || !next.isLowerCase()) return first + second
            val before = start.takeLastWhile { it.isLetter() }.lowercase()
            val after = second.takeWhile { it.isLetter() }.lowercase()
            val keepsHyphen = last != '\u00AD' && before + after !in known &&
                (!splitsWords || "$before-$after" in known || "$before\u2010$after" in known)
            return if (keepsHyphen) first + second else start + second
        }
        // Chinese and Japanese run on without a space.
        return if (isIdeographic(last) && isIdeographic(next)) first + second else "$first $second"
    }

    private fun isIdeographic(character: Char): Boolean =
        character.code in 0x3000..0x9FFF || character.code in 0xFF00..0xFFEF
}
