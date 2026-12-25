package com.thisisnsh.cuecard.android.services

import android.os.Build
import android.view.textclassifier.TextClassificationManager
import android.view.textclassifier.TextLanguage
import com.thisisnsh.cuecard.android.AppStrings
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Locale

/** How sure the detector is of each language `text` could be in, by tag. */
internal typealias LanguageGuesses = suspend (text: String) -> Map<String, Float>

/**
 * The language some of the script is in, for the model to be told, and for
 * what it writes to be held to. A script can be in more than one, so it's
 * worked out for each passage.
 */
internal data class ScriptLanguage(val tag: String) {
    private val code: String = codeOf(tag)

    /** Its name in English, which is what the model is instructed in. */
    val name: String
        get() = when {
            "Hant" in tag -> "Traditional Chinese"
            else -> Locale.forLanguageTag(code).getDisplayLanguage(Locale.ENGLISH)
        }

    val isEnglish: Boolean get() = code == "en"

    /** What a cue to pause says, in the languages the model writes best. */
    val pause: String?
        get() = when (code) {
            "en", "fr", "da", "nb" -> "pause"
            "de" -> "Pause"
            "sv" -> "paus"
            "es", "pt", "it" -> "pausa"
            "nl" -> "pauze"
            "ru" -> "пауза"
            "tr" -> "duraklama"
            "vi" -> "tạm dừng"
            "ja" -> "間"
            "ko" -> "잠시 멈춤"
            "zh" -> if ("Hant" in tag) "停頓" else "停顿"
            else -> null
        }

    companion object {
        /** How sure to be of a language to go by it. */
        private const val SURE = 0.7f
        /** Fewer letters than this don't say what language they're in. */
        private const val FEWEST_LETTERS = 8

        /** The language alone, with Norwegian under the one code. */
        private fun codeOf(tag: String): String = tag.substringBefore('-').let { if (it == "no") "nb" else it }

        /**
         * The language `text` is in, leaving out its tags, which can be in
         * another. Null when there's too little of it to tell.
         */
        suspend fun of(text: String, guesses: LanguageGuesses = ::phoneGuesses): ScriptLanguage? {
            val words = StringBuilder(text)
            for (tag in ScriptSuggester.protectedRanges(text).sortedByDescending { it.location }) {
                if (tag.end <= words.length) words.replace(tag.location, tag.end, " ")
            }
            val best = sureGuesses(words.toString(), guesses).maxByOrNull { it.value } ?: return null
            return if (best.value >= SURE) ScriptLanguage(best.key) else null
        }

        /**
         * Whether `fixed` is clearly in another language than the words it
         * replaces, or than `passage` where there are too few of those to tell.
         */
        suspend fun changes(
            original: String,
            fixed: String,
            passage: ScriptLanguage?,
            guesses: LanguageGuesses = ::phoneGuesses
        ): Boolean {
            val expected = of(original, guesses) ?: passage ?: return false
            val found = sureGuesses(fixed, guesses)
            val same = found.filterKeys { codeOf(it) == expected.code }.values.sum()
            return same < 0.1f && found.values.any { it >= SURE }
        }

        private suspend fun sureGuesses(text: String, guesses: LanguageGuesses): Map<String, Float> =
            if (text.count(Char::isLetter) < FEWEST_LETTERS) emptyMap() else guesses(text)

        /**
         * The phone's own on-device detection, which can't be asked on the
         * main thread. Nothing where the phone has none.
         */
        private suspend fun phoneGuesses(text: String): Map<String, Float> {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return emptyMap()
            return withContext(Dispatchers.Default) {
                runCatching {
                    val result = AppStrings.context.getSystemService(TextClassificationManager::class.java)
                        ?.textClassifier
                        ?.detectLanguage(TextLanguage.Request.Builder(text.take(4000)).build())
                        ?: return@runCatching emptyMap()
                    (0 until result.localeHypothesisCount).map { result.getLocale(it) }.associate { locale ->
                        val persian = locale.language == "ar" && VoiceFollower.isPersian(text)
                        (if (persian) "fa" else locale.toLanguageTag()) to result.getConfidenceScore(locale)
                    }
                }.getOrDefault(emptyMap())
            }
        }
    }
}
