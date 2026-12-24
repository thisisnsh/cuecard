package com.thisisnsh.cuecard.android.models

import java.text.Normalizer
import java.util.Locale

/**
 * What's typed in the library's search, and how well a script matches it.
 * Punctuation, case and accents don't matter: "loud just" finds "Loud, just".
 */
class LibrarySearch(query: String) {
    /** How well a script matches, best first. */
    enum class Tier {
        /** Every word, one after another. */
        EXACT,
        /** Most of the words, in the order they were typed. */
        ORDERED,
        /** Most of the words, in any order. */
        ANY_ORDER,
        /** Most of the words, some only as parts of longer ones. */
        PARTIAL
    }

    /** Greater is a better match. */
    data class Rank(
        val tier: Tier,
        /**
         * Breaks ties in a tier: how many words matched, how close together
         * they come, how many were found at all, and how many in the title.
         */
        private val scores: List<Int>
    ) : Comparable<Rank> {
        override fun compareTo(other: Rank): Int {
            if (tier != other.tier) return other.tier.compareTo(tier)
            for ((a, b) in scores.zip(other.scores)) if (a != b) return a.compareTo(b)
            return scores.size.compareTo(other.scores.size)
        }
    }

    /** A text split into its words, to be searched again and again. */
    class Words(val source: String) {
        /**
         * `text` is in lowercase, without accents or apostrophes. It runs from
         * `start` up to `end` in the source, without any quotes around it.
         */
        class Word(val text: String, val start: Int, val end: Int)

        val words: List<Word> = split(source)
        /** Each different word once, to look for parts of words in. */
        internal val vocabulary: String = words.mapTo(LinkedHashSet()) { it.text }.joinToString(" ")

        private companion object {
            /**
             * Splits at spaces and punctuation, but not at an apostrophe, so
             * "don't" is one word however it's written.
             */
            fun split(text: String): List<Word> {
                val words = mutableListOf<Word>()
                val letters = StringBuilder()
                var start = 0
                var end = 0
                fun finish() {
                    if (letters.isNotEmpty()) words += Word(fold(letters.toString()), start, end)
                    letters.clear()
                }
                for ((index, character) in text.withIndex()) {
                    when {
                        // Left out, wherever it is.
                        character in APOSTROPHES -> Unit
                        character.isWhitespace() || character.isPunctuation() -> finish()
                        else -> {
                            if (letters.isEmpty()) start = index
                            letters.append(character)
                            end = index + 1
                        }
                    }
                }
                finish()
                return words
            }
        }
    }

    val query: String = query.trim()
    /** Every word typed, in order. */
    private val words: List<String> = Words(query).words.map { it.text }
    /** The place of each different word among them. */
    private val places: Map<String, Int> = LinkedHashMap<String, Int>().apply {
        words.forEachIndexed { index, word -> putIfAbsent(word, index) }
    }

    val isEmpty: Boolean get() = query.isEmpty()

    // MARK: - Ranking

    /** How well a script matches, or null if it doesn't. */
    fun rank(title: Words, content: Words): Rank? {
        // Only punctuation, which is looked for as it is.
        if (words.isEmpty()) {
            if (query.isEmpty()) return null
            val inTitle = query in title.source
            if (!inTitle && query !in content.source) return null
            return Rank(Tier.EXACT, listOf(if (inTitle) 1 else 0))
        }

        val all = title.words + content.words
        val whole = all.mapIndexedNotNull { index, word -> places[word.text]?.let { Hit(index, it) } }
        val found = whole.mapTo(HashSet()) { it.place }
        val titleCount = title.words.mapNotNullTo(HashSet()) { places[it.text] }.size

        if (found.size == places.size) {
            // In the title before anywhere else.
            val inTitle = phrase(title) != null
            if (inTitle || phrase(content) != null) return Rank(Tier.EXACT, listOf(if (inTitle) 1 else 0))
        }
        val inOrder = longestRun(whole)
        if (inOrder >= most(words.size)) {
            return Rank(Tier.ORDERED, listOf(inOrder, closest(whole)?.count ?: 0, found.size, titleCount))
        }
        if (found.size >= most(places.size)) {
            return Rank(Tier.ANY_ORDER, listOf(found.size, closest(whole)?.count ?: 0, titleCount))
        }

        val parts = places.filter { (word, place) ->
            place !in found && canBePart(word) && (word in title.vocabulary || word in content.vocabulary)
        }
        val matched = found.size + parts.size
        if (matched < most(places.size)) return null
        val close = if (places.size == 1) 1 else closest(hits(all, parts))?.count ?: 0
        val titleParts = parts.keys.count { it in title.vocabulary }
        return Rank(Tier.PARTIAL, listOf(matched, close, found.size, titleCount + titleParts))
    }

    /** A word of the search found in a text: which of the text's words, and which of the search's. */
    private class Hit(val index: Int, val place: Int)

    private class Closest(val index: Int, val count: Int)

    /**
     * One or two letters are part of nearly every script, so among other words
     * they only count whole. The last word may still be being typed. Chinese
     * and Japanese words are that short, and aren't kept apart.
     */
    private fun canBePart(word: String): Boolean =
        words.size == 1 || word == words.last() || word.length > 2 ||
            !(word.first().isUpperCase() || word.first().isLowerCase())

