import SwiftUI
import FoundationModels
import FirebaseAnalytics

/// Ask a question and get an answer from Apple's on-device model, drawn from
/// the help topics. Nothing asked leaves the iPhone.
struct HelpAssistantView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @StateObject private var assistant = HelpAssistant()
    @State private var question = ""
    @State private var isRating = false
    @FocusState private var isAsking: Bool

    private let screen = "help_assistant"

    /// More to read under the introduction, before anything is asked: the help
    /// to browse, where this is Help's front page.
    let browse: AnyView?
    /// Done, from the page this was opened from: closes the whole sheet.
    let close: () -> Void

    init(browse: AnyView? = nil, close: @escaping () -> Void) {
        self.browse = browse
        self.close = close
    }

    private var trimmedQuestion: String {
        question.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if assistant.exchanges.isEmpty {
                        introduction
                        if let browse { browse }
                    }
                    ForEach(assistant.exchanges) { exchange in
                        exchangeView(exchange)
                            .id(exchange.id)
                    }
                    if !assistant.exchanges.isEmpty && !assistant.isAnswering {
                        feedbackRow
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: assistant.exchanges.last?.answer) {
                guard let last = assistant.exchanges.last else { return }
                withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
        .safeAreaInset(edge: .bottom) { askBar }
        .themedPage()
        .navigationTitle(browse == nil ? "Help AI" : "Help")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // As Help's front page, back from the chat to the front page.
            // Pushed from the help list, the system's back button does it.
            if browse != nil && !assistant.exchanges.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        AnalyticsEvents.logButtonClick("help_ask_back", screen: screen)
                        isAsking = false
                        withAnimation(.snappy(duration: 0.25)) { assistant.reset() }
                    } label: {
                        Image(systemName: "chevron.left")
                            .headerSymbol()
                            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                            .headerButtonFrame()
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Back")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    AnalyticsEvents.logButtonClick("help_ask_done", screen: screen)
                    close()
                }
            }
        }
        .onAppear {
            AnalyticsEvents.logButtonClick("open", screen: screen)
            // As Help's front page, the help to browse stays in view.
            isAsking = assistant.availability == .available && browse == nil
        }
        .onDisappear { assistant.stop() }
        .sheet(isPresented: $isRating) {
            AIFeedbackSheet(experience: .help(HelpFeedback.shared.metrics))
        }
    }

    // MARK: Parts

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(AppColors.purple(for: colorScheme))
                Text("Help AI")
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            }
            .accessibilityElement(children: .combine)

            if case .unavailable(let reason) = assistant.availability {
                Text(reason)
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            } else {
                Text("Answers come from Apple Intelligence on this iPhone, using CueCard's help. They can be wrong.")
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
        }
    }

    private func exchangeView(_ exchange: HelpAssistant.Exchange) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(exchange.question)
                .font(.theme(.body))
                .foregroundStyle(AppColors.background(for: colorScheme))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AppColors.textPrimary(for: colorScheme)))
                .frame(maxWidth: .infinity, alignment: .trailing)

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.theme(.footnote).weight(.semibold))
                    .foregroundStyle(AppColors.purple(for: colorScheme))
                if exchange.answer.isEmpty && exchange.isAnswering {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text(Self.formatted(exchange.answer))
                        .font(.theme(.body))
                        .foregroundStyle(exchange.failed
                                         ? AppColors.textSecondary(for: colorScheme)
                                         : AppColors.textPrimary(for: colorScheme))
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// The answer without the ** the model sometimes wraps a setting's name
    /// in, though it's told to write plain text. Single * and _ stay, since
    /// help tells people to type them for bold and italic.
    private static func formatted(_ answer: String) -> String {
        answer.replacingOccurrences(of: "**", with: "")
    }

    /// Under the last answer: rate the answers, or report what went wrong.
    /// Either one stands for the rating asked for when Help closes.
    private var feedbackRow: some View {
        HStack(spacing: 20) {
            Button {
                AnalyticsEvents.logButtonClick("help_ai_rate", screen: screen)
                HelpFeedback.shared.didAsk()
                isRating = true
            } label: {
                Label("Rate Answers", systemImage: "star")
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }

            Button {
                AnalyticsEvents.logButtonClick("help_ai_report", screen: screen)
                let experience = AIExperience.help(HelpFeedback.shared.metrics)
                Analytics.logEvent("\(experience.metric)_report", parameters: experience.parameters)
                HelpFeedback.shared.didAsk()
                openURL(experience.reportURL(stars: 0))
            } label: {
                Label("Report an Issue", systemImage: "exclamationmark.bubble")
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .font(.theme(.footnote).weight(.semibold))
        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        .buttonStyle(.plain)
    }

    private var askBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Ask a question", text: $question, axis: .vertical)
                .lineLimit(1...4)
                .focused($isAsking)
                .submitLabel(.send)
                .onSubmit { ask(trimmedQuestion, from: "ask_keyboard") }
                .padding(.leading, 16)
                .padding(.vertical, 12)

            Button {
                ask(trimmedQuestion, from: "ask")
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? .black : .white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(AppColors.purple(for: colorScheme)))
            }
            .buttonStyle(.plain)
            .disabled(!canAsk)
            .opacity(canAsk ? 1 : 0.4)
            .accessibilityLabel("Ask")
        }
        .padding(6)
        .glassedEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .disabled(assistant.availability != .available)
    }

    private var canAsk: Bool {
        !trimmedQuestion.isEmpty && !assistant.isAnswering && assistant.availability == .available
    }

    private func ask(_ text: String, from button: String) {
        guard !text.isEmpty, !assistant.isAnswering else { return }
        AnalyticsEvents.logButtonClick(button, screen: screen, parameters: ["length": text.count])
        question = ""
        assistant.ask(text)
    }
}

