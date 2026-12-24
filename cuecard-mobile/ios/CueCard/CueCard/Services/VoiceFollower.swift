import AVFoundation
import NaturalLanguage
import Speech

/// Voice Control: the teleprompter listens to the reader and keeps
/// the words being said on the reading line, instead of scrolling at a set
/// speed, and cards turn as each one's words are said. Speech is recognized
/// on the iPhone and never leaves it.
@MainActor
final class VoiceFollower: ObservableObject {
    enum Status: Equatable {
        case idle
        /// The script's language, named here, is on its way to the iPhone.
        /// Listening starts once it's there.
        case downloading(String)
        case listening
        /// Listening can't start, and why, for the reader.
        case unavailable(String)
    }

    @Published private(set) var status: Status = .idle

    var isListening: Bool { status == .listening }

    /// Listening, or about to once the script's language is downloaded.
    var isActive: Bool {
        if case .downloading = status { return true }
        return isListening
    }

    /// How the session went, to report alongside the reader's rating.
    private(set) var metrics: VoiceSessionMetrics

    /// Listening for the teleprompter, or for cards.
    init(mode: ScriptMode = .teleprompter) {
        metrics = VoiceSessionMetrics(mode: mode)
    }

    private let microphone = Microphone()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tracker: VoiceTracker?
    private var contextualWords: [String] = []
    private var listeningSince: Date?
    private var configurationObserver: NSObjectProtocol?
    /// A restart waiting for the audio to settle after a change.
    private var pendingRestart: Task<Void, Never>?
    /// When the audio was last restarted after a change, to give up on a
    /// recorder that keeps taking it back.
    private var recentRestarts: [Date] = []
    /// Recognition tasks in a row that failed almost as soon as they began.
    private var quickFailures = 0
    /// Bumped for every start, stop and recognition task, so a late result
    /// from a task that was replaced is ignored, and a start still waiting on
    /// the microphone gives up if it was stopped or started again.
    private var generation = 0

    /// Called with each character of the script the voice has reached.
    var onProgress: ((Double) -> Void)?
    /// Where the reading line is now, so a drag or a jump by hand is followed
    /// from where it left the script.
    var readingCharacter: (() -> Double)?

    /// Start listening for `text`, the script as the teleprompter sets it.
    func start(text: String) async {
        guard !isListening else { return }
        generation += 1
        let current = generation
        if tracker?.text != text {
            tracker = VoiceTracker(text: text)
            contextualWords = VoiceTracker.distinctiveWords(in: text)
            metrics.scriptLanguage = Self.languageCode(of: text)
        }

        guard await Self.requestPermissions() else {
            status = .unavailable(String(localized: "Allow mic and speech in Settings"))
            log("denied")
            return
        }
        guard current == generation else { return }
        let locales = Self.locales(for: text)
        var found = Self.recognizer(among: locales)
        if found == nil, #available(iOS 26.0, *), let locale = await Self.downloadable(among: locales) {
            guard current == generation else { return }
            let language = Self.name(of: locale)
            status = .downloading(language)
            await Self.download(locale)
            guard current == generation else { return }
            found = Self.recognizer(among: locales)
            guard found != nil else {
                status = .unavailable(String(localized: "Couldn't download \(language)"))
                log("download_failed_\(Self.languageCode(of: text))")
                return
            }
        }
        guard current == generation else { return }
        guard let recognizer = found else {
            status = .unavailable(String(localized: "This language isn't supported yet"))
            log("unsupported_language_\(Self.languageCode(of: text))")
            return
        }
        self.recognizer = recognizer
        metrics.listeningLanguage = recognizer.locale.identifier

        do {
            try await microphone.start(into: audioTarget)
            guard current == generation else { return }
        } catch {
            guard current == generation else { return }
            noteAudio()
            stop()
            status = .unavailable(String(localized: "The microphone couldn't start"))
            log("audio_failed_\(Microphone.reason(for: error))")
            return
        }

