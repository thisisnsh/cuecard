package com.thisisnsh.cuecard.android.services

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.icu.text.BreakIterator
import android.icu.util.ULocale
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.LocaleList
import android.os.Looper
import android.os.SystemClock
import android.speech.ModelDownloadListener
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.view.textclassifier.TextClassificationManager
import android.view.textclassifier.TextLanguage
import androidx.annotation.RequiresApi
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.ScriptMode
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.text.Normalizer
import java.util.Locale
import kotlin.coroutines.resume
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * Voice Control: the teleprompter listens to the reader and keeps the
 * words being said on the reading line, instead of scrolling at a set speed,
 * and cards turn as each one's words are said. Speech is recognized on the phone, by Android's on-device recognizer, and
 * never leaves it.
 *
 * Lives on the main thread, as `SpeechRecognizer` has to.
 */
class VoiceFollower(
    context: Context,
    /** Listening for the teleprompter, or for cards. */
    private val mode: ScriptMode = ScriptMode.TELEPROMPTER
) {
    sealed interface Status {
        data object Idle : Status
        /**
         * The script's language, named here, is on its way to the phone.
         * Listening starts once it's there.
         */
        data class Downloading(val language: String) : Status
        data object Listening : Status
        /** Listening can't start, or stopped, and why, for the reader. */
        data class Unavailable(
            val reason: String,
            /** The microphone was refused, which the Settings app can undo. */
            val isDenied: Boolean = false
        ) : Status
    }

    companion object {
        /**
         * The phone can recognize speech without the internet, and tell which
         * languages it can. Android 13 added asking which languages are on the
         * phone, and hints for the script's rarer words.
         */
        fun isSupported(context: Context): Boolean =
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                SpeechRecognizer.isOnDeviceRecognitionAvailable(context)

        fun hasMicrophonePermission(context: Context): Boolean =
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) ==
                PackageManager.PERMISSION_GRANTED

        /**
         * Errors in a row, with nothing heard between them, before listening
         * gives up. Silence isn't one: it just starts over.
         */
        private const val ERRORS_BEFORE_GIVING_UP = 5

        /**
         * Listening that ends this soon with nothing heard never really
         * listened, where silence takes a few seconds to be given up on.
         */
        private const val QUICK_END_MILLIS = 1_000L

        /** How long to wait after one of those, and how many in a row before giving up. */
        private const val QUICK_END_WAIT_MILLIS = 500L
        private const val QUICK_ENDS_BEFORE_GIVING_UP = 10

        /** Letters only Persian uses, and only Arabic, to tell the two apart. */
        private const val PERSIAN_LETTERS = "پچژگکی"
        private const val ARABIC_LETTERS = "يكة"

        /** Languages on their way to the phone, by tag. */
        private val downloads = mutableMapOf<String, CompletableDeferred<DownloadResult>>()

        /**
         * What the script is written in, as the phone's own on-device language
         * detection reads it, or else the phone's language. Detection can take
         * Persian for Arabic, so Arabic that uses more of Persian's own letters
         * than of Arabic's counts as Persian.
         */
        @RequiresApi(Build.VERSION_CODES.Q)
        suspend fun scriptLanguage(context: Context, text: String): ULocale = withContext(Dispatchers.Default) {
            val detected = runCatching {
                val classifier = context.getSystemService(TextClassificationManager::class.java)?.textClassifier
                val result = classifier?.detectLanguage(TextLanguage.Request.Builder(text.take(4000)).build())
                if (result == null || result.localeHypothesisCount == 0) {
                    null
                } else {
                    (0 until result.localeHypothesisCount)
                        .map { result.getLocale(it) }
                        .maxByOrNull { result.getConfidenceScore(it) }
                }
            }.getOrNull()
            val language = detected ?: ULocale.forLocale(Locale.getDefault())
            if (language.language != "ar") return@withContext language
            if (isPersian(text)) ULocale.forLanguageTag("fa") else language
        }

        /** Whether what was taken for Arabic uses more of Persian's own letters than of Arabic's. */
        internal fun isPersian(text: String): Boolean =
            text.count { it in PERSIAN_LETTERS } > text.count { it in ARABIC_LETTERS }
    }

    private val context = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())

    var status: Status by mutableStateOf(Status.Idle)
        private set

    val isListening: Boolean get() = status == Status.Listening

    /** Listening, or about to once the script's language is downloaded. */
    val isActive: Boolean get() = isListening || status is Status.Downloading

    /** How the session went, to report alongside the reader's rating. */
    var metrics = VoiceSessionMetrics(mode)
        private set

    /** Called with each character of the script the voice has reached. */
    var onProgress: ((Int) -> Unit)? = null

    /**
     * Where the reading line is now, so a drag or a jump by hand is followed
     * from where it left the script.
     */
    var readingCharacter: (() -> Int?)? = null

    private var recognizer: SpeechRecognizer? = null
    private var intent: Intent? = null
    private var tracker: VoiceTracker? = null
    private var contextualWords: ArrayList<String> = ArrayList()
    private var listeningSince: Long? = null
    private var errorsInARow = 0
    private var hasHeardAudio = false
    /** When the recognizer was last asked to listen, and how many times in a row it ended at once. */
    private var askedAt = 0L
    private var quickEnds = 0

    /**
     * Bumped for every start and stop, so a late callback from a recognizer
     * that was replaced is ignored, and a start still choosing a language
     * gives up if it was stopped or started again.
     */
    private var generation = 0

    /** Start listening for `text`, the script as the teleprompter sets it. */
    suspend fun start(text: String) {
        if (isListening) return
        generation += 1
        val current = generation
        if (tracker?.text != text) {
            tracker = VoiceTracker(text)
            contextualWords = ArrayList(VoiceTracker.distinctiveWords(text))
        }

        if (!hasMicrophonePermission(context)) {
            microphoneDenied()
            return
        }
        if (!isSupported(context) || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            unavailable(R.string.voice_language_unsupported, "unsupported_device")
            return
        }

        val language = scriptLanguage(context, text)
        val code = language.language.ifEmpty { "unknown" }
        metrics.scriptLanguage = code
        var choice = chooseLanguage(language)
        if (current != generation) return
        if (choice is LanguageChoice.Download && Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val name = languageName(choice.tag)
            status = Status.Downloading(name)
            val result = download(choice.tag)
            if (current != generation) return
            when (result) {
                DownloadResult.DONE -> choice = chooseLanguage(language)
                DownloadResult.SCHEDULED -> {
                    unavailable(R.string.voice_downloading_language, "download_scheduled_$code")
                    return
                }
                DownloadResult.FAILED -> {
                    downloadFailed(name, code)
                    return
                }
            }
            if (current != generation) return
            if (choice !is LanguageChoice.Ready) {
                downloadFailed(name, code)
                return
            }
        }
        when (choice) {
            is LanguageChoice.Ready -> begin(choice.tag, current)
            is LanguageChoice.Download -> {
                // Before Android 14 there's no telling when it's done: the
                // system downloads it, and the next start uses it.
                runCatching {
                    SpeechRecognizer.createOnDeviceSpeechRecognizer(context).apply {
                        triggerModelDownload(recognizerIntent(choice.tag))
                        destroy()
                    }
                }
                unavailable(R.string.voice_downloading_language, "downloading_language_$code")
            }
            LanguageChoice.Unsupported -> unavailable(R.string.voice_language_unsupported, "unsupported_language_$code")
        }
    }

    private fun downloadFailed(language: String, code: String) {
        stop()
        status = Status.Unavailable(AppStrings.get(R.string.voice_download_failed, language))
        log("download_failed_$code")
    }

    /** The microphone was refused, so there's nothing to listen with. */
    fun microphoneDenied() {
        stop()
        status = Status.Unavailable(AppStrings.get(R.string.voice_allow_mic), isDenied = true)
        log("denied")
    }

    /** Stop listening. What's been heard so far still counts toward the session. */
    fun stop() {
        listeningSince?.let { metrics.listenedSeconds += (SystemClock.elapsedRealtime() - it) / 1000.0 }
        listeningSince = null
        generation += 1
        handler.removeCallbacksAndMessages(null)
        recognizer?.let {
            it.cancel()
            it.destroy()
        }
        recognizer = null
        intent = null
        if (isActive) status = Status.Idle
    }

    /** Back to the top of the script: the next words are looked for from there. */
    fun restart() {
        tracker?.reset()
    }

    /** The session's numbers, handed over once, and a fresh count for the next. */
    fun takeMetrics(): VoiceSessionMetrics {
        stop()
        val taken = metrics
        metrics = VoiceSessionMetrics(mode)
        return taken
    }

    // MARK: Recognition

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private fun begin(language: String, session: Int) {
        val recognizer = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        this.recognizer = recognizer
        metrics.listeningLanguage = language
        intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
            .putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            .putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            .putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            .putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, contextualWords)
        recognizer.setRecognitionListener(Listener(session))
        errorsInARow = 0
        hasHeardAudio = false
        quickEnds = 0
        status = Status.Listening
        listeningSince = SystemClock.elapsedRealtime()
        listen(session)
    }

    /**
     * The recognizer runs until it decides an utterance is over, then starts
     * again, for as long as listening goes on.
     */
    private fun listen(session: Int, afterMillis: Long = 0) {
        handler.postDelayed({
            if (session != generation || !isListening) return@postDelayed
            val intent = intent ?: return@postDelayed
            askedAt = SystemClock.elapsedRealtime()
            runCatching { recognizer?.startListening(intent) }
        }, afterMillis)
    }

    /**
     * A round of listening ended with nothing heard. Silence just starts
     * over; a recognizer that keeps ending at once is given a moment each
     * time, then given up on, rather than asked again without end.
     */
    private fun endedWithNothing(session: Int) {
        if (SystemClock.elapsedRealtime() - askedAt >= QUICK_END_MILLIS) {
            quickEnds = 0
            listen(session)
            return
        }
        quickEnds += 1
        if (quickEnds >= QUICK_ENDS_BEFORE_GIVING_UP) {
            unavailable(stoppedReason, "recognition_failed")
        } else {
            listen(session, afterMillis = QUICK_END_WAIT_MILLIS)
        }
    }

    /** Only the teleprompter has a Play button to pick up again with. */
    private val stoppedReason: Int
        get() = if (mode == ScriptMode.CARDS) R.string.voice_microphone_stopped_cards else R.string.voice_microphone_stopped

    private inner class Listener(private val session: Int) : RecognitionListener {
        override fun onReadyForSpeech(params: Bundle?) {
            if (session == generation) hasHeardAudio = true
        }

        override fun onBeginningOfSpeech() = Unit
        override fun onRmsChanged(rmsdB: Float) = Unit
        override fun onBufferReceived(buffer: ByteArray?) = Unit
        override fun onEndOfSpeech() = Unit
        override fun onEvent(eventType: Int, params: Bundle?) = Unit

        override fun onPartialResults(partialResults: Bundle?) {
            if (session != generation) return
            heard(partialResults)
        }

        override fun onResults(results: Bundle?) {
            if (session != generation) return
            errorsInARow = 0
            if (heard(results)) listen(session) else endedWithNothing(session)
        }

        override fun onError(error: Int) {
            if (session != generation || !isListening) return
            when (error) {
                // Nothing said for a while. Listen again.
                SpeechRecognizer.ERROR_NO_MATCH,
                SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> endedWithNothing(session)

                SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> microphoneDenied()

                SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED,
                SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
                    unavailable(R.string.voice_language_unsupported, "unsupported_language")

                else -> {
                    errorsInARow += 1
                    if (errorsInARow >= ERRORS_BEFORE_GIVING_UP) {
                        if (hasHeardAudio) {
                            unavailable(stoppedReason, "audio_interrupted", error)
                        } else {
                            unavailable(R.string.voice_microphone_failed, "audio_failed", error)
                        }
                    } else {
                        // Busy, or the microphone taken a moment by another
                        // recorder, such as the camera. Try again shortly.
                        recognizer?.cancel()
                        listen(session, afterMillis = 300L * errorsInARow)
                    }
                }
            }
        }
    }

    /** Whether there were words in what was heard. */
    private fun heard(results: Bundle?): Boolean {
        val said = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull() ?: return false
        val words = VoiceTracker.words(said)
        if (words.isEmpty()) return false
        errorsInARow = 0
        quickEnds = 0
        val tracker = tracker ?: return true
        readingCharacter?.invoke()?.let { tracker.sync(it) }
        metrics.wordsHeard = max(metrics.wordsHeard, words.size)
        tracker.advance(words)?.let { character ->
            metrics.moves += 1
            onProgress?.invoke(character)
        }
        metrics.progress = tracker.progress
        return true
    }

    /** `error` is the recognizer's own code, if it gave one. */
    private fun unavailable(reason: Int, problem: String, error: Int? = null) {
        stop()
        status = Status.Unavailable(AppStrings.get(reason))
        log(problem, error)
    }

    /** CueCard's camera or audio recorder is open while listening, for a report. */
    fun noteRecorder() {
        metrics.usedRecorder = true
    }

    private fun log(problem: String, error: Int? = null) {
        val detail = if (error == null) problem else "$problem error $error"
        if (detail !in metrics.problems) metrics.problems += detail
        SupportDetails.recordProblem("Voice Control $detail")
        AnalyticsEvents.logButtonClick("follow_voice_unavailable", mode.rawValue, mapOf("reason" to problem))
    }

    // MARK: Language

    private sealed interface LanguageChoice {
        data class Ready(val tag: String) : LanguageChoice
        /** Not on the phone yet, but it can be downloaded, or already is being. */
        data class Download(val tag: String) : LanguageChoice
        data object Unsupported : LanguageChoice
    }

    private enum class DownloadResult { DONE, SCHEDULED, FAILED }

    /**
     * A language for the script the phone can recognize without the internet.
     * It has to write the way the script is written, since what it hears is
     * matched against the script's words: Simplified Chinese can't be followed
     * by a recognizer that writes Traditional. Among those, the reader's own
     * way of speaking comes first, from their phone's languages, then its
     * region. Else one that can be downloaded.
     */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private suspend fun chooseLanguage(language: ULocale): LanguageChoice {
        val support = recognitionSupport(language.toLanguageTag())
            // The phone didn't say what it has. Ask for the script's own
            // language, and let the recognizer say if it can't.
            ?: return LanguageChoice.Ready(language.toLanguageTag())

        val writing = writing(language.toLanguageTag())
        val preferred = LocaleList.getDefault().let { list -> (0 until list.size()).map { list[it] } }
        val region = Locale.getDefault().country
        val languageCode = baseLanguage(language.language)
        fun rank(tag: String): Int {
            val locale = Locale.forLanguageTag(tag)
            val index = preferred.indexOfFirst {
                baseLanguage(it.language) == baseLanguage(locale.language) && it.country == locale.country
            }
            if (index >= 0) return index
            val sameLanguage = baseLanguage(locale.language) == languageCode
            if (sameLanguage && locale.country == region) return preferred.size
            return preferred.size + if (sameLanguage) 1 else 2
        }
        fun ordered(tags: List<String>): List<String> =
            tags.filter { writing(it) == writing }
                .sortedWith(compareBy<String> { rank(it) }.thenBy { it })

        ordered(support.installedOnDeviceLanguages).firstOrNull()?.let { return LanguageChoice.Ready(it) }
        ordered(support.pendingOnDeviceLanguages).firstOrNull()?.let { return LanguageChoice.Download(it) }
        val downloadable = ordered(support.supportedOnDeviceLanguages).firstOrNull()
            ?: return LanguageChoice.Unsupported
        return LanguageChoice.Download(downloadable)
    }

    /**
     * Downloads what it takes to recognize `tag` on the phone. It carries on
     * if listening is stopped, to be there next time, and starting again
     * while it's on its way waits for it rather than asking twice.
     */
    @RequiresApi(Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
    private suspend fun download(tag: String): DownloadResult {
        downloads[tag]?.let { return it.await() }
        val result = CompletableDeferred<DownloadResult>()
        downloads[tag] = result
        val recognizer = runCatching { SpeechRecognizer.createOnDeviceSpeechRecognizer(context) }.getOrNull()
        if (recognizer == null) {
            result.complete(DownloadResult.FAILED)
        } else {
            fun finish(outcome: DownloadResult) {
                if (result.complete(outcome)) recognizer.destroy()
            }
            runCatching {
                recognizer.triggerModelDownload(
                    recognizerIntent(tag),
                    ContextCompat.getMainExecutor(context),
                    object : ModelDownloadListener {
                        override fun onProgress(completedPercent: Int) = Unit
                        override fun onSuccess() = finish(DownloadResult.DONE)
                        override fun onScheduled() = finish(DownloadResult.SCHEDULED)
                        override fun onError(error: Int) = finish(DownloadResult.FAILED)
                    }
                )
            }.onFailure { finish(DownloadResult.FAILED) }
        }
        return try {
            result.await()
        } finally {
            if (result.isCompleted) downloads.remove(tag)
        }
    }

    /** A language's name for the reader, such as "Arabic". */
    private fun languageName(tag: String): String {
        val locale = Locale.forLanguageTag(tag)
        return Locale(locale.language).getDisplayLanguage(Locale.getDefault())
            .replaceFirstChar { it.titlecase(Locale.getDefault()) }
            .ifEmpty { tag }
    }

    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private suspend fun recognitionSupport(tag: String): RecognitionSupport? {
        val recognizer = runCatching { SpeechRecognizer.createOnDeviceSpeechRecognizer(context) }.getOrNull()
            ?: return null
        return try {
            suspendCancellableCoroutine { continuation ->
                recognizer.checkRecognitionSupport(
                    recognizerIntent(tag),
                    ContextCompat.getMainExecutor(context),
                    object : RecognitionSupportCallback {
                        override fun onSupportResult(recognitionSupport: RecognitionSupport) {
                            if (continuation.isActive) continuation.resume(recognitionSupport)
                        }

                        override fun onError(error: Int) {
                            if (continuation.isActive) continuation.resume(null)
                        }
                    }
                )
            }
        } finally {
            recognizer.destroy()
        }
    }

    private fun recognizerIntent(tag: String): Intent =
        Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            .putExtra(RecognizerIntent.EXTRA_LANGUAGE, tag)

    /**
     * Mandarin, Cantonese and Shanghainese are written in Chinese characters,
     * so they count as Chinese: a script in Chinese can be read aloud in any.
     */
    private fun baseLanguage(code: String): String = when (code) {
        "cmn", "yue", "wuu" -> "zh"
        else -> code
    }

    /** A language and the script it's written in, such as "zh-Hant". */
    private fun writing(tag: String): String {
        val full = ULocale.addLikelySubtags(ULocale.forLanguageTag(tag))
        return "${baseLanguage(full.language)}-${full.script}"
    }
}