// MARK: - Answering

/// The questions asked and their answers, as the model writes them.
@MainActor
final class HelpAssistant: ObservableObject {
    struct Exchange: Identifiable {
        let id = UUID()
        let question: String
        var answer = ""
        var isAnswering = true
        /// No answer could be given; `answer` says why.
        var failed = false
    }

    @Published private(set) var exchanges: [Exchange] = []
    let availability = OnDeviceModelAvailability.current
    private var task: Task<Void, Never>?
    /// A session for the next question, readied so the answer starts
    /// sooner: one with all of help read in, or the one that picks the
    /// sections to answer from where it doesn't all fit.
    private var nextSession: AnyObject?
    private var isPreparing = false

    init() {
        prepare()
    }

    var isAnswering: Bool { exchanges.last?.isAnswering ?? false }

    /// Leaving the page stops an answer still being written.
    func stop() {
        task?.cancel()
        task = nil
        if let last = exchanges.indices.last, exchanges[last].isAnswering {
            exchanges[last].isAnswering = false
        }
    }

    /// Back to nothing asked: stops any answer, and clears the chat.
    func reset() {
        stop()
        exchanges.removeAll()
        prepare()
    }

    func ask(_ question: String) {
        guard #available(iOS 26.0, *), availability == .available else { return }
        HelpFeedback.shared.recordQuestion()
        let exchange = Exchange(question: question)
        exchanges.append(exchange)
        let id = exchange.id

        let prepared = nextSession as? HelpAnswerer.Prepared
        nextSession = nil
        let answers = HelpAnswerer.answer(question, prepared: prepared)
        task = Task { [weak self] in
            do {
                for try await answer in answers {
                    self?.update(id) { $0.answer = answer }
                }
                self?.update(id) { $0.isAnswering = false }
                if !Task.isCancelled { HelpFeedback.shared.recordAnswer(failed: false) }
            } catch {
                // Stopped, or the chat cleared: nothing to say about it.
                guard !Task.isCancelled else { return }
                self?.update(id) {
                    $0.answer = HelpAnswerer.message(for: error)
                    $0.failed = true
                    $0.isAnswering = false
                }
                HelpFeedback.shared.recordAnswer(failed: true)
            }
            if !Task.isCancelled { self?.prepare() }
        }
    }

    /// Changes the exchange with `id`, if it's still in the chat.
    private func update(_ id: Exchange.ID, _ change: (inout Exchange) -> Void) {
        guard let index = exchanges.firstIndex(where: { $0.id == id }) else { return }
        change(&exchanges[index])
    }

