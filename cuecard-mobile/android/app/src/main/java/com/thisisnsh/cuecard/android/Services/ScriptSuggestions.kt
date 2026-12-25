package com.thisisnsh.cuecard.android.services

import android.os.Build
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.google.mlkit.genai.common.DownloadStatus
import com.google.mlkit.genai.common.FeatureStatus
import com.google.mlkit.genai.common.GenAiException
import com.google.mlkit.genai.prompt.GenerateContentRequest
import com.google.mlkit.genai.prompt.Generation
import com.google.mlkit.genai.prompt.GenerativeModel
import com.google.mlkit.genai.prompt.SystemInstruction
import com.google.mlkit.genai.prompt.TextPart
import com.google.mlkit.genai.prompt.generateContentRequest
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.CueCards
import com.thisisnsh.cuecard.android.models.EmphasisStyle
import com.thisisnsh.cuecard.android.models.RichText
import com.thisisnsh.cuecard.android.models.TeleprompterParser
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.text.BreakIterator
import java.util.UUID

/** A stretch of the script: where it starts, and how many characters it runs. */
data class Span(val location: Int, val length: Int) {
    val end: Int get() = location + length

    /** Shares at least one character with `other`. */
    fun overlaps(other: Span): Boolean = maxOf(location, other.location) < minOf(end, other.end)

    companion object {
        fun of(range: IntRange): Span = Span(range.first, maxOf(0, range.last + 1 - range.first))
    }
}

/**
 * A small change the phone's on-device model proposes for the script, for
 * the user to accept or reject: a spelling fix, words missing from a
 * sentence put back, a phrase rewritten to say better, a cue or an anchor
 * put in, a long line broken in two, or words set in bold or italic.
 */
data class ScriptSuggestion(
    val kind: Kind,
    /**
     * Where it applies in the script, kept current as other suggestions are
     * accepted ahead of it. A cue, or words only put in, is empty, at the
     * spot it goes.
     */
    val range: Span,
    /** The words there now. */
    val original: String,
    /** What they become once it's accepted. */
    val replacement: String,
    val id: String = UUID.randomUUID().toString()
) {
    enum class Kind(val analyticsName: String) {
        SPELLING("spelling"),
        MISSING_WORDS("missing_words"),
        REWRITE("rewrite"),
        CUE("cue"),
        ANCHOR("anchor"),
        LINE_BREAK("line_break"),
        BOLD("bold"),
        ITALIC("italic")
    }
}

/** What the reader made of a review, for the rating asked for after it. */
data class SuggestionsMetrics(
    /** Reviewing a deck in the cards editor, not a teleprompter script. */
    val isDeck: Boolean = false,
    val found: Int = 0,
    val accepted: Int = 0,
    val rejected: Int = 0,
    /** The code of the language the script is mostly in, such as "fr". Only for a report, not for analytics. */
    val scriptLanguage: String? = null
)

/**
 * Whether this phone has Gemini Nano to ask, for suggestions and for answers
 * in Help, and if not, whether that could change.
 */
sealed interface OnDeviceModelAvailability {
    data object Available : OnDeviceModelAvailability
    /** Still on its way to the phone: what uses it shows, and says why it can't help yet. */
    data class Unavailable(val reason: String) : OnDeviceModelAvailability
    /** No on-device model on this phone. */
    data object Unsupported : OnDeviceModelAvailability
}

/**
 * Gemini Nano, through Android's AICore. Everything runs on the phone; the
 * script never leaves it. Checked once as the app opens and again as it
 * comes back, since the model can arrive or be taken away meanwhile.
 */
object OnDeviceModel {
    private val _availability = MutableStateFlow<OnDeviceModelAvailability>(OnDeviceModelAvailability.Unsupported)
    /** Unsupported until checked, so nothing shows for a moment and then goes. */
    val availability: StateFlow<OnDeviceModelAvailability> = _availability

    private var client: GenerativeModel? = null
    private var download: Job? = null

    /** The model to ask. Each request carries its own instructions. */
    val model: GenerativeModel
        get() = client ?: Generation.getClient().also { client = it }

    private var takesInstructions: Boolean? = null

    /**
     * A request with `instructions` for how to answer `prompt`: as a system
     * prompt where the phone's model takes one, and otherwise ahead of the
     * prompt itself.
     */
    suspend fun request(
        instructions: String,
        prompt: String,
        temperature: Float,
        maxOutputTokens: Int
    ): GenerateContentRequest {
        val separate = takesInstructions
            ?: runCatching { model.isSystemPromptAvailable() }.getOrDefault(false).also { takesInstructions = it }
        val configure: GenerateContentRequest.Builder.() -> Unit = {
            this.temperature = temperature
            topK = if (temperature == 0f) 1 else 40
            this.maxOutputTokens = maxOutputTokens
        }
        return if (separate) {
            generateContentRequest(SystemInstruction(instructions), TextPart(prompt), configure)
        } else {
            generateContentRequest(TextPart(instructions + "\n\n" + prompt), configure)
        }
    }

    /** Look again at whether the model is on the phone. */
    suspend fun refresh() {
        _availability.value = try {
            when (model.checkStatus()) {
                FeatureStatus.AVAILABLE -> OnDeviceModelAvailability.Available
                FeatureStatus.DOWNLOADABLE, FeatureStatus.DOWNLOADING ->
                    OnDeviceModelAvailability.Unavailable(AppStrings.get(R.string.ai_model_downloading))
                else -> OnDeviceModelAvailability.Unsupported
            }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // No AICore, or one too old: nothing to offer.
            OnDeviceModelAvailability.Unsupported
        }
    }