/** What a Voice Control session amounted to, for the rating sent after it. */
data class VoiceSessionMetrics(
    /** Read in the teleprompter, or as cards. */
    val mode: ScriptMode = ScriptMode.TELEPROMPTER,
    var listenedSeconds: Double = 0.0,
    /** The most words heard in one stretch of recognition. */
    var wordsHeard: Int = 0,
    /** Times the script was moved on to follow the voice. */
    var moves: Int = 0,
    /** How far through the script the voice got, from 0 to 1. */
    var progress: Double = 0.0,

    // Only for a report, not for analytics.

    /** The code of the language the script is mostly in, such as "fr". */
    var scriptLanguage: String? = null,
    /** The language, and region, it was listened for in, such as "fr-CA". */
    var listeningLanguage: String? = null,
    /** The camera or the audio recorder was open for some of it. */
    var usedRecorder: Boolean = false,
    /** What stopped the listening, or kept it from starting, each kind once. */
    var problems: List<String> = emptyList()
)

// MARK: - Finding the words in the script

/**
 * Finds where in the script the words just heard were said, from the latest
 * few words of what's been recognized.
 *
 * The words are matched in order against a stretch of the script around where
 * the reader was, allowing for words skipped, misheard or not read (a cue is in
 * the text, but not said). Moving back, or far ahead, takes more words in
 * agreement than moving on a little does, so a common word heard again doesn't
 * throw the script about.
 */
