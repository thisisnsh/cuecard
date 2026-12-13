import AVFoundation
import os
import UIKit

/// Records a take as sound alone, from the microphone chosen in its Settings,
/// at the quality chosen there. The file goes to the Files app, under
/// On My iPhone › CueCard, and the take is filed with its script.
///
/// It shares the app's audio session with Voice Control, which can listen at
/// the same time; the video camera and it are never on together.
@MainActor
final class AudioRecorder: NSObject, ObservableObject {
    @Published private(set) var isReady = false
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    /// The microphone being recorded from, as iOS names it.
    @Published private(set) var microphoneName: String?
    /// How loud it is now, from 0 to 1, while recording.
    @Published private(set) var level: Double = 0
    /// What just happened, until it fades, or why recording can't start.
    @Published private(set) var message: String?

    /// Whether a recorder has set up the audio session. Voice Control then
    /// leaves the session as it is.
    nonisolated static let isOn = OSAllocatedUnfairLock(initialState: false)

    private var recorder: AVAudioRecorder?
    /// Set while a take is being started or resumed, which happens on the
    /// queue. Cleared to call that off.
    private var startID: UUID?
    /// The take is being ended, once a resume under way has landed.
    private var isStopping = false
    private var scriptID: UUID?
    private var scriptTitle = ""
    private var startedAt: Date?
    private var pausedAt: Date?
    private var pausedDuration: TimeInterval = 0
    private var meterTimer: Timer?
    private var messageFade: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// Audio session calls can hang the main thread, so they're made here.
    nonisolated private let queue = DispatchQueue(label: "com.thisisnsh.cuecard.audio-recorder", qos: .userInitiated)

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMicrophoneName() }
        })
        // A call or Siri pauses the recording, as iOS does by itself; it's
        // picked up again with Record.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil,
                                            queue: .main) { [weak self] notification in
            let began = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init) == .began
            MainActor.assumeIsolated {
                guard began, let self else { return }
                self.startID = nil
                guard self.isRecording, !self.isPaused else { return }
                self.recorder?.pause()
                self.pausedAt = Date()
                self.isPaused = true
                self.stopMetering()
            }
        })
        // A microphone chosen in Settings while the recorder is open is used
        // from the next take.
        observers.append(center.addObserver(forName: AudioSettings.didChange, object: nil,
                                            queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isReady, !self.isRecording, self.startID == nil else { return }
                Task { await self.configureSession() }
            }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Gets the microphone ready for a take of this script.
    func prepare(scriptID: UUID, title: String) async {
        self.scriptID = scriptID
        scriptTitle = title
        guard await AVAudioApplication.requestRecordPermission() else {
            show(String(localized: "Allow microphone access in Settings to record audio."), fadesAfter: nil)
            return
        }
        await configureSession()
    }

    /// Sets the session up again, after something else changed it: a take
    /// played from the Takes, which plays without recording.
    func refresh() async {
        guard isReady, !isRecording, startID == nil else { return }
        await configureSession()
    }

    /// Sets the session up for the quality and microphone in Settings.
    private func configureSession() async {
        let settings = AudioSettings.saved
        let result: Result<String?, Error> = await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: Result { try Self.configure(for: settings) })
            }
        }
        switch result {
        case .success(let name):
            microphoneName = name
            isReady = true
            if message != nil, !isRecording { show(nil) }
        case .failure(let error):
            isReady = false
            show(error.localizedDescription, fadesAfter: nil)
        }
    }

    nonisolated private static func configure(for settings: AudioSettings) throws -> String? {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP]
        // Full-quality sound from AirPods that have it, rather than a phone
        // call's. Others fall back to the call's.
        if #available(iOS 26.0, *) { options.insert(.bluetoothHighQualityRecording) }
        isOn.withLock { $0 = true }
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        try session.setActive(true)
        let chosen = settings.microphoneID.flatMap { id in session.availableInputs?.first { $0.uid == id } }
        // A microphone that's gone, or none chosen: the one iOS picks.
        try? session.setPreferredInput(chosen)
        return session.currentRoute.inputs.first?.portName
    }

    private func updateMicrophoneName() {
        guard isReady else { return }
        microphoneName = AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName
    }

    /// Starts a take, or picks up a paused one.
    func record() {
        guard startID == nil, !isStopping else { return }
        if isRecording {
            guard isPaused, let recorder else { return }
            let id = UUID()
            startID = id
            Task { await resume(recorder, id: id) }
        } else {
            guard isReady else { return }
            let id = UUID()
            startID = id
            Task { await start(id: id) }
        }
    }

    private func start(id: UUID) async {
        defer { if startID == id { startID = nil } }
        let session = AVAudioSession.sharedInstance()
        let settings = AudioSettings.saved.recorderSettings(sampleRate: session.sampleRate,
                                                            inputChannels: session.inputNumberOfChannels)
        do {
            let url = try newFileURL(extension: "m4a")
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.delegate = self
            recorder.isMeteringEnabled = true
            let started = await onQueue { recorder.prepareToRecord() && recorder.record() }
            // Closed, or interrupted by a call, before it got going.
            let calledOff = startID != id
            guard started, !calledOff else {
                await onQueue { recorder.stop() }
                try? FileManager.default.removeItem(at: url)
                if !calledOff { show(String(localized: "Couldn't start recording. Try again.")) }
                return
            }
            self.recorder = recorder
            startedAt = Date()
            pausedAt = nil
            pausedDuration = 0
            isPaused = false
            isRecording = true
            show(nil)
            beginBackgroundTask()
            startMetering()
        } catch {
            show(error.localizedDescription)
        }
    }

    private func resume(_ recorder: AVAudioRecorder, id: UUID) async {
        let resumed = await onQueue { recorder.record() }
        guard startID == id else {
            // Interrupted by a call as it resumed: it stays paused. A take
            // that was stopped instead has already been filed.
            if self.recorder === recorder { recorder.pause() }
            return
        }
        startID = nil
        guard resumed else { return }
        if let pausedAt { pausedDuration += Date().timeIntervalSince(pausedAt) }
        pausedAt = nil
        isPaused = false
        startMetering()
    }

    /// Recording turns the audio session on by itself, so it's started on the
    /// queue, like the session's own calls.
    private func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }

    func pause() {
        guard isRecording, !isPaused else { return }
        recorder?.pause()
        pausedAt = Date()
        isPaused = true
        stopMetering()
    }

    /// Ends the take, and files it with its script.
    func stop() {
        guard isRecording, !isStopping, let recorder else { return }
        guard startID != nil else {
            recorder.stop()
            finish(recorder.url)
            return
        }
        // Being resumed: let that land first, as recording again after the
        // stop would write over the take. Waiting for it here could freeze
        // the app for long enough that iOS closes it.
        startID = nil
        isStopping = true
        let scriptID = scriptID
        Task {
            await onQueue {}
            isStopping = false
            // Ended by iOS meanwhile, and already filed.
            guard self.recorder === recorder, isRecording else { return }
            recorder.stop()
            finish(recorder.url, scriptID: scriptID)
        }
    }

    /// The recorder is put away: a take under way is kept.
    func close() {
        stop()
        startID = nil
        isReady = false
        show(nil)
        Self.isOn.withLock { $0 = false }
    }

    func recordedDuration(at date: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, (pausedAt ?? date).timeIntervalSince(startedAt) - pausedDuration)
    }

    /// Files it with `scriptID`, or else the script open now.
    private func finish(_ url: URL, scriptID: UUID? = nil) {
        stopMetering()
        let start = startedAt ?? Date()
        let duration = recordedDuration(at: Date())
        recorder = nil
        startedAt = nil
        pausedAt = nil
        isRecording = false
        isPaused = false
        defer { endBackgroundTask() }
        guard FileManager.default.fileExists(atPath: url.path) else {
            show(String(localized: "The recording couldn't be saved."), fadesAfter: 6)
            return
        }
        if let scriptID = scriptID ?? self.scriptID {
            let path = url.path.replacingOccurrences(of: TakeStore.documents.path + "/", with: "")
            TakeStore.shared.addAudioTake(AudioTakeRecord(id: UUID(), path: path, recordedAt: start,
                                                          duration: duration),
                                          scriptID: scriptID)
        }
        show(String(localized: "Saved to Files › CueCard"))
    }

    /// A new file in the Files app, named for the script and the time, as
    /// Voice Memos names its recordings.
    private func newFileURL(extension pathExtension: String) throws -> URL {
        let folder = TakeStore.audioFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let title = scriptTitle
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let base = [title.isEmpty ? nil : String(title.prefix(60)), formatter.string(from: Date())]
            .compactMap { $0 }
            .joined(separator: " ")
        var url = folder.appendingPathComponent(base).appendingPathExtension(pathExtension)
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) \(copy)").appendingPathExtension(pathExtension)
            copy += 1
        }
        return url
    }

    // MARK: - Level

    private func startMetering() {
        meterTimer?.invalidate()
        let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateLevel() }
        }
        RunLoop.main.add(timer, forMode: .common)
        meterTimer = timer
    }

    private func stopMetering() {
        meterTimer?.invalidate()
        meterTimer = nil
        level = 0
    }

    private func updateLevel() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        // -50 dB and below is silence; 0 dB is as loud as it goes.
        let power = Double(recorder.averagePower(forChannel: 0))
        level = min(max((power + 50) / 50, 0), 1)
    }

    // MARK: - Notes

    private func show(_ text: String?, fadesAfter seconds: Double? = 3) {
        messageFade?.cancel()
        messageFade = nil
        message = text
        guard text != nil, let seconds else { return }
        messageFade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.message = nil
        }
    }

    // MARK: - Background

    /// A take goes on in the background, where the audio background mode
    /// keeps the app running; this covers saving it as the app leaves.
    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

extension AudioRecorder: AVAudioRecorderDelegate {
    /// iOS ended the take itself, out of room say: keep what was recorded.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let url = recorder.url
        Task { @MainActor in
            guard self.recorder === recorder, self.isRecording else { return }
            self.finish(url)
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            guard self.recorder === recorder else { return }
            recorder.stop()
            self.finish(recorder.url)
            self.show(error?.localizedDescription ?? String(localized: "The recording stopped."), fadesAfter: 6)
        }
    }
}