    /// Each question gets a session of its own, so one answer never leans on
    /// the last. The next one is readied while the user is reading or typing.
    private func prepare() {
        guard #available(iOS 26.0, *), availability == .available,
              nextSession == nil, !isPreparing else { return }
        isPreparing = true
        Task { [weak self] in
            let prepared = await HelpAnswerer.prepare()
            self?.nextSession = prepared
            self?.isPreparing = false
        }
    }
}

@available(iOS 26.0, *)
private enum HelpAnswerer {
    /// What's said when help doesn't cover the question, naming the links
    /// in Help as they're shown in the app's language.
    static var notFound: String {
        String(localized: "I couldn't find that in Help. To ask for it, tap Request a Feature in Help, or Report a Bug if something isn't working.",
               comment: "Help AI's whole answer when CueCard's help doesn't cover the question. Name Request a Feature, Report a Bug and Help as they're translated in the app.")
    }

    /// A session readied before the question is asked.
    final class Prepared {
        let session: LanguageModelSession
        /// It has all of help read in, rather than being the one that picks
        /// the sections to answer from.
        let isWhole: Bool

        init(session: LanguageModelSession, isWhole: Bool) {
            self.session = session
            self.isWhole = isWhole
        }
    }

    /// Room kept in the model's context for the answer, past the
    /// instructions and the question.
    private static let answerRoom = 600
    /// What a question is taken to need before it's asked, to choose which
    /// session to ready.
    private static let typicalQuestion = 150

    /// What the model is told, with `chapters` of help to answer from.
    private static func instructions(_ chapters: [HelpLibrary.Chapter]) -> String {
        """
        You answer questions about CueCard, an iPhone app for reading a script from a teleprompter \
        or from cards while speaking or recording. Answer from CueCard's help, below, even when the \
        question words things differently than the help does. Never name a button, setting or feature \
        that isn't in the help. Answer in one to three sentences of plain text, without Markdown, \
        naming the buttons and settings to tap and where they are. If the question is too vague to \
        answer, ask in one sentence what the user is trying to do. If the help doesn't answer the \
        question, or it isn't about CueCard, reply only with: "\(notFound)" \
        Always answer in the language of the question.

        CueCard's help:
        \(HelpLibrary.text(of: chapters))
        """
    }