class VoiceTracker(val text: String) {
    private class Word(val word: String, val start: Int, val end: Int)

    private val words: List<Word> = segments(text).mapNotNull { (start, end) ->
        val normalized = normalized(text.substring(start, end))
        if (normalized.isEmpty()) null else Word(normalized, start, end)
    }

    /** The last word of the script matched; -1 before any. */
    private var current = -1

    val progress: Double
        get() = if (words.isEmpty()) 0.0 else (current + 1).toDouble() / words.size

    fun reset() {
        current = -1
    }

    /** The reading line was moved by hand: carry on from the word it's at. */
    fun sync(character: Int) {
        if (abs(characterAfterCurrent - character) <= 2) return
        // Everything before the reading line counts as read.
        current = words.indexOfLast { it.start < character }
    }

    /** Where the reading line goes after the current word: the start of the next one. */
    private val characterAfterCurrent: Int
        get() = when {
            current + 1 < words.size -> words[current + 1].start
            words.isEmpty() -> 0
            else -> words.last().end
        }

    /**
     * Match the latest heard words. Returns the character to bring to the
     * reading line, if the voice has moved on.
     */
    fun advance(heard: List<String>): Int? {
        val tail = heard.takeLast(8).map(::normalized).filter { it.isNotEmpty() }
        if (tail.isEmpty() || words.isEmpty()) return null

        val low = max(0, current - 12)
        val high = min(words.size - 1, current + 60)
        if (low > high) return null

        var bestIndex = -1
        var bestScore = 0
        for (end in low..high) {
            if (!matches(words[end].word, tail.last())) continue
            val start = max(0, end - tail.size - 3)
            val score = agreement(tail, words.subList(start, end + 1).map { it.word })
            val needed = if (end < current || end > current + 20) min(4, tail.size) else min(3, tail.size)
            if (score < needed) continue
            // Most in agreement; between equals, the nearest ahead of where the reader was.
            if (bestIndex >= 0) {
                val closer = abs(end - (current + 1)) < abs(bestIndex - (current + 1))
                if (!(score > bestScore || (score == bestScore && closer))) continue
            }
            bestIndex = end
            bestScore = score
        }

        // A word or two on its own only counts right after where the reader is.
        if (bestIndex < 0 || (tail.size < 3 && bestIndex > current + 3)) return null
        if (bestIndex == current) return null
        current = bestIndex
        return characterAfterCurrent
    }

