package com.thisisnsh.cuecard.android.models

import com.thisisnsh.cuecard.android.models.LibrarySearch.Tier
import com.thisisnsh.cuecard.android.models.LibrarySearch.Words
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class LibrarySearchTest {
    private fun rank(query: String, content: String, title: String = "") =
        LibrarySearch(query).rank(Words(title), Words(content))

    private fun tier(query: String, content: String) = rank(query, content)?.tier

    private fun picked(query: String, text: String) =
        LibrarySearch(query).matches(Words(text)).map { text.substring(it) }

    @Test
    fun everyWordTogether() {
        assertEquals(Tier.EXACT, tier("loud just", "Not too loud, just enough"))
        assertEquals(Tier.EXACT, tier("loud, just!", "LOUD\njust"))
        assertEquals(Tier.EXACT, tier("dont", "I don’t know"))
        assertEquals(Tier.EXACT, tier("well known cafe", "A well-known café."))
        assertEquals(Tier.EXACT, tier("C++", "use C++ now"))
        assertEquals(Tier.EXACT, tier("[", "a [pause]"))
    }

    @Test
    fun mostWords() {
        assertEquals(Tier.ORDERED, tier("loud just", "loud and just"))
        assertEquals(Tier.ORDERED, tier("loud just enough", "loud and just"))
        assertEquals(Tier.ANY_ORDER, tier("loud just", "just loud"))
        assertEquals(Tier.ANY_ORDER, tier("one two three", "three two"))
    }

    @Test
    fun partsOfWords() {
        assertEquals(Tier.PARTIAL, tier("loud ju", "loud, just"))
        assertEquals(Tier.PARTIAL, tier("ou", "loud"))
        assertEquals(Tier.PARTIAL, tier("今日は 皆", "今日は、皆さん"))
    }

    @Test
    fun tooLittleInCommon() {
        assertEquals(null, tier("loud just", "only loud here"))
        assertEquals(null, tier("i am loud", "in the same place"))
        assertEquals(null, tier("C++", "a cat"))
        assertEquals(null, tier("loud", ""))
    }

    @Test
    fun bestMatchFirst() {
        val far = "loud " + "and ".repeat(50) + "just"
        val ranks = listOf("so loud, just so", "loud and just", far, "just be loud", "louder than justice")
            .mapNotNull { rank("loud just", it) }
        assertEquals(5, ranks.size)
        assertTrue(ranks.zipWithNext().all { (a, b) -> a > b })
        assertTrue(rank("loud just", "", title = "Loud, just")!! > rank("loud just", "loud just", title = "Talk")!!)
    }

    @Test
    fun whatAResultShows() {
        assertEquals(listOf("Loud", "just"), picked("loud just", "Loud, just and louder"))
        assertEquals(listOf("Caf"), picked("caf", "Un Café"))
        assertEquals(listOf("don’t"), picked("dont", "‘don’t’"))
        val text = "just a start, then many other words that go on for some time until it is loud, just so"
        assertTrue(text.substring(LibrarySearch("loud just").bestMatch(Words(text))!!).startsWith("loud, just"))
    }
}
