import AVFoundation
import CoreAudio
import NaturalLanguage
import Speech

/// Voice Control on the Mac: listens to the reader and passes on the words it
/// hears, for the window to find in the script. Speech is recognized on this
/// Mac and never leaves it, as on the iPhone (see the iOS app's
/// `VoiceFollower`, which this follows).
///
/// Events, through `emit`:
/// - `{"type": "voice", "status": "listening" | "idle"}`
/// - `{"type": "voice", "status": "unavailable", "reason": "…"}`, where `%@`
///   in the reason is the language of `"language"`, its code, with
///   `"stopped": true` if it had been listening until then, and `"denied"`,
///   `"speech"` or `"microphone"`, if that isn't allowed in System Settings,
///   and `"detail"`, the error's domain and code, if there was one
/// - Both of those, for a report, with `"scriptLanguage"`,
///   `"listeningLanguage"` and `"microphone"`, its kind, once they're known
/// - `{"type": "voice", "status": "downloading", "language": "fr"}` while the
///   script's language comes to this Mac, which can take a while
/// - `{"type": "voice-words", "words": ["…"]}`: every word of the utterance
///   recognized so far. A new utterance starts its list over.
@MainActor
final class SpeechListener {
    static let shared = SpeechListener()

    private let engine = AVAudioEngine()
    private let audioTarget = AudioTarget()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var contextualWords: [String] = []
    /// The languages and the microphone, sent along for a report.
    private var details: [String: Any] = [:]
    private var isListening = false
    private var configurationObserver: NSObjectProtocol?
    private var pendingRestart: Task<Void, Never>?
    /// When the audio was last restarted after a change, to give up on
    /// another recorder that keeps taking it back.
    private var recentRestarts: [Date] = []
    /// Recognition tasks in a row that failed almost as soon as they began.
    private var quickFailures = 0
    /// Bumped for every start, stop and recognition task, so a late result
    /// from a task that was replaced is ignored, and a start still waiting on
    /// permission gives up if it was stopped or started again.
    private var generation = 0

    func start(text: String) async {
        guard !isListening else { return }
        generation += 1
        let current = generation
        contextualWords = Self.distinctiveWords(in: text)
        details = ["scriptLanguage": Self.languageCode(of: text)]

        if let denied = await Self.requestPermissions() {
            guard current == generation else { return }
            unavailable(denied == "speech" ? "Allow speech recognition in System Settings"
                                           : "Allow the microphone in System Settings", denied: denied)
            return
        }
        guard current == generation else { return }
        let locales = Self.locales(for: text)
        var found = Self.recognizer(among: locales)
        // Not on this Mac yet, but it can be.
        if found == nil, #available(macOS 26.0, *), let locale = await Self.downloadable(among: locales) {
            guard current == generation else { return }
            let language = locale.language.languageCode?.identifier ?? locale.identifier
            emit(details.merging(["type": "voice", "status": "downloading", "language": language]) { $1 })
            await Self.download(locale)
            guard current == generation else { return }
            found = Self.recognizer(among: locales)
            guard found != nil else {
                unavailable("Couldn't download %@", language: language)
                return
            }
        }
        guard current == generation else { return }
        guard let recognizer = found else {
            unavailable("This language isn't supported yet")
            return
        }
        self.recognizer = recognizer
        details["listeningLanguage"] = recognizer.locale.identifier
        details["microphone"] = Self.microphoneKind

        do {
            try await startEngineOnceSettled { current == self.generation }
        } catch {
            guard current == generation else { return }
            unavailable("The microphone couldn't start", error: error)
            return
        }
        // Stopped while it was starting.
        guard current == generation else { return }