        // Another recorder taking the microphone — a camera, this app's or the
        // Camera app's — stops the engine. It's started again once that
        // recorder is done changing the audio, not in the middle of it.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: microphone.engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.audioChanged() }
        }

        recentRestarts = []
        quickFailures = 0
        status = .listening
        listeningSince = Date()
        noteAudio()
        beginRecognition()
        // A change while the microphone was starting came before anyone was watching.
        await restartEngine()
    }

    /// Stop listening. What's been heard so far still counts toward the session.
    func stop() {
        if let listeningSince {
            metrics.listenedSeconds += Date().timeIntervalSince(listeningSince)
        }
        listeningSince = nil
        generation += 1
        task?.cancel()
        task = nil
        audioTarget.set(nil)
        request?.endAudio()
        request = nil
        microphone.stop()
        pendingRestart?.cancel()
        pendingRestart = nil
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        if isActive { status = .idle }
    }

    /// Back to the top of the script: the next words are looked for from there.
    func restart() {
        tracker?.reset()
    }

    // MARK: Recognition

    private let audioTarget = AudioTarget()

    /// A recognition task runs until the recognizer decides an utterance is
    /// over, then another takes its place, for as long as listening goes on.
    private func beginRecognition() {
        guard isListening, let recognizer else { return }
        generation += 1
        let current = generation

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        request.contextualStrings = contextualWords
        self.request = request
        audioTarget.set(request)
        let began = Date()

        task = recognizer.recognitionTask(with: request, resultHandler: Self.results { [weak self] words, isOver in
            Task { @MainActor in
                guard let self, current == self.generation else { return }
                if !words.isEmpty { self.heard(words) }
                if isOver {
                    self.task = nil
                    self.audioTarget.set(nil)
                    self.request?.endAudio()
                    self.recognitionEnded(failedQuickly: words.isEmpty && Date().timeIntervalSince(began) < 1)
                }
            }
        })
    }

    /// Starts the next task: at once as a rule, but after a pause when they
    /// fail as soon as they begin, so as not to spin, and not at all if that
    /// goes on.
    private func recognitionEnded(failedQuickly: Bool) {
        quickFailures = failedQuickly ? quickFailures + 1 : 0
        guard quickFailures > 0 else { return beginRecognition() }
        guard quickFailures < Self.quickFailureLimit else {
            stop()
            status = .unavailable(stoppedReason)
            log("recognition_failed")
            return
        }
        let current = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(0.5))
            guard let self, current == self.generation else { return }
            self.beginRecognition()
        }
    }

    private static let quickFailureLimit = 10

    /// The words recognized so far, and whether this task is over, from
    /// whatever queue the recognizer calls back on.
    nonisolated private static func results(
        _ deliver: @escaping @Sendable ([String], Bool) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            deliver(result?.bestTranscription.segments.map(\.substring) ?? [],
                    (result?.isFinal ?? false) || error != nil)
        }
    }

    private func heard(_ words: [String]) {
        guard var tracker else { return }
        if let reading = readingCharacter?() { tracker.sync(toCharacter: reading) }
        metrics.wordsHeard = max(metrics.wordsHeard, words.count)
        if let character = tracker.advance(heard: words) {
            metrics.moves += 1
            onProgress?(character)
        }
        metrics.progress = tracker.progress
        self.tracker = tracker
    }

    /// Waits for the audio to settle, then starts listening again: a
    /// recorder starting up can change it several times in a row. If it
    /// keeps changing, another recorder keeps needing the microphone, and
    /// listening stops rather than taking it back from it each time.
    private func audioChanged() {
        guard isListening else { return }
        pendingRestart?.cancel()
        pendingRestart = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.settleTime)
            guard !Task.isCancelled, let self, self.isListening else { return }
            self.pendingRestart = nil
            let now = Date()
            self.recentRestarts = self.recentRestarts.filter { now.timeIntervalSince($0) < Self.restartWindow } + [now]
            guard self.recentRestarts.count <= Self.restartLimit else {
                self.stop()
                self.status = .unavailable(stoppedReason)
                self.log("audio_contended")
                return
            }
            await self.restartEngine()
        }
    }

    private static let settleTime = Duration.seconds(1)
    private static let restartWindow: TimeInterval = 10
    private static let restartLimit = 3

    private func restartEngine() async {
        guard isListening else { return }
        let session = listeningSince
        do {
            let restarted = try await microphone.restart(into: audioTarget)
            guard restarted, listeningSince == session else { return }
            noteAudio()
            // The audio may come in a new format now, which a request
            // already under way can't take.
            task?.cancel()
            task = nil
            audioTarget.set(nil)
            request?.endAudio()
            beginRecognition()
        } catch {
            // Listening has since been stopped, or started over.
            guard listeningSince == session else { return }
            noteAudio()
            stop()
            status = .unavailable(stoppedReason)
            log("audio_interrupted")
        }
    }

    /// Only the teleprompter has a Play button to listen again with.
    private var stoppedReason: String {
        metrics.mode == .cards ? String(localized: "The microphone stopped")
            : String(localized: "Microphone stopped. Tap Play.")
    }

    /// Which microphone is being heard, and whether CueCard's camera or audio
    /// recorder is open too, for a report.
    private func noteAudio() {
        if CameraCapture.isOn.withLock({ $0 }) || AudioRecorder.isOn.withLock({ $0 }) { metrics.usedRecorder = true }
        Task {
            if let input = await microphone.input() { metrics.microphone = input }
        }
    }

    private func log(_ problem: String) {
        if !metrics.problems.contains(problem) { metrics.problems.append(problem) }
        SupportDetails.recordProblem("Voice Control \(problem)")
        AnalyticsEvents.logButtonClick("follow_voice_unavailable", screen: metrics.mode.rawValue, parameters: ["reason": problem])
    }

    // MARK: Setup

    private static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    /// The code of the language a script is mostly written in, such as "ar",
    /// to report which ones can't be listened for, or what a report is about.
    /// Nothing else of the script is sent.
    static func languageCode(of text: String) -> String {
        language(of: text)?.rawValue ?? "unknown"
    }

    /// The language a script is mostly written in. Apple's detection takes
    /// Persian for Arabic, so Arabic that uses more of Persian's own letters
    /// than of Arabic's counts as Persian.
    private static func language(of text: String) -> NLLanguage? {
        let language = NLLanguageRecognizer.dominantLanguage(for: text)
        guard language == .arabic else { return language }
        let persian = text.unicodeScalars.filter { "پچژگکی".unicodeScalars.contains($0) }.count
        let arabic = text.unicodeScalars.filter { "يكة".unicodeScalars.contains($0) }.count
        return persian > arabic ? .persian : .arabic
    }

    /// The languages a script can be listened for in, best first.
    /// The recognizer has to write the way the script is written, since what it hears
    /// is matched against the script's words: Simplified Chinese can't be
    /// followed by a recognizer that writes Traditional. Among those, the
    /// reader's own way of speaking comes first, from their iPhone's
    /// languages, then its region.
    private static func locales(for text: String) -> [Locale] {
        let language = language(of: text).map { Locale.Language(identifier: $0.rawValue) }
            ?? Locale.current.language
        let script = writing(of: language)
        let preferred = Locale.preferredLanguages.map { Locale.Language(identifier: $0) }
        let region = Locale.current.region
        func rank(_ locale: Locale) -> Int {
            if let index = preferred.firstIndex(where: {
                $0.languageCode == locale.language.languageCode && $0.region == locale.region
            }) { return index }
            let sameLanguage = locale.language.languageCode == language.languageCode
            if sameLanguage && locale.region == region { return preferred.count }
            return preferred.count + (sameLanguage ? 1 : 2)
        }
        let ordered = SFSpeechRecognizer.supportedLocales()
            .filter { writing(of: $0.language) == script }
            .map { (locale: $0, rank: rank($0)) }
            .sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.locale.identifier < $1.locale.identifier }
        return ordered.map(\.locale)
    }

    /// The first of these languages the iPhone can already recognize on its own.
    private static func recognizer(among locales: [Locale]) -> SFSpeechRecognizer? {
        for locale in locales {
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition {
                return recognizer
            }
        }
        return nil
    }

    /// The first of these languages that can be downloaded to the iPhone.
    /// Before iOS 26, only iOS itself could download one.
    @available(iOS 26.0, *)
    private static func downloadable(among locales: [Locale]) async -> Locale? {
        for locale in locales {
            if let match = await DictationTranscriber.supportedLocale(equivalentTo: locale) { return match }
        }
        return nil
    }

    /// Languages on their way, so that starting again while one is waits for
    /// it rather than asking for it twice.
    private static var downloads: [String: Task<Void, Never>] = [:]

    /// Downloads what it takes to recognize a language on the iPhone. It's the
    /// same for dictation as for `SFSpeechRecognizer`, which can use it from
    /// then on. It carries on if listening is stopped, to be there next time.
    @available(iOS 26.0, *)
    private static func download(_ locale: Locale) async {
        let id = locale.identifier(.bcp47)
        if let underway = downloads[id] { return await underway.value }
        let download = Task {
            // An app can only hold on to so many languages: the first makes room.
            let held = await AssetInventory.reservedLocales
            if held.count >= AssetInventory.maximumReservedLocales, let first = held.first,
               !held.contains(where: { $0.identifier(.bcp47) == id }) {
                await AssetInventory.release(reservedLocale: first)
            }
            let dictation = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
            try? await AssetInventory.assetInstallationRequest(supporting: [dictation])?.downloadAndInstall()
        }
        downloads[id] = download
        await download.value
        downloads[id] = nil
    }

    /// A language's name for the reader, such as "Arabic".
    private static func name(of locale: Locale) -> String {
        let code = locale.language.languageCode?.identifier ?? locale.identifier
        return Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    /// A language and the script it's written in, such as "zh-Hant". Cantonese
    /// and Shanghainese are written in Chinese characters, so they count as
    /// Chinese: a script in Chinese can be read aloud in either.
    private static func writing(of language: Locale.Language) -> String {
        let full = Locale.Language(identifier: language.maximalIdentifier)
        var code = full.languageCode?.identifier ?? ""
        if code == "yue" || code == "wuu" { code = "zh" }
        return "\(code)-\(full.script?.identifier ?? "")"
    }
}