    /**
     * Fetch the model where the phone can, asked for as it's first wanted
     * rather than as the app opens. Once it's here, it's available.
     */
    fun downloadIfNeeded(scope: CoroutineScope) {
        if (_availability.value !is OnDeviceModelAvailability.Unavailable || download?.isActive == true) return
        download = scope.launch {
            try {
                model.download().collect { status ->
                    if (status is DownloadStatus.DownloadCompleted) refresh()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                refresh()
            }
        }
    }
}

// MARK: - Reviewing

/**
 * The suggestions for the script being reviewed, as the model finds them.
 *
 * While a review is open, the only edits made to the script are the
 * suggestions accepted here. Anything else changing it, like another note
 * opened, ends the review.
 */
class ScriptReview {
    /** A review is open: the editor shows the suggestions. */
    var isActive by mutableStateOf(false)
        private set
    /** The model is still reading the script. */
    var isRunning by mutableStateOf(false)
        private set
    /** What's left to decide on, in the order it appears in the script. */
    var suggestions by mutableStateOf<List<ScriptSuggestion>>(emptyList())
        private set
    /** The one tapped on in the editor, with Accept and Reject by it. */
    var focusedId by mutableStateOf<String?>(null)
    /** Why the review stopped short, to show the user. */
    var errorMessage by mutableStateOf<String?>(null)
    /** A review the user saw through, waiting to be rated. */
    var finished by mutableStateOf<SuggestionsMetrics?>(null)

    private var metrics = SuggestionsMetrics()
    /** Anything has been suggested, so running out means they've all been decided. */
    val hasSuggested: Boolean get() = metrics.found > 0

    /** The script as it stands with every accepted suggestion in. */
    private var script = ""
    /** Every accepted change since the model was handed the script. */
    private val edits = mutableListOf<Pair<Int, Int>>()
    private var task: Job? = null

    /**
     * Review `script`. A deck of cards comes with the characters a card
     * holds, so nothing suggested runs a card past it.
     */
    fun start(script: String, scope: CoroutineScope, cardLimit: Int? = null) {
        end()
        metrics = SuggestionsMetrics(isDeck = cardLimit != null)
        this.script = script
        isActive = true
        isRunning = true

        task = scope.launch {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val language = VoiceFollower.scriptLanguage(AppStrings.context, script).language
                metrics = metrics.copy(scriptLanguage = language)
            }
            try {
                ScriptSuggester.suggestions(script, cardLimit).collect { add(it) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                SupportDetails.recordProblem("Suggestions AI", e)
                errorMessage = ScriptSuggester.message(e)
                end()
                return@launch
            }
            finishRunning()
        }
    }

    /** Close the review, dropping whatever hasn't been decided. */
    fun end() {
        task?.cancel()
        task = null
        isActive = false
        isRunning = false
        suggestions = emptyList()
        focusedId = null
        metrics = SuggestionsMetrics()
        edits.clear()
    }

    /** Close a review the user saw through. If it suggested anything, there's something to rate. */
    fun finish() {
        val result = metrics
        end()
        if (result.found > 0) finished = result
    }

    /** The script changed. Unless it's to what accepting gave it, the suggestions no longer line up. */
    fun scriptDidChange(newScript: String) {
        if (!isActive || newScript == script) return
        end()
    }

    /** Take the suggestion in. Returns the script with it in. */
    fun accept(id: String): String? {
        val suggestion = suggestions.firstOrNull { it.id == id } ?: return null
        metrics = metrics.copy(accepted = metrics.accepted + 1)
        val range = suggestion.range
        val delta = suggestion.replacement.length - range.length
        script = script.replaceRange(range.location, range.end, suggestion.replacement)
        edits.add(range.location to delta)
        suggestions = suggestions.filter { it.id != id }.map {
            if (it.range.location >= range.end) it.copy(range = it.range.copy(location = it.range.location + delta)) else it
        }
        AnalyticsEvents.logButtonClick("suggestion_accept", "home", mapOf("kind" to suggestion.kind.analyticsName))
        didRemove(suggestion)
        return script
    }

    fun reject(id: String) {
        val suggestion = suggestions.firstOrNull { it.id == id } ?: return
        suggestions = suggestions.filter { it.id != id }
        metrics = metrics.copy(rejected = metrics.rejected + 1)
        AnalyticsEvents.logButtonClick("suggestion_reject", "home", mapOf("kind" to suggestion.kind.analyticsName))
        didRemove(suggestion)
    }

    private fun didRemove(suggestion: ScriptSuggestion) {
        if (focusedId == suggestion.id) focusedId = null
        finishIfDone()
    }

    /**
     * Found against the script as it was handed over: moved past whatever
     * has been accepted since, and kept only if its words are still there.
     */
    private fun add(found: List<ScriptSuggestion>) {
        val kept = suggestions.toMutableList()
        for (proposed in found) {
            var location = proposed.range.location
            // Words put in where it starts, like a cue, go ahead of it.
            for ((at, delta) in edits) if (at <= proposed.range.location) location += delta
            val suggestion = proposed.copy(range = proposed.range.copy(location = location))
            val range = suggestion.range
            if (range.location < 0 || range.end > script.length) continue
            if (script.substring(range.location, range.end) != suggestion.original) continue
            if (kept.any { it.range.overlaps(range) }) continue
            kept.add(suggestion)
            metrics = metrics.copy(found = metrics.found + 1)
        }
        suggestions = kept.sortedBy { it.range.location }
    }

    private fun finishRunning() {
        isRunning = false
        task = null
        AnalyticsEvents.logButtonClick("suggestions_finished", "home", mapOf("found" to if (hasSuggested) 1 else 0))
        finishIfDone()
    }

