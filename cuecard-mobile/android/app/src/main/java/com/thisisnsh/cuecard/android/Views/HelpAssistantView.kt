package com.thisisnsh.cuecard.android.views

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Feedback
import androidx.compose.material.icons.filled.StarOutline
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.mlkit.genai.common.GenAiException
import com.thisisnsh.cuecard.android.AnalyticsEvents
import com.thisisnsh.cuecard.android.AppStrings
import com.thisisnsh.cuecard.android.R
import com.thisisnsh.cuecard.android.models.AppColors
import com.thisisnsh.cuecard.android.modifiers.glassed
import com.thisisnsh.cuecard.android.services.OnDeviceModel
import com.thisisnsh.cuecard.android.services.OnDeviceModelAvailability
import com.thisisnsh.cuecard.android.services.SupportDetails
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.util.UUID

private const val HELP_AI_SCREEN = "help_assistant"

/**
 * The questions asked of Help AI while Help is open, for asking how helpful
 * the answers were once it's closed. Asked once each time Help opens: not
 * again after a rating or report from the chat itself.
 */
internal object HelpFeedback {
    var metrics = HelpChatMetrics()
        private set
    private var hasAsked = false

    fun recordQuestion(question: String) {
        metrics = metrics.copy(questions = metrics.questions + 1, lastQuestion = question, lastAnswer = null)
    }

    fun recordAnswer(answer: String, failed: Boolean) {
        metrics = if (failed) metrics.copy(failed = metrics.failed + 1) else metrics.copy(answered = metrics.answered + 1)
        metrics = metrics.copy(lastAnswer = answer)
    }

    /** The rating was asked for, or an issue reported, from the chat. */
    fun didAsk() {
        hasAsked = true
    }

    /** Help closed: what was asked, if it's still worth asking about, and a fresh start for next time. */
    fun finish(): HelpChatMetrics? {
        val result = metrics.takeIf { it.questions > 0 && !hasAsked }
        metrics = HelpChatMetrics()
        hasAsked = false
        return result
    }
}

/** The row on Help's front page that opens Help AI. */
@Composable
internal fun HelpAIRow(isDark: Boolean, onClick: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickableWithoutRipple(onClick)
            .padding(horizontal = 20.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp)
    ) {
        Icon(
            imageVector = Icons.Filled.AutoAwesome,
            contentDescription = null,
            tint = AppColors.purple(isDark),
            modifier = Modifier.size(22.dp)
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(text = stringResource(R.string.help_ai), fontSize = 17.sp, color = AppColors.textPrimary(isDark))
            Text(text = stringResource(R.string.help_ai_detail), fontSize = 13.sp, color = AppColors.textSecondary(isDark))
        }
        Icon(
            imageVector = Icons.AutoMirrored.Filled.ArrowForward,
            contentDescription = null,
            tint = AppColors.textSecondary(isDark),
            modifier = Modifier.size(18.dp)
        )
    }
}

/**
 * Ask a question and get an answer from Gemini Nano, drawn from the help
 * topics. Nothing asked leaves the phone.
 */