    private static func session(_ chapters: [HelpLibrary.Chapter]) -> LanguageModelSession {
        LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions(chapters))
    }

    /// The tokens `text` takes up in the model's context. Before iOS 26.4
    /// they can't be counted, so it's guessed from the length: a token is
    /// at least three characters in each of CueCard's languages.
    private static func tokens(in text: String) async -> Int {
        if #available(iOS 26.4, *),
           let count = try? await SystemLanguageModel.default.tokenCount(for: Instructions(text)) {
            return count
        }
        return text.count / 3 + 1
    }

    /// The instructions with all of help, counted once: help doesn't change
    /// while the app is open.
    @MainActor private static var wholeTokens: Task<Int, Never>?

    /// Whether all of help fits in the model's context with a question of
    /// `questionTokens` and room for its answer. With iOS 27's context of
    /// 8,192 it does, with room to spare. iOS 26 has 4,096, which all of
    /// help, at about 2,750 tokens in English and 3,700 in Russian, may not
    /// leave room enough in.
    @MainActor private static func fitsWhole(questionTokens: Int) async -> Bool {
        let count = wholeTokens ?? Task { await tokens(in: instructions(HelpLibrary.chapters)) }
        wholeTokens = count
        return await count.value + questionTokens + answerRoom <= SystemLanguageModel.default.contextSize
    }

    /// The session for the next question, readied: all of help where it
    /// fits, and otherwise the one that picks the sections to answer from.
    @MainActor static func prepare() async -> Prepared {
        let isWhole = await fitsWhole(questionTokens: typicalQuestion)
        let session = isWhole ? session(HelpLibrary.chapters) : pickerSession()
        session.prewarm()
        return Prepared(session: session, isWhole: isWhole)
    }

    /// The session to answer `question` in: with all of help if it fits,
    /// and otherwise with the sections most likely to answer it.
    @MainActor private static func session(for question: String, prepared: Prepared?) async -> LanguageModelSession {
        let questionTokens = await tokens(in: question)
        if await fitsWhole(questionTokens: questionTokens) {
            if let prepared, prepared.isWhole { return prepared.session }
            return session(HelpLibrary.chapters)
        }
        let picker = prepared.flatMap { $0.isWhole ? nil : $0.session }
        return session(await chapters(for: question, questionTokens: questionTokens, picker: picker))
    }

    /// The answer as it's written, each time a little more of it.
    static func answer(_ question: String, prepared: Prepared?) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                do {
                    let session = await session(for: question, prepared: prepared)
                    try Task.checkCancellation()
                    for try await snapshot in session.streamResponse(to: question) {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Picking Sections

    /// Help's sections as the model names them when picking: each one's id,
    /// written in camel case. A section left out here is only picked by the
    /// words of the question.
    @Generable
    enum SectionName {
        case writing, notes, settings, teleprompter, cards, camera, takes, appleWatch
    }

    @Generable
    struct SectionPick {
        @Guide(description: "The sections that could answer the question, most likely first. Empty if none could.",
               .maximumCount(3))
        var sections: [SectionName]
    }

    /// A section's id as `SectionName` writes it: "apple_watch" is appleWatch.
    private static func name(of chapter: HelpLibrary.Chapter) -> String {
        let parts = chapter.id.split(separator: "_")
        return ([parts.first.map(String.init) ?? ""] + parts.dropFirst().map(\.capitalized)).joined()
    }

    /// Picks the sections that could answer a question, from each one's
    /// title, what's in it and its topics' titles: a few hundred tokens,
    /// where all of help is thousands.
    private static func pickerSession() -> LanguageModelSession {
        let sections = HelpLibrary.chapters.map { chapter in
            "\(name(of: chapter)): \(chapter.title) (\(chapter.summary)). Topics: "
                + chapter.topics.map(\.title).joined(separator: "; ") + "."
        }
        let instructions = """
            CueCard is an iPhone app for reading a script from a teleprompter or from cards while \
            speaking or recording. Pick the sections of its help that could answer the user's question: \
            at most three, most likely first. Pick none if the question isn't about using CueCard.

            Sections:
            \(sections.joined(separator: "\n"))
            """
        return LanguageModelSession(model: SystemLanguageModel.default, instructions: instructions)
    }

    /// As many sections as fit, most likely to answer `question` first,
    /// in the order help lists them. The likeliest are the ones the model
    /// picks, then those with the most words of the question in them, so a
    /// section left out is the one least likely to be needed.
    @MainActor private static func chapters(for question: String, questionTokens: Int,
                                            picker: LanguageModelSession?) async -> [HelpLibrary.Chapter] {
        let all = HelpLibrary.chapters
        var scores = Array(repeating: 0, count: all.count)

        let picker = picker ?? pickerSession()
        let options = GenerationOptions(samplingMode: .greedy)
        if let pick = try? await picker.respond(to: question, generating: SectionPick.self, options: options).content {
            var seen = Set<String>()
            for (rank, picked) in pick.sections.enumerated() {
                let picked = String(describing: picked)
                guard seen.insert(picked).inserted,
                      let index = all.firstIndex(where: { name(of: $0) == picked }) else { continue }
                scores[index] += 100 - 10 * rank
            }
        }

        // Short words are mostly ones like "the" and "how", in any section.
        let words = question.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 4 }
        for (index, chapter) in all.enumerated() {
            scores[index] += words.filter { chapter.text.localizedStandardContains($0) }.count
        }

        var room = SystemLanguageModel.default.contextSize - answerRoom - questionTokens
            - (await tokens(in: instructions([])))
        var chosen = Set<Int>()
        for index in all.indices.sorted(by: { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }) {
            // The two line breaks between sections, and a little to spare.
            let cost = await tokens(in: all[index].text) + 4
            if cost <= room {
                chosen.insert(index)
                room -= cost
            }
        }
        return all.indices.filter(chosen.contains).map { all[$0] }
    }

    static func message(for error: Error) -> String {
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .unsupportedLanguageOrLocale:
                return String(localized: "Questions in this language can't be answered yet.")
            case .guardrailViolation, .refusal:
                return String(localized: "That question couldn't be answered. Try asking it another way.")
            default:
                break
            }
        }
        return String(localized: "No answer could be found right now. Try again in a little while.")
    }
}