/// What a Voice Control session amounted to, for the rating sent after it.
struct VoiceSessionMetrics {
    /// Read in the teleprompter, or as cards.
    var mode: ScriptMode
    var listenedSeconds: Double = 0
    /// The most words heard in one stretch of recognition.
    var wordsHeard = 0
    /// Times the script was moved on to follow the voice.
    var moves = 0
    /// How far through the script the voice got, from 0 to 1.
    var progress: Double = 0

    // Only for a report, not for analytics.

    /// The code of the language the script is mostly in, such as "fr".
    var scriptLanguage: String?
    /// The language, and region, it was listened for in, such as "fr-CA".
    var listeningLanguage: String?
    /// The kind of microphone, such as "BluetoothHFP". Never its name, which
    /// can be a person's.
    var microphone: String?
    /// The camera or the audio recorder was open for some of it.
    var usedRecorder = false
    /// What stopped the listening, or kept it from starting, each kind once.
    var problems: [String] = []
}

/// The audio session and engine, worked on one call at a time on their own
/// queue: these calls can hang the main thread. A stop always lands after any
/// start before it, so the microphone ends up off however the two overlap.
private final class Microphone: @unchecked Sendable {
    /// Only for watching its configuration changes from outside the queue.
    let engine = AVAudioEngine()
    private let queue = DispatchQueue(label: "com.thisisnsh.cuecard.microphone", qos: .userInitiated)