    /** Everything suggested has been decided on. With nothing found at all, it stays open to say so. */
    private fun finishIfDone() {
        if (isRunning || suggestions.isNotEmpty() || !hasSuggested) return
        finish()
    }
}

// MARK: - The model

/**
 * Reads the script with the on-device model a passage at a time, and checks
 * what it suggests against the script before passing it on: the model is
 * small and gets things wrong, and a suggestion that doesn't fit the
 * script's own rules is dropped rather than shown.
 *
 * Each passage is read up to five times, for one kind of thing each time:
 * lines with words missing, typing mistakes, rewrites, delivery, then
 * paragraphs. The model does far better asked for one thing than for all of
 * them at once.
 */
object ScriptSuggester {
    /** About how much script goes to the model at once. */
    private const val PASSAGE_LENGTH = 1500
    /** A line at least this long is worth breaking into paragraphs. */
    private const val LONG_LINE = 160
    /** The least room between two cues, so the ones suggested don't bunch up. */
    private const val CUE_SPACING = 80

    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    /** Suggestions for each passage, as the model finishes it. For a deck, `cardLimit` is what a card holds. */
    fun suggestions(script: String, cardLimit: Int? = null): Flow<List<ScriptSuggestion>> = flow {
        val isDeck = cardLimit != null
        val cues = TeleprompterParser.cueMatches(script).map { Span.of(it.range) }
        val context = Context(
            text = script,
            protected = protectedRanges(script),
            cues = cues,
            emphases = RichText.emphases(script, skipping = TeleprompterParser.cueMatches(script).map { it.range })
                .map { Span.of(it.range) },
            paragraphBreak = if (isDeck || !script.contains("\n\n")) "\n" else "\n\n"
        )
        val scriptLanguage = ScriptLanguage.of(script)
        val cards = cardLimit?.let { CardBudget(script, it) }
        val taken = mutableListOf<Span>()

        for (passage in passages(script)) {
            val text = script.substring(passage.location, passage.end)
            val language = ScriptLanguage.of(text) ?: scriptLanguage
            for (pass in Pass.entries) {
                if (!pass.applies(text)) continue
                val proposals = try {
                    pass.run(text, isDeck, language)
                } catch (e: GenAiException) {
                    if (stopsReview(e)) throw e
                    // A passage the model couldn't make sense of is passed
                    // over; the rest are still worth reading.
                    continue
                }
                val found = validated(proposals, passage, context, language, taken, cards)
                if (found.isNotEmpty()) emit(found)
            }
        }
    }

    /** Errors that would only happen again on the next passage. */
    private fun stopsReview(e: GenAiException): Boolean = when (e.errorCode) {
        GenAiException.ErrorCode.REQUEST_TOO_LARGE,
        GenAiException.ErrorCode.REQUEST_TOO_SMALL,
        GenAiException.ErrorCode.RESPONSE_PROCESSING_ERROR,
        GenAiException.ErrorCode.RESPONSE_GENERATION_ERROR,
        GenAiException.ErrorCode.REQUEST_PROCESSING_ERROR -> false
        else -> true
    }

    fun message(error: Exception): String = AppStrings.get(R.string.suggestions_failed)

    // MARK: Asking

    /** One thing the model suggested, before it's checked against the script. */
    private data class Proposal(
        val kind: ScriptSuggestion.Kind,
        /** The words it applies to, as the model copied them. */
        val text: String,
        /** The fix, the whole line, the new words or the cue's words. */
        val value: String
    )

    /** What the model is asked to look for in a passage, one reading each. */
    private enum class Pass {
        /** Lines that start or stop partway through a sentence. */
        COMPLETION,
        /** Typing mistakes. */
        PROOFREAD,
        /** Phrases and sentences that would say better another way. */
        REWRITE,
        /** Cues, anchors, and words to stress. */
        DELIVERY,
        /** Where a long line breaks into paragraphs. */
        PARAGRAPHS;

        fun applies(passage: String): Boolean = when (this) {
            COMPLETION -> incompleteLines(passage).isNotEmpty()
            PARAGRAPHS -> passage.lines().any { it.length >= LONG_LINE }
            else -> true
        }

        suspend fun run(passage: String, isDeck: Boolean, language: ScriptLanguage?): List<Proposal> {
            val prompt = "Passage:\n$passage"
            return when (this) {
                COMPLETION -> {
                    // One line at a time, told which end is broken, and only
                    // asked for the line repaired.
                    val proposals = mutableListOf<Proposal>()
                    for (broken in incompleteLines(passage)) {
                        val problem = listOfNotNull(
                            if (broken.startsPartway) "It starts partway through a sentence: words are missing before it." else null,
                            if (broken.stopsPartway) "It stops before its sentence ends: words are missing after it." else null
                        ).joinToString(" ")
                        val lineLanguage = ScriptLanguage.of(broken.line) ?: language
                        val answer = try {
                            ask(completionInstructions(isDeck, lineLanguage), "$prompt\n\nLine to repair:\n${broken.line}\n\n$problem")
                        } catch (e: GenAiException) {
                            if (stopsReview(e)) throw e
                            continue
                        }
                        val line = answer?.string("line") ?: continue
                        proposals.add(Proposal(ScriptSuggestion.Kind.MISSING_WORDS, broken.line, line))
                    }
                    proposals
                }
                PROOFREAD -> ask(proofreadInstructions(isDeck, language), prompt)
                    ?.objects("changes")?.take(8)
                    ?.mapNotNull { change ->
                        Proposal(ScriptSuggestion.Kind.SPELLING, change.string("text") ?: return@mapNotNull null, change.string("correction") ?: return@mapNotNull null)
                    }.orEmpty()
                REWRITE -> ask(rewriteInstructions(isDeck, language), prompt, temperature = 0.8f)
                    ?.objects("changes")?.take(6)
                    ?.mapNotNull { change ->
                        Proposal(ScriptSuggestion.Kind.REWRITE, change.string("text") ?: return@mapNotNull null, change.string("rewrite") ?: return@mapNotNull null)
                    }.orEmpty()
                DELIVERY -> ask(deliveryInstructions(isDeck, language), prompt)
                    ?.objects("marks")?.take(8)
                    ?.mapNotNull { mark ->
                        val kind = when (mark.string("kind")?.lowercase()) {
                            "cue" -> ScriptSuggestion.Kind.CUE
                            "anchor" -> ScriptSuggestion.Kind.ANCHOR
                            "bold" -> ScriptSuggestion.Kind.BOLD
                            "italic" -> ScriptSuggestion.Kind.ITALIC
                            else -> return@mapNotNull null
                        }
                        Proposal(kind, mark.string("text") ?: return@mapNotNull null, mark.string("cue").orEmpty())
                    }.orEmpty()
                PARAGRAPHS -> ask(PARAGRAPH_INSTRUCTIONS, prompt)
                    ?.let { it["starts"] as? JsonArray }?.take(6)
                    ?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }
                    ?.map { Proposal(ScriptSuggestion.Kind.LINE_BREAK, it, "") }
                    .orEmpty()
            }
        }
    }