    companion object {
        private val MARKS = Regex("\\p{Mn}+")

        /** The words of `text`, as the tracker compares them. */
        fun words(text: String): List<String> =
            segments(text).map { (start, end) -> normalized(text.substring(start, end)) }.filter { it.isNotEmpty() }

        /**
         * Where each word in `text` starts and ends. Chinese, Japanese and Thai
         * are split by dictionary, as they're written without spaces.
         */
        private fun segments(text: String): List<Pair<Int, Int>> {
            val iterator = BreakIterator.getWordInstance()
            iterator.setText(text)
            val segments = mutableListOf<Pair<Int, Int>>()
            var start = iterator.first()
            var end = iterator.next()
            while (end != BreakIterator.DONE) {
                if (iterator.ruleStatus != BreakIterator.WORD_NONE) segments.add(start to end)
                start = end
                end = iterator.next()
            }
            return segments
        }

        /** The most heard words found in the script stretch in the same order. */
        private fun agreement(heard: List<String>, script: List<String>): Int {
            var previous = IntArray(script.size + 1)
            for (word in heard) {
                val row = IntArray(script.size + 1)
                for (j in 1..script.size) {
                    row[j] = if (matches(script[j - 1], word)) previous[j - 1] + 1 else max(previous[j], row[j - 1])
                }
                previous = row
            }
            return previous.last()
        }

        /**
         * The same word, allowing for a letter misheard in a longer one, or a
         * word still being recognized.
         */
        private fun matches(a: String, b: String): Boolean {
            if (a == b) return true
            if (a.length < 4 || b.length < 4) return false
            if (a.startsWith(b) || b.startsWith(a)) return true
            return a.length == b.length && a.indices.count { a[it] != b[it] } <= 1
        }

        /** Without case, accents or full-width forms, and only letters and digits. */
        private fun normalized(word: String): String =
            plainArabic(
                Normalizer.normalize(word, Normalizer.Form.NFKD)
                    .replace(MARKS, "")
                    .lowercase(Locale.ROOT)
            ).filter { it.isLetterOrDigit() }

        /**
         * Arabic in its plainest spelling, which a script and the recognizer
         * can each write differently: without vowel marks, hamzas on letters
         * or stretched lines, with the endings often swapped for each other
         * made the same, and with digits as 0 to 9. Other words are left as
         * they are.
         */
        private fun plainArabic(word: String): String {
            if (word.none { it.code in 0x0600..0x06FF }) return word
            val plain = StringBuilder()
            for (char in Normalizer.normalize(word, Normalizer.Form.NFD)) {
                when (char) {
                    '\u0640' -> Unit // The line that stretches a word
                    '\u0649' -> plain.append('\u064A') // Alef maksura, as yeh
                    '\u0629' -> plain.append('\u0647') // Teh marbuta, as heh
                    '\u0671' -> plain.append('\u0627') // Alef wasla, as alef
                    else -> when {
                        Character.getType(char) == Character.NON_SPACING_MARK.toInt() -> Unit
                        Character.isDigit(char) -> plain.append(Character.digit(char, 10))
                        else -> plain.append(char)
                    }
                }
            }
            return plain.toString()
        }

        /**
         * Words worth telling the recognizer to expect: the script's longer and
         * rarer ones, like names, which it would otherwise mishear.
         */
        fun distinctiveWords(text: String): List<String> {
            val counts = mutableMapOf<String, Int>()
            for ((start, end) in segments(text)) {
                val word = text.substring(start, end)
                if (word.length >= 5) counts[word] = (counts[word] ?: 0) + 1
            }
            return counts.entries
                .sortedWith(compareBy<Map.Entry<String, Int>> { it.value }.thenBy { it.key })
                .take(100)
                .map { it.key }
        }
    }
}

/**
 * A Voice Control session that has just ended, waiting on the reader to say
 * how it went.
 */
object VoiceFeedback {
    /** Long enough a session to be worth asking about. */
    private const val MINIMUM_SECONDS = 5.0

    var pending: VoiceSessionMetrics? by mutableStateOf(null)

    /** The session as numbers, sent with every rating and report. */
    fun parameters(metrics: VoiceSessionMetrics): Map<String, Any> = mapOf(
        "mode" to metrics.mode.rawValue,
        "listened_seconds" to metrics.listenedSeconds.toInt(),
        "words_heard" to metrics.wordsHeard,
        "moves" to metrics.moves,
        "progress_percent" to Math.round(metrics.progress * 100).toInt()
    )

    /** A session ended. After one long enough to judge, ask how it went. */
    fun finish(metrics: VoiceSessionMetrics) {
        AnalyticsEvents.logEvent("follow_voice_session", parameters(metrics))
        if (metrics.listenedSeconds >= MINIMUM_SECONDS) pending = metrics
    }
}