@Composable
internal fun HelpAssistantPage(availability: OnDeviceModelAvailability, isDark: Boolean) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val assistant = remember { HelpAssistant(scope) }
    val listState = rememberLazyListState()
    var question by remember { mutableStateOf("") }
    var isRating by remember { mutableStateOf(false) }
    val isAvailable = availability == OnDeviceModelAvailability.Available
    val trimmed = question.trim()
    val canAsk = trimmed.isNotEmpty() && !assistant.isAnswering && isAvailable

    LaunchedEffect(Unit) {
        AnalyticsEvents.logButtonClick("open", HELP_AI_SCREEN)
        if (availability is OnDeviceModelAvailability.Unavailable) OnDeviceModel.downloadIfNeeded(scope)
    }
    // Leaving the page stops an answer still being written.
    DisposableEffect(Unit) { onDispose { assistant.stop() } }
    LaunchedEffect(assistant.exchanges.size, assistant.exchanges.lastOrNull()?.answer) {
        if (assistant.exchanges.isNotEmpty()) listState.animateScrollToItem(assistant.exchanges.size)
    }

    fun ask(button: String) {
        if (!canAsk) return
        AnalyticsEvents.logButtonClick(button, HELP_AI_SCREEN, mapOf("length" to trimmed.length))
        assistant.ask(trimmed)
        question = ""
    }

    Column(modifier = Modifier.fillMaxSize().imePadding()) {
        LazyColumn(
            state = listState,
            modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp)
        ) {
            item(key = "intro") {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Row(
                        modifier = Modifier.semantics(mergeDescendants = true) {},
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(Icons.Filled.AutoAwesome, null, tint = AppColors.purple(isDark), modifier = Modifier.size(18.dp))
                        Text(
                            text = stringResource(R.string.help_ai),
                            fontSize = 17.sp,
                            fontWeight = FontWeight.SemiBold,
                            color = AppColors.textPrimary(isDark)
                        )
                    }
                    Text(
                        text = (availability as? OnDeviceModelAvailability.Unavailable)?.reason
                            ?: stringResource(R.string.help_ai_intro),
                        fontSize = 15.sp,
                        color = AppColors.textSecondary(isDark)
                    )
                }
            }
            items(assistant.exchanges, key = { it.id }) { exchange ->
                ExchangeView(exchange, isDark)
            }
            if (assistant.exchanges.isNotEmpty() && !assistant.isAnswering) {
                item(key = "feedback") {
                    Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                        FeedbackLink(stringResource(R.string.rate_answers), Icons.Filled.StarOutline, isDark) {
                            AnalyticsEvents.logButtonClick("help_ai_rate", HELP_AI_SCREEN)
                            HelpFeedback.didAsk()
                            isRating = true
                        }
                        FeedbackLink(stringResource(R.string.report_an_issue), Icons.Filled.Feedback, isDark) {
                            AnalyticsEvents.logButtonClick("help_ai_report", HELP_AI_SCREEN)
                            val experience = AIExperience.Help(HelpFeedback.metrics)
                            AnalyticsEvents.logEvent("${experience.metric}_report", experience.parameters)
                            HelpFeedback.didAsk()
                            openLink(context, experience.reportLink(0))
                        }
                    }
                }
            }
        }

        // The question, and the button that asks it.
        Row(
            modifier = Modifier
                .navigationBarsPadding()
                .padding(horizontal = 20.dp, vertical = 12.dp)
                .alpha(if (isAvailable) 1f else 0.5f)
                .glassed(RoundedCornerShape(28.dp), isDark)
                .padding(6.dp),
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Box(modifier = Modifier.weight(1f).padding(start = 12.dp, top = 12.dp, bottom = 12.dp)) {
                if (question.isEmpty()) {
                    Text(stringResource(R.string.ask_a_question), fontSize = 17.sp, color = AppColors.textSecondary(isDark))
                }
                BasicTextField(
                    value = question,
                    onValueChange = { question = it },
                    enabled = isAvailable,
                    maxLines = 4,
                    textStyle = TextStyle(fontSize = 17.sp, color = AppColors.textPrimary(isDark)),
                    cursorBrush = SolidColor(AppColors.textPrimary(isDark)),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { ask("ask_keyboard") }),
                    modifier = Modifier.fillMaxWidth()
                )
            }
            val askLabel = stringResource(R.string.ask)
            Box(
                modifier = Modifier
                    .size(44.dp)
                    .alpha(if (canAsk) 1f else 0.4f)
                    .clip(CircleShape)
                    .background(AppColors.purple(isDark))
                    .clickableWithoutRipple { ask("ask") }
                    .semantics { contentDescription = askLabel },
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = Icons.Filled.ArrowUpward,
                    contentDescription = null,
                    tint = if (isDark) Color.Black else Color.White,
                    modifier = Modifier.size(20.dp)
                )
            }
        }
    }

    if (isRating) {
        AIFeedbackSheet(AIExperience.Help(HelpFeedback.metrics), isDark) { isRating = false }
    }
}