    /**
     * The model's answer as JSON: from its first brace to its last, since it
     * sometimes wraps what it writes in a code block. Null for an answer
     * that isn't JSON at all.
     */
    private suspend fun ask(instructions: String, prompt: String, temperature: Float = 0f): JsonObject? {
        val request = OnDeviceModel.request(instructions, prompt, temperature, maxOutputTokens = 512)
        val text = OnDeviceModel.model.generateContent(request).candidates.firstOrNull()?.text ?: return null
        val start = text.indexOf('{')
        val end = text.lastIndexOf('}')
        if (start < 0 || end <= start) return null
        return runCatching { json.parseToJsonElement(text.substring(start, end + 1)) as? JsonObject }.getOrNull()
    }

    private fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.contentOrNull

    private fun JsonObject.objects(key: String): List<JsonObject> =
        (this[key] as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()

    private fun about(isDeck: Boolean): String =
        if (isDeck) {
            "a deck of cue cards someone will read aloud, one short card at a time. " +
                "A line with [separator] ends one card and starts the next"
        } else {
            "a script someone will read aloud from a teleprompter"
        }

    private val MARKUP = """
        The script has its own markup:
        - Words in square brackets, like [pause] or [smile], are a delivery cue for the speaker. They aren't read aloud.
        - [anchor] marks the start of a section the speaker can jump to.
        - *words* are bold and _words_ are italic.
    """.trimIndent()

    /**
     * Told only to keep to the script's language, the model now and then
     * answers in English, the language it's asked in, so it's named.
     */
    private fun languageRule(language: ScriptLanguage?): String =
        if (language == null) {
            "Keep to the script's language. Never translate it."
        } else {
            "The passage is in ${language.name}. Write only in ${language.name}. Never translate it."
        }

    private fun cueLanguageRule(language: ScriptLanguage?): String {
        if (language == null) return "Write cues in the script's language."
        val pause = language.pause
        if (pause == null || language.isEnglish) return "Write cues in ${language.name}."
        return "The passage is in ${language.name}. Write cues in ${language.name} too, like $pause, never in English."
    }

    private fun completionInstructions(isDeck: Boolean, language: ScriptLanguage?) = """
        You repair a line from ${about(isDeck)}. Words were deleted from it by accident, so it starts partway through a sentence, like "r script at your pace", or stops before its sentence ends, like "it keeps going in a floating".

        $MARKUP

        Write the whole line again as a complete sentence that fits the passage around it, putting back the words that are missing. A word cut short at the start or the end is finished, so "r script" becomes something like "It scrolls your script". Keep the rest of the line as it is.

        Rules:
        - Always put words back: the line is broken.
        - Never change anything inside square brackets.
        - ${languageRule(language)}

        Answer with JSON only, like {"line": "the whole line, repaired"}.
    """.trimIndent()

    private fun rewriteInstructions(isDeck: Boolean, language: ScriptLanguage?) = """
        You're a speechwriter improving ${about(isDeck)}. Rewrite any phrase or sentence that would sound better said aloud: clearer, shorter, livelier, more natural, more persuasive, or easier to say in one breath. Be bold, and suggest whatever would make it land better with the audience, while keeping what the speaker means.

        $MARKUP

        text is the words to replace, copied exactly from the passage: at most one sentence, all on one line. rewrite is what replaces them.

        Rules:
        - Never change or add anything inside square brackets.
        - ${languageRule(language)}
        - At most 6 changes, in the order they appear.

        Answer with JSON only, like {"changes": [{"text": "words from the passage", "rewrite": "what replaces them"}]}.
    """.trimIndent()

    private fun proofreadInstructions(isDeck: Boolean, language: ScriptLanguage?) = """
        You proofread ${about(isDeck)} for typing mistakes, and nothing else.

        $MARKUP

        A typing mistake is:
        - a misspelled word, like "teh" for "the" or "recieve" for "receive"
        - a word cut short or run together, like "scrip" for "script"
        - a wrong word that looks or sounds alike, like "there" for "their" or "your" for "you're"

        text is the words with the mistake; correction is the same words with only the mistake fixed. Never reword a sentence or change how it's written.

        Rules:
        - text is copied exactly from the passage: a few words, all on one line.
        - Never change anything inside square brackets.
        - ${languageRule(language)}
        - At most 8 changes, in the order they appear. None when there are no mistakes.

        Answer with JSON only, like {"changes": [{"text": "teh script", "correction": "the script"}]}.
    """.trimIndent()

    /** A deck has no anchors, which are for jumping through the teleprompter, and only the cues a card has room for. */
    private fun deliveryInstructions(isDeck: Boolean, language: ScriptLanguage?): String {
        val anchor = if (isDeck) {
            "Never suggest an anchor. Cards are short: suggest a cue only where a card has room for it."
        } else {
            "- anchor: a sentence that starts a new topic or section, for the speaker to jump to. text is its first few words."
        }
        return """
            You mark up ${about(isDeck)}, to make it easier to deliver. You never change its words.

            $MARKUP

            The kinds of mark:
            - cue: a delivery cue where a speaker would naturally pause, breathe, smile, slow down or look up, such as after a key point, before a big reveal or between two ideas. text is the last few words before the cue; cue is what the speaker should do, one to four words. One or two in a passage.
            $anchor
            - bold: a word or short phrase to stress strongly. text is those words. Rare.
            - italic: a word or short phrase to say with lighter emphasis. text is those words. Rare.

            Rules:
            - text is copied exactly from the passage: a few words, all on one line.
            - Never add a mark where there is one already.
            - ${cueLanguageRule(language)}
            - At most 8 marks, in the order they appear.

            Answer with JSON only, like {"marks": [{"kind": "cue", "text": "words from the passage", "cue": "${language?.pause ?: "pause"}"}, {"kind": "bold", "text": "a word", "cue": ""}]}.
        """.trimIndent()
    }

    private const val PARAGRAPH_INSTRUCTIONS =
        "You split a script someone will read aloud into short paragraphs of one to three sentences, each one " +
            "thought, so the speaker can take it in at a glance. You never change its words.\n\n" +
            "Give the first few words of each sentence that should start a new paragraph, copied exactly, in order: at most 6.\n\n" +
            "Answer with JSON only, like {\"starts\": [\"The first words\", \"Of another sentence\"]}."

    // MARK: Passages

    /**
     * The script split into passages at line ends, a long line at its
     * sentences. A passage with no words in it, only tags, isn't sent.
     */
    internal fun passages(script: String): List<Span> {
        val units = mutableListOf<Span>()
        var lineStart = 0
        while (lineStart < script.length) {
            val newline = script.indexOf('\n', lineStart)
            val lineEnd = if (newline < 0) script.length else newline
            val enclosingEnd = if (newline < 0) script.length else newline + 1
            if (lineEnd - lineStart <= PASSAGE_LENGTH) {
                units.add(Span(lineStart, enclosingEnd - lineStart))
            } else {
                val sentences = BreakIterator.getSentenceInstance()
                sentences.setText(script.substring(lineStart, lineEnd))
                var last = lineStart
                var boundary = sentences.next()
                while (boundary != BreakIterator.DONE) {
                    val at = lineStart + boundary
                    if (at > last) units.add(Span(last, at - last))
                    last = at
                    boundary = sentences.next()
                }
                if (enclosingEnd > last) units.add(Span(last, enclosingEnd - last))
            }
            lineStart = enclosingEnd
        }

        val passages = mutableListOf<Span>()
        var current: Span? = null
        for (unit in units) {
            val open = current
            current = if (open != null && open.length + unit.length <= PASSAGE_LENGTH) {
                Span(open.location, unit.end - open.location)
            } else {
                open?.let(passages::add)
                unit
            }
        }
        current?.let(passages::add)

        return passages.filter { passage ->
            val plain = script.substring(passage.location, passage.end)
            val isTag = BooleanArray(plain.length)
            for (tag in protectedRanges(plain)) for (i in tag.location until minOf(tag.end, plain.length)) isTag[i] = true
            plain.indices.any { !isTag[it] && plain[it].isLetter() }
        }
    }

    // MARK: Checking what the model says

    /** The script being reviewed, and what in it bears on a suggestion. */
    private class Context(
        val text: String,
        /** Tags the model mustn't change, or put anything inside. */
        val protected: List<Span>,
        /** The cues already in the script. */
        val cues: List<Span>,
        val emphases: List<Span>,
        /** What starts a new paragraph: a blank line where the script already has them, otherwise a line break. */
        val paragraphBreak: String
    ) {
        /** The script has this cue already, in capitals or not. */
        fun hasCue(words: String): Boolean = cues.any { cue ->
            text.substring(cue.location, cue.end).trim('[', ']', ' ').equals(words, ignoreCase = true)
        }
    }

    internal fun protectedRanges(script: String): List<Span> =
        (TeleprompterParser.cueMatches(script).map { it.range } +
            TeleprompterParser.anchorRanges(script) +
            TeleprompterParser.imageMatches(script).map { it.range } +
            CueCards.separatorRanges(script)).map(Span::of)

    /** The most of each kind kept from one passage, so a review never buries the script in suggestions. */
    private val LIMITS = mapOf(
        ScriptSuggestion.Kind.SPELLING to 6, ScriptSuggestion.Kind.MISSING_WORDS to 3,
        ScriptSuggestion.Kind.REWRITE to 4, ScriptSuggestion.Kind.CUE to 3, ScriptSuggestion.Kind.ANCHOR to 1,
        ScriptSuggestion.Kind.LINE_BREAK to 4, ScriptSuggestion.Kind.BOLD to 1, ScriptSuggestion.Kind.ITALIC to 1
    )

    private const val MARKUP_CHARACTERS = "[]*_"

    private fun String.hasMarkup(): Boolean = any { it in MARKUP_CHARACTERS }
    private fun String.hasNewline(): Boolean = any { it == '\n' || it == '\r' }
    private fun String.wordCount(): Int = split(' ').count { it.isNotEmpty() }

    /**
     * What the model proposed that fits the script. `taken` is where
     * suggestions already are, so no two overlap.
     */
    private suspend fun validated(
        proposals: List<Proposal>,
        passage: Span,
        context: Context,
        language: ScriptLanguage?,
        taken: MutableList<Span>,
        cards: CardBudget?
    ): List<ScriptSuggestion> {
        val kept = mutableListOf<ScriptSuggestion>()
        val counts = mutableMapOf<ScriptSuggestion.Kind, Int>()

        for (proposal in proposals) {
            val kind = proposal.kind
            // Cards are turned, not jumped through.
            if (cards != null && kind == ScriptSuggestion.Kind.ANCHOR) continue
            if ((counts[kind] ?: 0) >= (LIMITS[kind] ?: 0)) continue
            var range = locate(proposal.text, passage, context.text) ?: continue
            if (kind == ScriptSuggestion.Kind.BOLD || kind == ScriptSuggestion.Kind.ITALIC) {
                range = trimmingPunctuation(context.text, range)
            }
            if (range.length == 0) continue
            // Words put back are checked against the tags where they go.
            if (kind != ScriptSuggestion.Kind.MISSING_WORDS && kind != ScriptSuggestion.Kind.REWRITE &&
                context.protected.any { it.overlaps(range) }
            ) continue
            val suggestion = suggestion(kind, range, proposal.value, context, language) ?: continue
            if (taken.any { it.overlaps(suggestion.range) }) continue
            if (kind == ScriptSuggestion.Kind.CUE && !hasRoomForCue(suggestion.range.end, context, kept)) continue
            if (cards != null && !cards.takes(suggestion)) continue
            kept.add(suggestion)
            taken.add(suggestion.range)
            counts[kind] = (counts[kind] ?: 0) + 1
        }
        return kept
    }

    /** No cue already in the script, or kept from this passage, close by. */
    private fun hasRoomForCue(location: Int, context: Context, kept: List<ScriptSuggestion>): Boolean {
        val nearby = context.cues.map { it.location } +
            kept.filter { it.kind == ScriptSuggestion.Kind.CUE }.map { it.range.end }
        return nearby.none { kotlin.math.abs(it - location) < CUE_SPACING }
    }

    /** Where the words the model copied are in the passage: whole words, on one line. */
    private fun locate(words: String, passage: Span, text: String): Span? {
        val trimmed = words.trim()
        if (trimmed.isEmpty() || trimmed.hasNewline()) return null
        var from = passage.location
        while (from < passage.end) {
            val found = text.indexOf(trimmed, from)
            if (found < 0 || found + trimmed.length > passage.end) return null
            if (isWordBoundary(text, found) && isWordBoundary(text, found + trimmed.length)) {
                return Span(found, trimmed.length)
            }
            from = found + 1
        }
        return null
    }

    private suspend fun suggestion(
        kind: ScriptSuggestion.Kind,
        range: Span,
        value: String,
        context: Context,
        language: ScriptLanguage?
    ): ScriptSuggestion? {
        val text = context.text
        val original = text.substring(range.location, range.end)
        val trimmedValue = value.trim()

        when (kind) {
            ScriptSuggestion.Kind.SPELLING -> {
                // The model sometimes sets its fix in bold; the fix is the words.
                val fixed = trimmedValue.filter { it != '*' && it != '_' }
                // A fix, not a rewrite: a few words, changed by a few letters.
                if (fixed.isEmpty() || fixed == original || fixed.hasMarkup() || fixed.hasNewline() ||
                    original.hasMarkup() || original.wordCount() > 10 ||
                    editDistance(original, fixed) > maxOf(2, original.length / 3) ||
                    ScriptLanguage.changes(original, fixed, language)
                ) return null
                return ScriptSuggestion(kind, range, original, fixed)
            }

            ScriptSuggestion.Kind.MISSING_WORDS, ScriptSuggestion.Kind.REWRITE -> {
                // Only the words that differ, so the rest of the line stays.
                // A pause the model writes as a cue is taken as a dash, which
                // becomes the cue below.
                val pause = pauseWord(language, context)
                val fixed = trimmedValue.filter { it != '*' && it != '_' }
                    .replace("[pause]", " — ", ignoreCase = true)
                    .replace("[$pause]", " — ", ignoreCase = true)
                    .trim { it in "\"“”«»" || it == ' ' || it == '\t' }
                val change = wordChange(original, range, fixed) ?: return null
                // All of it, then only the words that differ: a sentence in
                // English can be put after one that's kept as it was.
                if (ScriptLanguage.changes(original, fixed, language) ||
                    ScriptLanguage.changes(original, change.second, language)
                ) return null
                if (change.second.hasMarkup() || change.second.hasNewline()) return null
                if (text.substring(change.first.location, change.first.end).hasMarkup()) return null
                if (context.protected.any {
                        it.overlaps(change.first) ||
                            (it.location < change.first.location && change.first.location < it.end)
                    }
                ) return null
                return ScriptSuggestion(
                    kind, change.first, text.substring(change.first.location, change.first.end),
                    pausingAtDashes(change.second, pause)
                )
            }

            ScriptSuggestion.Kind.CUE -> {
                // Offered a few, the first is the one.
                val first = trimmedValue.split(',', ';', '/').firstOrNull { it.isNotEmpty() }.orEmpty()
                val written = first.trim { it in "[]. " || it == '\t' }
                val cue = cueWords(written, language, context) ?: return null
                val end = range.end
                if (cue.isEmpty() || cue.length > 30 || cue.wordCount() > 4 || cue.hasMarkup() || cue.hasNewline() ||
                    hasTag(end, context.protected)
                ) return null
                val tag = spacedInsertion(text, TeleprompterParser.cueTag(cue), end).first
                return ScriptSuggestion(kind, Span(end, 0), "", tag)
            }

            ScriptSuggestion.Kind.ANCHOR -> {
                val lineStart = text.lastIndexOf('\n', range.location - 1) + 1
                val before = text.substring(lineStart, range.location)
                if (before.isBlank()) {
                    // At the start of a line, past the first, with none there already.
                    if (lineStart == 0 || hasTag(range.location, context.protected)) return null
                    val tag = spacedInsertion(text, TeleprompterParser.ANCHOR_TAG, range.location).first
                    return ScriptSuggestion(kind, range, original, tag + original)
                }
                // A sentence partway along a line: the new section starts a paragraph of its own.
                val span = breakable(range, context) ?: return null
                return ScriptSuggestion(
                    kind, span, text.substring(span.location, span.end),
                    context.paragraphBreak + TeleprompterParser.ANCHOR_TAG + " " + original
                )
            }

            ScriptSuggestion.Kind.LINE_BREAK -> {
                val lineStart = text.lastIndexOf('\n', range.location - 1) + 1
                val lineEnd = text.indexOf('\n', range.location).let { if (it < 0) text.length else it }
                if (text.substring(lineStart, lineEnd).trim().length < LONG_LINE) return null
                val span = breakable(range, context) ?: return null
                return ScriptSuggestion(kind, span, text.substring(span.location, span.end), context.paragraphBreak + original)
            }

            ScriptSuggestion.Kind.BOLD, ScriptSuggestion.Kind.ITALIC -> {
                if (original.length > 40 || original.wordCount() > 5 || original.hasMarkup() || original.hasNewline() ||
                    context.emphases.any { it.overlaps(range) }
                ) return null
                val marker = (if (kind == ScriptSuggestion.Kind.BOLD) EmphasisStyle.BOLD else EmphasisStyle.ITALIC).marker
                return ScriptSuggestion(kind, range, original, marker + original + marker)
            }
        }
    }

    /** The word for a pause: the script's own, if it says [pause] already, otherwise its language's. */
    private fun pauseWord(language: ScriptLanguage?, context: Context): String =
        if (context.hasCue("pause")) "pause" else language?.pause ?: "pause"

    /** The cues the model is given as examples, which it's quickest to fall back on. */
    private val ENGLISH_CUES = setOf("breathe", "smile", "slow down", "look up")

    /**
     * The cue as the script would say it. The model slips into English for
     * these most of all: a pause is put in the script's language, and
     * anything else in English is dropped, unless it's one of the script's.
     */
    private suspend fun cueWords(cue: String, language: ScriptLanguage?, context: Context): String? {
        if (cue.equals("pause", ignoreCase = true)) return pauseWord(language, context)
        if (language == null || language.isEnglish || context.hasCue(cue)) return cue
        if (cue.lowercase() in ENGLISH_CUES || ScriptLanguage.changes("", cue, language)) return null
        return cue
    }

    /**
     * `words` with the space before them, where they start a sentence
     * partway along a line, for a new paragraph to take the space's place.
     * The sentence before can end in a cue, which stays with it.
     */
    private fun breakable(words: Span, context: Context): Span? {
        val text = context.text
        fun isSpace(location: Int) = text[location] == ' ' || text[location] == '\t'

        var start = words.location
        while (start > 0 && isSpace(start - 1)) start--
        if (start >= words.location) return null

        var end = start
        while (true) {
            val cue = context.cues.firstOrNull { it.end == end } ?: break
            end = cue.location
            while (end > 0 && isSpace(end - 1)) end--
        }
        while (end > 0 && text[end - 1] in "\"')»”’") end--
        if (end <= 0 || text[end - 1] !in ".!?…。！？") return null
        return Span(start, words.end - start)
    }

    /**
     * A dash the model wrote between words, as a `pause` cue: in a script
     * read aloud, that's what a dash is for. A dash inside a word stays.
     */
    private fun pausingAtDashes(text: String, word: String): String {
        val pause = " ${TeleprompterParser.cueTag(word)} "
        var result = Regex("""\s*—\s*|\s+[–-]\s+""").replace(text, pause)
        if (result == text) return text
        result = Regex(" {2,}").replace(result, " ")
        // Spaces at either end only where there were some to begin with.
        if (!text.startsWith(" ")) result = result.trimStart(' ')
        if (!text.endsWith(" ")) result = result.trimEnd(' ')
        return result
    }

    internal data class BrokenLine(val line: String, val startsPartway: Boolean, val stopsPartway: Boolean)

    /**
     * Lines that look cut short: a paragraph of its own that starts with a
     * small letter, or stops without anything to end a sentence. Tags don't
     * count as words, and a line of only tags ends a paragraph.
     */
    internal fun incompleteLines(passage: String): List<BrokenLine> {
        val lines = passage.lines().let { if (passage.endsWith("\n")) it.dropLast(1) else it }
            .map { it.trimEnd('\r') }
        val words = lines.map { line ->
            val text = StringBuilder(line)
            for (tag in protectedRanges(line).sortedByDescending { it.location }) {
                if (tag.end <= text.length) text.replace(tag.location, tag.end, " ")
            }
            text.toString().trim { it == ' ' || it == '\t' }
        }
        val enders = ".!?…:;\"”’')»。！？"

        val suspects = mutableListOf<BrokenLine>()
        for ((index, line) in words.withIndex()) {
            if (line.isEmpty()) continue
            val startsParagraph = index == 0 || words[index - 1].isEmpty()
            val endsParagraph = index == words.size - 1 || words[index + 1].isEmpty()
            val startsPartway = startsParagraph && Character.isLowerCase(line.codePointAt(0))
            val stopsPartway = endsParagraph && line.last() !in enders && line.wordCount() >= 3
            if (startsPartway || stopsPartway) {
                suspects.add(BrokenLine(lines[index].trim { it == ' ' || it == '\t' }, startsPartway, stopsPartway))
            }
        }
        return suspects
    }

    /** Where each run of characters between spaces is. */
    private fun wordRanges(text: String): List<Span> {
        val ranges = mutableListOf<Span>()
        var start = -1
        for (index in text.indices) {
            val isSpace = text[index] == ' ' || text[index] == '\t' || Character.isSpaceChar(text[index])
            if (isSpace) {
                if (start >= 0) ranges.add(Span(start, index - start))
                start = -1
            } else if (start < 0) {
                start = index
            }
        }
        if (start >= 0) ranges.add(Span(start, text.length - start))
        return ranges
    }

    /**
     * What differs between `original`, at `range` in the script, and
     * `fixed`, word by word: the stretch to replace and what goes there.
     * Null for no change.
     */
    private fun wordChange(original: String, range: Span, fixed: String): Pair<Span, String>? {
        val aWords = wordRanges(original)
        val bWords = wordRanges(fixed)
        val aText = aWords.map { original.substring(it.location, it.end) }
        val bText = bWords.map { fixed.substring(it.location, it.end) }
        if (aWords.isEmpty() || bWords.isEmpty()) return null

        var prefix = 0
        while (prefix < aText.size && prefix < bText.size && aText[prefix] == bText[prefix]) prefix++
        var suffix = 0
        while (suffix < aText.size - prefix && suffix < bText.size - prefix &&
            aText[aText.size - 1 - suffix] == bText[bText.size - 1 - suffix]
        ) suffix++
        val removed = aText.size - prefix - suffix
        val added = bText.size - prefix - suffix
        if (added + removed == 0) return null

        if (added == 0) {
            // Only taken out, with the space beside them, but never every word.
            if (removed >= aText.size) return null
            val last = aWords[aText.size - 1 - suffix]
            val start = if (prefix > 0) aWords[prefix - 1].end else aWords[0].location
            val end = if (prefix > 0) last.end else aWords[prefix + removed].location
            return Span(range.location + start, end - start) to ""
        }

        val words = fixed.substring(bWords[prefix].location, bWords[bText.size - 1 - suffix].end)
        if (removed > 0) {
            val start = aWords[prefix].location
            val end = aWords[aText.size - 1 - suffix].end
            return Span(range.location + start, end - start) to words
        }
        // Only put in: ahead of the first word, or after the one before.
        if (prefix == 0) return Span(range.location + aWords[0].location, 0) to "$words "
        return Span(range.location + aWords[prefix - 1].end, 0) to " $words"
    }

    /** A tag right at `location`, give or take a space, so another isn't put beside it. */
    private fun hasTag(location: Int, protected: List<Span>): Boolean =
        protected.any { it.location <= location + 2 && location - 2 <= it.end }

    /** Nothing that's part of a word on either side of `location`. */
    private fun isWordBoundary(text: String, location: Int): Boolean {
        if (location <= 0 || location >= text.length) return true
        return !text[location - 1].isLetterOrDigit() || !text[location].isLetterOrDigit()
    }

    /** `range` without the spaces and punctuation at either end. */
    private fun trimmingPunctuation(text: String, range: Span): Span {
        fun isEdge(c: Char) = c == ' ' || c == '\t' || when (Character.getType(c).toByte()) {
            Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
            Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION,
            Character.OTHER_PUNCTUATION -> true
            else -> false
        }
        var start = range.location
        var end = range.end
        while (start < end && isEdge(text[start])) start++
        while (end > start && isEdge(text[end - 1])) end--
        return Span(start, end - start)
    }

    /** Letters added, taken out or changed to turn `a` into `b`. */
    private fun editDistance(a: String, b: String): Int {
        if (a.isEmpty()) return b.length
        if (b.isEmpty()) return a.length
        var previous = IntArray(b.length + 1) { it }
        for (i in 1..a.length) {
            val current = IntArray(b.length + 1)
            current[0] = i
            for (j in 1..b.length) {
                current[j] = if (a[i - 1] == b[j - 1]) previous[j - 1]
                else 1 + minOf(previous[j - 1], previous[j], current[j - 1])
            }
            previous = current
        }
        return previous[b.length]
    }

    /**
     * The text to splice in for `tag` at `location`, spaced so it doesn't
     * run into the words either side of it.
     */
    private fun spacedInsertion(text: String, tag: String, location: Int): Pair<String, Int> {
        val previous = text.getOrNull(location - 1)
        val next = text.getOrNull(location)
        val leading = if (previous != null && !previous.isWhitespace()) " " else ""
        val trailing = if (next != null && !next.isWhitespace()) " " else ""
        return leading + tag + trailing to leading.length
    }
}

// MARK: - Cards

/**
 * How much more each card of a deck can hold, so the suggestions for it,
 * taken together, never run it past its limit.
 */
private class CardBudget(script: String, limit: Int) {
    private val cards = CueCards.cardRanges(script).map(Span::of)
    private val room = cards.map { limit - CueCards.measure(script.substring(it.location, it.end), limit).length }.toMutableList()