        // Another app taking the microphone, or a mic plugged in or out,
        // stops the engine. It's started again once things settle.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.audioChanged() }
        }

        recentRestarts = []
        quickFailures = 0
        isListening = true
        emit(details.merging(["type": "voice", "status": "listening"]) { $1 })
        beginRecognition()
    }

    func stop() {
        generation += 1
        let wasListening = isListening
        isListening = false
        task?.cancel()
        task = nil
        audioTarget.set(nil)
        request?.endAudio()
        request = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        pendingRestart?.cancel()
        pendingRestart = nil
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        if wasListening { emit(["type": "voice", "status": "idle"]) }
    }

    private func unavailable(_ reason: String, denied: String? = nil, language: String? = nil, error: Error? = nil) {
        let stopped = isListening
        // Not idle first: the reason is all there is to say.
        isListening = false
        stop()
        var event = details.merging(["type": "voice", "status": "unavailable", "reason": reason, "stopped": stopped]) { $1 }
        if let error = error as NSError? { event["detail"] = "\(error.domain) \(error.code)" }
        if let denied { event["denied"] = denied }
        if let language { event["language"] = language }
        emit(event)
    }

    private static let stoppedReason = "The microphone stopped"

    // MARK: Recognition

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
                if !words.isEmpty { emit(["type": "voice-words", "words": words]) }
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
        guard quickFailures < Self.quickFailureLimit else { return unavailable(Self.stoppedReason) }
        let current = generation
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard let self, current == self.generation else { return }
            self.beginRecognition()
        }
    }

    private static let quickFailureLimit = 10

    nonisolated private static func results(
        _ deliver: @escaping @Sendable ([String], Bool) -> Void
    ) -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            deliver(result?.bestTranscription.segments.map(\.substring) ?? [],
                    (result?.isFinal ?? false) || error != nil)
        }
    }

    // MARK: Audio

    /// Starts the engine once a change to the microphone has reached it,
    /// waiting up to a second for that.
    private func startEngineOnceSettled(while isWanted: () -> Bool) async throws {
        for _ in 1..<Self.settleChecks {
            do {
                return try startEngine()
            } catch SpeechError.changing {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard isWanted() else { return }
            }
        }
        try startEngine()
    }

    private static let settleChecks = 10

    private func startEngine() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw SpeechError.noInput }
        // No format of its own: the tap takes whatever the microphone gives,
        // and speech recognition takes any format.
        //
        // The microphone can still change between the check and here, which
        // raises an exception rather than an error, and that would crash the
        // app. It counts as a change, and the microphone is tried again.
        let target = audioTarget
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
            throw SpeechError.changing
        }
        if let startError { throw startError }
    }

    /// Waits for the audio to settle, then starts listening again. If it
    /// keeps changing, another recorder keeps needing the microphone, and
    /// listening stops rather than taking it back from it each time.
    private func audioChanged() {
        guard isListening else { return }
        pendingRestart?.cancel()
        pendingRestart = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self, self.isListening else { return }
            self.pendingRestart = nil
            let now = Date()
            self.recentRestarts = self.recentRestarts.filter { now.timeIntervalSince($0) < Self.restartWindow } + [now]
            guard self.recentRestarts.count <= Self.restartLimit else { return self.unavailable(Self.stoppedReason) }
            guard !self.engine.isRunning else { return }
            // Recognition moves on to a new task, and generation, meanwhile;
            // only a stop, which cancels this, calls it off.
            do {
                try await self.startEngineOnceSettled { !Task.isCancelled && self.isListening }
                guard !Task.isCancelled, self.isListening else { return }
                // The audio may come in a new format now, which a request
                // already under way can't take.
                self.task?.cancel()
                self.task = nil
                self.audioTarget.set(nil)
                self.request?.endAudio()
                self.beginRecognition()
            } catch {
                guard !Task.isCancelled, self.isListening else { return }
                self.unavailable(Self.stoppedReason, error: error)
            }
        }
    }

    private static let restartWindow: TimeInterval = 10
    private static let restartLimit = 3

    private enum SpeechError: Error {
        case noInput
        /// The microphone is between one format and the next.
        case changing
    }

    // MARK: Setup

    /// What isn't allowed, `speech` or `microphone`, or nil if both are.
    private static func requestPermissions() async -> String? {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return "speech" }
        let microphone = await withCheckedContinuation { continuation in
            AVCaptureDevice.requestAccess(for: .audio) { continuation.resume(returning: $0) }
        }
        return microphone ? nil : "microphone"
    }

    /// The languages a script can be listened for in, best first. The recognizer has
    /// to write the way the script is written, since what it hears is matched
    /// against the script's words. Among those, the reader's own way of
    /// speaking comes first, from the Mac's languages, then its region.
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

    /// The first of these languages this Mac can already recognize on its own.
    private static func recognizer(among locales: [Locale]) -> SFSpeechRecognizer? {
        for locale in locales {
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition {
                return recognizer
            }
        }
        return nil
    }

    /// The first of these languages that can be downloaded to the Mac.
    /// Before macOS 26, only macOS itself could download one.
    @available(macOS 26.0, *)
    private static func downloadable(among locales: [Locale]) async -> Locale? {
        for locale in locales {
            if let match = await DictationTranscriber.supportedLocale(equivalentTo: locale) { return match }
        }
        return nil
    }

    /// Languages on their way, so that starting again while one is waits for
    /// it rather than asking for it twice.
    private static var downloads: [String: Task<Void, Never>] = [:]

    /// Downloads what it takes to recognize a language on this Mac. It's the
    /// same for dictation as for `SFSpeechRecognizer`, which can use it from
    /// then on. It carries on if listening is stopped, to be there next time.
    @available(macOS 26.0, *)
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

    /// The code of the language a script is mostly written in, such as "fr".
    static func languageCode(of text: String) -> String {
        language(of: text)?.rawValue ?? "unknown"
    }

    /// The kind of microphone the Mac listens with. Never its name, which can
    /// be a person's.
    private static var microphoneKind: String {
        switch AVCaptureDevice.default(for: .audio)?.transportType {
        case Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn): "built-in"
        case Int32(bitPattern: kAudioDeviceTransportTypeBluetooth): "Bluetooth"
        case Int32(bitPattern: kAudioDeviceTransportTypeUSB): "USB"
        case Int32(bitPattern: kAudioDeviceTransportTypeVirtual): "virtual"
        case nil: "none"
        default: "other"
        }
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

    /// A language and the script it's written in, such as "zh-Hant".
    /// Cantonese and Shanghainese are written in Chinese characters, so they
    /// count as Chinese.
    private static func writing(of language: Locale.Language) -> String {
        let full = Locale.Language(identifier: language.maximalIdentifier)
        var code = full.languageCode?.identifier ?? ""
        if code == "yue" || code == "wuu" { code = "zh" }
        return "\(code)-\(full.script?.identifier ?? "")"
    }

    /// Words worth telling the recognizer to expect: the script's longer and
    /// rarer ones, like names, which it would otherwise mishear.
    private static func distinctiveWords(in text: String) -> [String] {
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