@Composable
private fun ExchangeView(exchange: HelpAssistant.Exchange, isDark: Boolean) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.CenterEnd) {
            Text(
                text = exchange.question,
                fontSize = 17.sp,
                color = if (isDark) Color.Black else Color.White,
                modifier = Modifier
                    .widthIn(max = 320.dp)
                    .clip(RoundedCornerShape(18.dp))
                    .background(AppColors.textPrimary(isDark))
                    .padding(horizontal = 14.dp, vertical = 10.dp)
            )
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Top) {
            Icon(
                Icons.Filled.AutoAwesome,
                null,
                tint = AppColors.purple(isDark),
                modifier = Modifier.padding(top = 3.dp).size(14.dp)
            )
            if (exchange.answer.isEmpty() && exchange.isAnswering) {
                CircularProgressIndicator(
                    color = AppColors.textSecondary(isDark),
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(16.dp)
                )
            } else {
                SelectionContainer {
                    // Without the ** the model sometimes wraps a setting's name in.
                    Text(
                        text = exchange.answer.replace("**", ""),
                        fontSize = 17.sp,
                        color = if (exchange.failed) AppColors.textSecondary(isDark) else AppColors.textPrimary(isDark)
                    )
                }
            }
        }
    }
}

@Composable
private fun FeedbackLink(
    title: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    isDark: Boolean,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .heightIn(min = 44.dp)
            .clickableWithoutRipple(onClick),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp)
    ) {
        Icon(icon, null, tint = AppColors.textSecondary(isDark), modifier = Modifier.size(16.dp))
        Text(title, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = AppColors.textSecondary(isDark))
    }
}

// MARK: - Answering

/** The questions asked and their answers, as the model writes them. */
internal class HelpAssistant(private val scope: CoroutineScope) {
    data class Exchange(
        val question: String,
        val answer: String = "",
        val isAnswering: Boolean = true,
        /** No answer could be given; `answer` says why. */
        val failed: Boolean = false,
        val id: String = UUID.randomUUID().toString()
    )

    var exchanges by mutableStateOf<List<Exchange>>(emptyList())
        private set
    private var task: Job? = null

    val isAnswering: Boolean get() = exchanges.lastOrNull()?.isAnswering == true

    fun stop() {
        task?.cancel()
        task = null
        if (isAnswering) update(exchanges.last().id) { it.copy(isAnswering = false) }
    }

    fun ask(question: String) {
        HelpFeedback.recordQuestion(question)
        val exchange = Exchange(question)
        exchanges = exchanges + exchange
        task = scope.launch {
            try {
                var written = ""
                HelpAnswerer.answer(question).collect { answer ->
                    written = answer
                    update(exchange.id) { it.copy(answer = answer) }
                }
                update(exchange.id) { it.copy(isAnswering = false) }
                HelpFeedback.recordAnswer(written, failed = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                val message = HelpAnswerer.message(e)
                update(exchange.id) { it.copy(answer = message, failed = true, isAnswering = false) }
                HelpFeedback.recordAnswer(message, failed = true)
                SupportDetails.recordProblem("Help AI", e)
            }
        }
    }

    private fun update(id: String, change: (Exchange) -> Exchange) {
        exchanges = exchanges.map { if (it.id == id) change(it) else it }
    }
}

/**
 * Answers from CueCard's help: all of it, where it fits in what the model
 * reads at once, and otherwise the sections most likely to answer.
 */
private object HelpAnswerer {
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    /** What's said when help doesn't cover the question, naming the links in Help as they're shown. */
    private val notFound: String get() = AppStrings.get(R.string.help_ai_not_found)

    private fun instructions(sections: List<HelpSection>): String = """
        You answer questions about CueCard, an Android app for reading a script from a teleprompter or from cards while speaking or recording. Answer from CueCard's help, below, even when the question words things differently than the help does. Never name a button, setting or feature that isn't in the help. Answer in one to three sentences of plain text, without Markdown, naming the buttons and settings to tap and where they are. If the question is too vague to answer, ask in one sentence what the user is trying to do. If the help doesn't answer the question, or it isn't about CueCard, reply only with: "$notFound" Always answer in the language of the question.

        CueCard's help:
        ${AllHelp.text(sections)}
    """.trimIndent()