    enum Failure: Error {
        /// The microphone has no audio to give, for now.
        case noInput
        /// The microphone is changing, to AirPods say, and the engine
        /// hasn't caught up with its new sample rate yet. With the rates
        /// seen, when only the session's was off from the microphone's.
        case changing(Rates?)
        /// The audio session couldn't be set up for recording.
        case session(Error)
    }

    /// The sample rates the engine gives, the microphone has, and the
    /// session runs at.
    struct Rates: Equatable {
        let engine: Double
        let microphone: Double
        let session: Double
    }

    /// Why the microphone couldn't start, for the reader's report.
    static func reason(for error: Error) -> String {
        switch error {
        case Failure.noInput: "no_input"
        case Failure.changing(.some): "rate"
        case Failure.changing(.none): "changing"
        case Failure.session(let error): "session_\((error as NSError).code)"
        default: "start_\((error as NSError).code)"
        }
    }

    func start(into target: AudioTarget) async throws {
        try await perform {
            let session = AVAudioSession.sharedInstance()
            // With the camera or the audio recorder on, it has set the
            // session up for its take. Changing it again as a take starts
            // leaves the take without sound; listening works either way.
            let recorderIsOn = CameraCapture.isOn.withLock({ $0 }) || AudioRecorder.isOn.withLock({ $0 })
            do {
                if !recorderIsOn || session.category != .playAndRecord {
                    // A Bluetooth mic chosen in the Camera app is shared with it:
                    // without Bluetooth here, both would fall back to the iPhone's.
                    try session.setCategory(.playAndRecord, mode: .default,
                                            options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP])
                }
                try session.setActive(true)
            } catch {
                throw Failure.session(error)
            }
            try self.runOnceSettled(into: target)
        }
    }

    /// Start the engine again, if something has stopped it. Returns whether
    /// it had to.
    func restart(into target: AudioTarget) async throws -> Bool {
        try await perform {
            guard !self.engine.isRunning else { return false }
            try self.runOnceSettled(into: target)
            return true
        }
    }

    /// Runs the engine once a change to the microphone has reached it,
    /// waiting up to a second for that.
    ///
    /// The session's rate can stay off from the microphone's for good when
    /// sound goes out somewhere other than where it comes in, as with the
    /// screen mirrored to another device. If only the session's rate is off,
    /// and none of the rates moved the whole time, nothing is changing: the
    /// microphone is used as it is. A camera turning on or off moves them,
    /// and is still waited for.
    private func runOnceSettled(into target: AudioTarget) throws {
        var seen: Rates?
        var steady = true
        for _ in 1..<Self.settleChecks {
            do {
                return try run(into: target)
            } catch Failure.changing(let rates) {
                if rates == nil || (seen != nil && seen != rates) { steady = false }
                seen = rates
                Thread.sleep(forTimeInterval: Self.settleCheckInterval)
            }
        }
        try run(into: target, accepting: steady ? seen : nil)
    }

    private static let settleChecks = 10
    private static let settleCheckInterval: TimeInterval = 0.1

    /// Hears the microphone as it is now: after a change, it can give audio
    /// in another format than before.
    ///
    /// `accepting` is a session rate off from the microphone's that held
    /// while it was waited on, to start with all the same.
    private func run(into target: AudioTarget, accepting: Rates? = nil) throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noInput }
        // Just after the microphone changes, the engine can still give the
        // old rate. A tap at a rate the microphone no longer has raises an
        // exception rather than an error, and that would crash the app.
        // The camera turning on or off changes the session's rate too, and
        // the engine can still give the old one for both.
        let rates = Rates(engine: format.sampleRate,
                          microphone: input.inputFormat(forBus: 0).sampleRate,
                          session: AVAudioSession.sharedInstance().sampleRate)
        guard rates.engine == rates.microphone else { throw Failure.changing(nil) }
        guard rates.engine == rates.session || rates == accepting else { throw Failure.changing(rates) }
        // No format of its own: the tap takes whatever the microphone gives.
        // A format passed here raises that exception if the microphone has
        // changed since it was read, as it can while the camera turns on or
        // off on its own queue. Speech recognition takes any format.
        //
        // It can still change between that check and here. The exception then
        // counts as a change, and the microphone is tried again.
        var startError: Error?
        do {
            try ExceptionCatcher.perform {
                input.removeTap(onBus: 0)
                input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
                    target.append(buffer)
                }
                self.engine.prepare()
                do { try self.engine.start() } catch { startError = error }
            }
        } catch {
            throw Failure.changing(nil)
        }
        if let startError { throw startError }
    }

    /// The kind of microphone in use, such as "MicrophoneBuiltIn".
    func input() async -> String? {
        try? await perform { AVAudioSession.sharedInstance().currentRoute.inputs.first?.portType.rawValue }
    }

    func stop() {
        queue.async {
            self.engine.inputNode.removeTap(onBus: 0)
            self.engine.stop()
        }
    }

    private func perform<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }
}