    /** Where the text has any of the search's words, or `parts` in longer ones. */
    private fun hits(text: List<Words.Word>, parts: Map<String, Int>): List<Hit> =
        text.flatMapIndexed { index, word ->
            places[word.text]?.let { listOf(Hit(index, it)) }
                ?: parts.filterKeys { it in word.text }.values.map { Hit(index, it) }
        }

    /** Where every word comes one after another. */
    private fun phrase(text: Words): Int? =
        (0..text.words.size - words.size).firstOrNull { start ->
            words.indices.all { text.words[start + it].text == words[it] }
        }

    /**
     * The most of the search's words found in the order they were typed,
     * whatever comes between them.
     */
    private fun longestRun(hits: List<Hit>): Int {
        val lengths = IntArray(words.size + 1)
        for (hit in hits) {
            val word = words[hit.place]
            var diagonal = 0
            for (index in words.indices) {
                val above = lengths[index + 1]
                lengths[index + 1] = if (words[index] == word) diagonal + 1 else maxOf(above, lengths[index])
                diagonal = above
            }
        }
        return lengths[words.size]
    }

    /** Where the most of the search's words come close together, and how many. */
    private fun closest(hits: List<Hit>): Closest? {
        val reach = words.size * 3
        var best: Closest? = null
        for ((offset, first) in hits.withIndex()) {
            val near = HashSet<Int>()
            for (position in offset until hits.size) {
                if (hits[position].index >= first.index + reach) break
                near += hits[position].place
            }
            if (near.size > (best?.count ?: 0)) best = Closest(first.index, near.size)
            if (near.size == places.size) break
        }
        return best
    }

    // MARK: - Showing

    /** Where the best match starts in a text, or null if it has none. */
    fun bestMatch(text: Words): Int? {
        if (words.isEmpty()) return if (query.isEmpty()) null else text.source.indexOf(query).takeIf { it >= 0 }
        phrase(text)?.let { return text.words[it].start }
        return closest(hits(text.words, partsMissing(text)))?.let { text.words[it.index].start }
    }

    /** The words, or parts of words, to pick out in a text. */
    fun matches(text: Words): List<IntRange> {
        if (words.isEmpty()) {
            if (query.isEmpty()) return emptyList()
            return generateSequence(text.source.indexOf(query)) { text.source.indexOf(query, it + query.length) }
                .takeWhile { it >= 0 }.map { it until it + query.length }.toList()
        }
        val parts = partsMissing(text).keys
        return text.words.flatMap { word ->
            if (word.text in places) return@flatMap listOf(word.start until word.end)
            parts.filter { it in word.text }.map { part -> range(part, word, text.source) }
        }
    }

    /** Where `part` is in a word as it's written, accents and all. */
    private fun range(part: String, word: Words.Word, source: String): IntRange {
        val folded = StringBuilder()
        /** Where each folded character comes from. */
        val origins = mutableListOf<Int>()
        for (index in word.start until word.end) {
            if (source[index] in APOSTROPHES) continue
            val piece = fold(source[index].toString())
            folded.append(piece)
            repeat(piece.length) { origins += index }
        }
        val at = folded.indexOf(part)
        return if (at < 0) word.start until word.end else origins[at]..origins[at + part.length - 1]
    }

    /** The search's words a text only has as parts of others, if at all. */
    private fun partsMissing(text: Words): Map<String, Int> {
        val found = text.words.mapTo(HashSet()) { it.text }
        return places.filterKeys { it !in found && canBePart(it) }
    }

    private companion object {
        const val APOSTROPHES = "'’‘ʼ"

        val accents = Regex("\\p{Mn}+")

        /** More than half. */
        fun most(count: Int): Int = count / 2 + 1

        fun fold(word: String): String {
            val lowered = word.lowercase(Locale.ROOT)
            if (lowered.all { it.code < 0x80 }) return lowered
            return accents.replace(Normalizer.normalize(lowered, Normalizer.Form.NFKD), "")
        }

        fun Char.isPunctuation(): Boolean = when (category) {
            CharCategory.DASH_PUNCTUATION, CharCategory.START_PUNCTUATION, CharCategory.END_PUNCTUATION,
            CharCategory.CONNECTOR_PUNCTUATION, CharCategory.OTHER_PUNCTUATION,
            CharCategory.INITIAL_QUOTE_PUNCTUATION, CharCategory.FINAL_QUOTE_PUNCTUATION -> true
            else -> false
        }
    }
}

/**
 * The library's scripts split into words, kept while they don't change, so
 * each letter typed only compares them.
 */
class LibrarySearchIndex {
    private class Entry(val title: String, val content: String, val titleWords: LibrarySearch.Words, val contentWords: LibrarySearch.Words) {
        var query: String? = null
        var rank: LibrarySearch.Rank? = null
    }

    private val entries = HashMap<String, Entry>()

    /** How well a script matches. `plain` makes its words out of its content. */
    fun rank(id: String, title: String, content: String, search: LibrarySearch, plain: (String) -> String): LibrarySearch.Rank? {
        val entry = entries[id]?.takeIf { it.title == title && it.content == content }
            ?: Entry(title, content, LibrarySearch.Words(title), LibrarySearch.Words(plain(content))).also { entries[id] = it }
        if (entry.query != search.query) {
            entry.query = search.query
            entry.rank = search.rank(entry.titleWords, entry.contentWords)
        }
        return entry.rank
    }
}