    private suspend fun request(instructions: String, prompt: String, temperature: Float = 0.3f) =
        OnDeviceModel.request(instructions, prompt, temperature, maxOutputTokens = 256)

    /** The answer as it's written, each time a little more of it. */
    fun answer(question: String): Flow<String> = flow {
        val model = OnDeviceModel.model
        var sections = AllHelp.sections
        val whole = request(instructions(sections), question)
        val limit = runCatching { model.getTokenLimit() }.getOrDefault(4000)
        val fits = runCatching { model.countTokens(whole).totalTokens <= limit }.getOrDefault(true)
        if (!fits) sections = sectionsFor(question, limit)

        // Asked again with one section fewer each time it's too much to read.
        while (true) {
            var text = ""
            try {
                model.generateContentStream(request(instructions(sections), question)).collect { chunk ->
                    text += chunk.candidates.firstOrNull()?.text.orEmpty()
                    emit(text)
                }
                return@flow
            } catch (e: GenAiException) {
                if (e.errorCode != GenAiException.ErrorCode.REQUEST_TOO_LARGE || sections.size <= 1 || text.isNotEmpty()) throw e
                sections = if (sections == AllHelp.sections) sectionsFor(question, limit) else sections.dropLast(1)
            }
        }
    }

    /**
     * The sections most likely to answer `question`, as many as fit, in
     * the order help lists them: the ones the model picks, then those
     * with the most words of the question in them.
     */
    private suspend fun sectionsFor(question: String, limit: Int): List<HelpSection> {
        val all = AllHelp.sections
        val scores = IntArray(all.size)

        val picker = """
            CueCard is an Android app for reading a script from a teleprompter or from cards while speaking or recording. Pick the sections of its help that could answer the user's question: at most three, most likely first. Pick none if the question isn't about using CueCard.

            Sections:
            ${all.joinToString("\n") { section -> "${section.id}: ${section.title} (${section.summary}). Topics: " + section.topics.joinToString("; ") { it.title } + "." }}

            Answer with JSON only, like {"sections": ["writing", "cards"]}.
        """.trimIndent()
        runCatching {
            val text = OnDeviceModel.model.generateContent(request(picker, question, temperature = 0f))
                .candidates.firstOrNull()?.text.orEmpty()
            val start = text.indexOf('{')
            val end = text.lastIndexOf('}')
            if (start >= 0 && end > start) {
                val picked = (json.parseToJsonElement(text.substring(start, end + 1)) as? JsonObject)?.get("sections") as? JsonArray
                picked?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }?.distinct()?.forEachIndexed { rank, id ->
                    val index = all.indexOfFirst { it.id == id }
                    if (index >= 0) scores[index] += 100 - 10 * rank
                }
            }
        }

        // Short words are mostly ones like "the" and "how", in any section.
        val words = question.split(Regex("[^\\p{L}\\p{N}]+")).filter { it.length >= 4 }
        all.forEachIndexed { index, section ->
            val text = AllHelp.text(listOf(section))
            scores[index] += words.count { text.contains(it, ignoreCase = true) }
        }

        // A token is at least three characters in each of CueCard's languages.
        var room = limit - (instructions(emptyList()).length + question.length) / 3
        val chosen = mutableSetOf<Int>()
        for (index in all.indices.sortedWith(compareByDescending<Int> { scores[it] }.thenBy { it })) {
            val cost = AllHelp.text(listOf(all[index])).length / 3 + 4
            if (cost <= room) {
                chosen += index
                room -= cost
            }
        }
        return all.indices.filter { it in chosen }.map { all[it] }.ifEmpty { listOf(all.first()) }
    }

    fun message(error: Exception): String = AppStrings.get(
        when ((error as? GenAiException)?.errorCode) {
            GenAiException.ErrorCode.RESPONSE_GENERATION_ERROR,
            GenAiException.ErrorCode.RESPONSE_PROCESSING_ERROR -> R.string.help_ai_rephrase
            else -> R.string.help_ai_failed
        }
    )
}