/// The request the microphone's audio goes to, set on the main thread and
/// read on the audio thread.
private final class AudioTarget: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        lock.withLock { self.request = request }
    }

    /// Within the lock, so nothing is added to a request once it's replaced.
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request?.append(buffer) }
    }
}

// MARK: - Finding the words in the script

/// Finds where in the script the words just heard were said, from the
/// latest few words of what's been recognized.
///
/// The words are matched in order against a stretch of the script around
/// where the reader was, allowing for words skipped, misheard or not read
/// (a cue is in the text, but not said). Moving back, or far ahead, takes
/// more words in agreement than moving on a little does, so a common word
/// heard again doesn't throw the script about.
struct VoiceTracker {
    let text: String
    private let words: [(word: String, range: NSRange)]
    /// The last word of the script matched; -1 before any.
    private var current = -1

    init(text: String) {
        self.text = text
        var words: [(String, NSRange)] = []
        let string = text as NSString
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byWords) { word, range, _, _ in
            guard let word else { return }
            let normalized = Self.normalized(word)
            if !normalized.isEmpty { words.append((normalized, range)) }
        }
        self.words = words
    }

    var progress: Double {
        words.isEmpty ? 0 : Double(current + 1) / Double(words.count)
    }

    mutating func reset() { current = -1 }

    /// The reading line was moved by hand: carry on from the word it's at.
    mutating func sync(toCharacter character: Double) {
        let expected = characterAfterCurrent
        guard abs(expected - character) > 2 else { return }
        // Everything before the reading line counts as read.
        current = words.lastIndex { Double($0.range.location) < character } ?? -1
    }

    /// Where the reading line goes after the current word: the start of the next one.
    private var characterAfterCurrent: Double {
        if current + 1 < words.count { return Double(words[current + 1].range.location) }
        guard let last = words.last else { return 0 }
        return Double(NSMaxRange(last.range))
    }

    /// Match the latest heard words. Returns the character to bring to the
    /// reading line, if the voice has moved on.
    mutating func advance(heard: [String]) -> Double? {
        let tail = heard.suffix(8).map(Self.normalized).filter { !$0.isEmpty }
        guard !tail.isEmpty, !words.isEmpty else { return nil }

        let low = max(0, current - 12)
        let high = min(words.count - 1, current + 60)
        guard low <= high else { return nil }

        var best: (index: Int, score: Int)?
        for end in low...high where Self.matches(words[end].word, tail[tail.count - 1]) {
            let start = max(0, end - tail.count - 3)
            let score = Self.agreement(tail, Array(words[start...end].map(\.word)))
            let needed = end < current || end > current + 20
                ? min(4, tail.count)
                : min(3, tail.count)
            guard score >= needed else { continue }
            // Most in agreement; between equals, the nearest ahead of where the reader was.
            if let previous = best {
                let closer = abs(end - (current + 1)) < abs(previous.index - (current + 1))
                guard score > previous.score || (score == previous.score && closer) else { continue }
            }
            best = (end, score)
        }

        // A word or two on its own only counts right after where the reader is.
        guard let best, tail.count >= 3 || best.index <= current + 3 else { return nil }
        guard best.index != current else { return nil }
        current = best.index
        return characterAfterCurrent
    }

    /// The most heard words found in the script stretch in the same order.
    private static func agreement(_ heard: [String], _ script: [String]) -> Int {
        var previous = [Int](repeating: 0, count: script.count + 1)
        for word in heard {
            var row = [Int](repeating: 0, count: script.count + 1)
            for j in 1...script.count {
                row[j] = matches(script[j - 1], word) ? previous[j - 1] + 1 : max(previous[j], row[j - 1])
            }
            previous = row
        }
        return previous.last ?? 0
    }

    /// The same word, allowing for a letter misheard in a longer one, or a
    /// word still being recognized.
    private static func matches(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count >= 4, b.count >= 4 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return true }
        return a.count == b.count && zip(a, b).filter { $0 != $1 }.count <= 1
    }

    private static func normalized(_ word: String) -> String {
        plainArabic(word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil))
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Arabic in its plainest spelling, which a script and the recognizer
    /// can each write differently: without vowel marks, hamzas on letters or
    /// stretched lines, with the endings often swapped for each other made
    /// the same, and with digits as 0 to 9. Other words are left as they are.
    private static func plainArabic(_ word: String) -> String {
        guard word.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) }) else { return word }
        var plain = String.UnicodeScalarView()
        for scalar in word.decomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar {
            case "\u{0640}": continue // The line that stretches a word
            case "\u{0649}": plain.append("\u{064A}") // Alef maksura, as yeh
            case "\u{0629}": plain.append("\u{0647}") // Teh marbuta, as heh
            case "\u{0671}": plain.append("\u{0627}") // Alef wasla, as alef
            default:
                if scalar.properties.generalCategory == .nonspacingMark { continue }
                if scalar.properties.numericType == .decimal, let digit = scalar.properties.numericValue {
                    plain.append(contentsOf: String(Int(digit)).unicodeScalars)
                } else {
                    plain.append(scalar)
                }
            }
        }
        return String(plain)
    }

    /// Words worth telling the recognizer to expect: the script's longer and
    /// rarer ones, like names, which it would otherwise mishear.
    static func distinctiveWords(in text: String) -> [String] {
        var counts: [String: Int] = [:]
        (text as NSString).enumerateSubstrings(in: NSRange(location: 0, length: (text as NSString).length),
                                              options: .byWords) { word, _, _, _ in
            guard let word, word.count >= 5 else { return }
            counts[word, default: 0] += 1
        }
        return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value < $1.value }
            .prefix(100).map(\.key)
    }
}
