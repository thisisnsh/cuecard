package com.thisisnsh.cuecard.android.services

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ScriptLanguageTest {
    private val swedish = ScriptLanguage("sv")

    /** Stands in for the phone's detector: tells the two apart by a few common words. */
    private val guesses: LanguageGuesses = { text ->
        val words = text.lowercase().split(Regex("[^\\p{L}]+")).toSet()
        val sv = words.count { it in setOf("vi", "att", "är", "och", "om", "vår", "ska") }
        val en = words.count { it in setOf("the", "we", "to", "our", "about", "you", "into", "look") }
        if (sv + en == 0) emptyMap() else mapOf("sv" to sv / (sv + en).toFloat(), "en" to en / (sv + en).toFloat())
    }

    private fun changes(original: String, fixed: String, passage: ScriptLanguage? = swedish) =
        runBlocking { ScriptLanguage.changes(original, fixed, passage, guesses) }

    @Test
    fun `a rewrite in another language is caught`() {
        assertTrue(changes("Idag ska vi prata om vår nya produkt.", "Right now, we are going to talk about our new offering."))
        // Too little of the original to tell, so the passage says.
        assertTrue(changes("Skål!", "Here is to the two of you!"))
    }

    @Test
    fun `a rewrite in the same language is kept`() {
        assertFalse(changes("Idag ska vi prata om vår nya produkt.", "Nu ska vi prata om vår produkt!"))
    }

    @Test
    fun `a sentence in another language than its passage stays in its own`() {
        assertFalse(changes("We are happy to see you.", "We are so glad you came to see the show."))
        assertTrue(changes("We are happy to see you.", "Vi är glada att se er och ska prata."))
    }

    @Test
    fun `nothing is dropped when the language is unknown`() {
        assertFalse(changes("Skål!", "Here is to the two of you!", passage = null))
        assertFalse(changes("Skål!", "Skål!"))
        assertFalse(runBlocking { ScriptLanguage.changes("Skål!", "Here is to you both!", swedish) { emptyMap() } })
    }

    @Test
    fun `tags don't count toward the language`() = runBlocking {
        assertEquals(swedish, ScriptLanguage.of("[look into the camera] Vi ska prata om vår app", guesses))
        assertNull(ScriptLanguage.of("[look into the camera] Hej", guesses))
    }

    @Test
    fun `norwegian goes by either code`() {
        assertFalse(runBlocking {
            ScriptLanguage.changes("", "Vi snakker om produktet", ScriptLanguage("nb")) { mapOf("no" to 0.9f) }
        })
        assertEquals("pause", ScriptLanguage("no").pause)
    }

    @Test
    fun `languages are named in english`() {
        assertEquals("Swedish", swedish.name)
        assertEquals("paus", swedish.pause)
        assertEquals("Traditional Chinese", ScriptLanguage("zh-Hant").name)
    }
}