    /** Whether the card the suggestion is on has room for what it adds, and if so, count it as taken. */
    fun takes(suggestion: ScriptSuggestion): Boolean {
        val index = cards.indexOfFirst { it.location <= suggestion.range.location && suggestion.range.end <= it.end }
        if (index < 0) return false
        val limit = Int.MAX_VALUE / 2
        val added = CueCards.measure(suggestion.replacement, limit).length - CueCards.measure(suggestion.original, limit).length
        if (added <= 0) return true
        if (added > room[index]) return false
        room[index] -= added
        return true
    }
}

/** The kind, said as what accepting it does, for TalkBack. */
fun ScriptSuggestion.Kind.actionName(context: Context): String = context.getString(
    when (this) {
        ScriptSuggestion.Kind.SPELLING -> R.string.fix_spelling
        ScriptSuggestion.Kind.MISSING_WORDS -> R.string.add_missing_words
        ScriptSuggestion.Kind.REWRITE -> R.string.rewrite
        ScriptSuggestion.Kind.CUE -> R.string.add_cue
        ScriptSuggestion.Kind.ANCHOR -> R.string.add_anchor
        ScriptSuggestion.Kind.LINE_BREAK -> R.string.add_line_break
        ScriptSuggestion.Kind.BOLD -> R.string.make_bold
        ScriptSuggestion.Kind.ITALIC -> R.string.make_italic
    }
)
