import AVFoundation
import os
import Photos
import UIKit

extension CameraSettings.DynamicRange {
    /// The camera's color space for it; none for Log 2 before iOS 26.
    var colorSpace: AVCaptureColorSpace? {
        switch self {
        case .sdr: .sRGB
        case .hdr: .HLG_BT2020
        case .appleLog: .appleLog
        case .appleLog2: if #available(iOS 26.0, *) { .appleLog2 } else { nil }
        }
    }

    func isSupported(by format: AVCaptureDevice.Format) -> Bool {
        colorSpace.map(format.supportedColorSpaces.contains) ?? false
    }
}

extension CameraSettings.Stabilization {
    var mode: AVCaptureVideoStabilizationMode {
        switch self {
        case .off: .off
        case .standard: .standard
        case .cinematic: .cinematic
        case .extended: .cinematicExtended
        case .enhanced: if #available(iOS 18.0, *) { .cinematicExtendedEnhanced } else { .cinematicExtended }
        case .automatic: .auto
        }
    }
}

private extension AVFrameRateRange {
    func contains(_ frameRate: Int) -> Bool {
        minFrameRate <= Double(frameRate) + 0.01 && Double(frameRate) <= maxFrameRate + 0.01
    }
}

/// The settings a camera can record with, given the rest.
struct CameraOptions: Equatable, Sendable {
    var resolutions: [CameraSettings.Resolution] = [.hd1080]
    var frameRates = [30]
    var dynamicRanges: [CameraSettings.DynamicRange] = [.sdr]
    var codecs: [CameraSettings.Codec] = [.hevc]
    var stabilizations: [CameraSettings.Stabilization] = [.off]
    var isFrontCamera = true
    var cinematic = false
    var savesDepth = false
    var apertures: [Float] = []
    var autoFrameRate = false
}

/// The camera in use.
struct CameraState: @unchecked Sendable {
    let device: AVCaptureDevice
    /// The device zoom factors it can use now: fewer in Cinematic mode.
    let zoomRange: ClosedRange<CGFloat>
    let settings: CameraSettings
    /// The camera has Center Stage, which Cinematic mode doesn't use.
    let hasCenterStage: Bool
    /// The format in use can keep the reader framed with Center Stage.
    let formatHasCenterStage: Bool
}

/// The side and zoom the camera was last left on, so it opens there again.
enum LastCamera {
    private static let positionKey = "cameraPosition"
    private static let zoomKey = "cameraZoom"

    /// The front until the camera is first flipped.
    static var position: AVCaptureDevice.Position {
        get { UserDefaults.standard.string(forKey: positionKey) == "back" ? .back : .front }
        set { UserDefaults.standard.set(newValue == .back ? "back" : "front", forKey: positionKey) }
    }

    /// As the Camera app counts it, 1× being the main lens.
    static var zoom: Double {
        get { UserDefaults.standard.object(forKey: zoomKey) as? Double ?? 1 }
        set { UserDefaults.standard.set(newValue, forKey: zoomKey) }
    }
}

/// UI state lives on the main actor; capture configuration and file recording
/// are serialized on CameraCapture's queue so starting a camera never blocks UI.
@MainActor
final class CameraRecorder: ObservableObject {
    @Published private(set) var device: AVCaptureDevice?
    @Published private(set) var isReady = false
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    /// As the Camera app counts it: 1× is the main lens, 0.5× the ultra wide.
    @Published private(set) var zoom: Double = 1
    /// The Camera app's zoom stops this camera has, smallest first.
    @Published private(set) var zoomSteps: [Double] = [1]
    @Published private(set) var maxZoom: Double = 1
    @Published private(set) var activeSettings = CameraSettings()
    @Published private(set) var cinematicNeedsMoreLight = false
    /// From the flip until the other camera is in place. The preview holds
    /// the last picture meanwhile, so the switch never shows half-turned frames.
    @Published private(set) var isSwitchingCamera = false
    /// Center Stage changed during a take; the camera follows once it's done.
    private var centerStageChangedMidTake = false
    /// The reader's choice in Settings; each camera records the nearest it can.
    private var preferredSettings = CameraSettings.saved
    /// The device zoom factor that shows as 1×.
    private var zoomBase: Double = 1
    /// Keeps a recording level with the horizon, however the phone is held.
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var pausedAt: Date?
    private var pausedDuration: TimeInterval = 0
    @Published private(set) var isBusy = false
    @Published private(set) var startedAt: Date?
    /// A finished take not yet in Photos.
    private var pendingURL: URL?
    /// A note over the camera: what just happened, until it fades, or how
    /// things stand, for as long as they do.
    @Published private(set) var message: String?
    /// The take just saved to Photos, as Photos knows it, while the note
    /// saying so is up.
    @Published private(set) var savedTakeID: String?
    private var messageFade: Task<Void, Never>?
    /// Why the camera went away, while that's shown.
    private var unavailableReason: String?
    let capture = CameraCapture()
    private var isVisible = false
    private var isStartingRecording = false
    private var preparationID = UUID()
    private var scriptID: UUID?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// Keeps the recorder alive while a take is saved, even after the reader
    /// it was recorded over has closed.
    private var savingSelf: CameraRecorder?
    private var settingsObserver: NSObjectProtocol?

    init() {
        capture.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        pendingURL = Self.leftoverTake()
        // Settings can open over the reader while the camera is on.
        settingsObserver = NotificationCenter.default.addObserver(forName: CameraSettings.didChange,
                                                                  object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySavedSettings() }
        }
    }

    deinit {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    /// Records with the choices saved in Settings: right away, or once the
    /// take under way has finished.
    private func applySavedSettings() {
        guard isReady else { return }
        let saved = CameraSettings.saved
        // An exposure saved elsewhere follows at once, even mid-take, without
        // starting the camera over.
        if saved.differsOnlyInExposure(from: preferredSettings) {
            preferredSettings = saved
            capture.setExposure(saved.exposure)
            return
        }
        guard !isRecording, !isStartingRecording else { return }
        guard saved != preferredSettings else { return }
        let previous = preferredSettings
        preferredSettings = saved
        Task {
            if let state = await capture.apply(saved) { update(state) }
            // A take started first; try again once it's done.
            else { preferredSettings = previous }
        }
    }

    /// A take still in CueCard's folder, from a save that failed or never ran.
    private static func leftoverTake() -> URL? {
        (try? FileManager.default.contentsOfDirectory(at: recordingsFolder, includingPropertiesForKeys: nil))?
            .first { $0.pathExtension == "mov" }
    }

    static var recordingsFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PendingRecordings", isDirectory: true)
    }

    func prepare(scriptID: UUID?) async {
        isVisible = true
        self.scriptID = scriptID
        let request = UUID()
        preparationID = request
        if !isRecording, !isBusy, pendingURL == nil {
            pendingURL = Self.leftoverTake()
        }
        for media in [AVMediaType.video, .audio] {
            let granted: Bool
            switch AVCaptureDevice.authorizationStatus(for: media) {
            case .authorized: granted = true
            case .notDetermined: granted = await AVCaptureDevice.requestAccess(for: media)
            default: granted = false
            }
            guard isVisible, preparationID == request, !Task.isCancelled else { return }
            guard granted else {
                show(String(localized: "Allow camera and microphone access in Settings to record videos."), fadesAfter: nil)
                return
            }
        }
        // Settings may have changed since the camera was last on.
        if !isRecording, !isStartingRecording { preferredSettings = CameraSettings.saved }
        do {
            let state = try await capture.prepare(settings: preferredSettings)
            guard isVisible, preparationID == request, !Task.isCancelled else {
                if !isVisible { capture.suspend() }
                return
            }
            update(state)
            isReady = true
            show(nil)
            // A take that didn't reach Photos last time goes there now.
            await savePending()
        } catch {
            guard preparationID == request, isVisible else { return }
            SupportDetails.recordProblem("Camera start", error)
            // The only word on why there's no picture.
            show(error.localizedDescription, fadesAfter: nil)
        }
    }

    /// Starts a recording, or resumes a paused one.
    func record() {
        if isRecording { setPaused(false) } else { start() }
    }

    func start() {
        guard isReady, !isBusy, !isRecording else { return }
        do {
            try FileManager.default.createDirectory(at: Self.recordingsFolder, withIntermediateDirectories: true)
            let url = Self.recordingsFolder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
            show(nil)
            isBusy = true
            isStartingRecording = true
            pausedAt = nil
            pausedDuration = 0
            isPaused = false
            capture.start(url: url, rotation: rotation?.videoRotationAngleForHorizonLevelCapture ?? 90)
        } catch {
            SupportDetails.recordProblem("Video recording folder", error)
            show(error.localizedDescription)
        }
    }

    func recordedDuration(at date: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, (pausedAt ?? date).timeIntervalSince(startedAt) - pausedDuration)
    }

    func togglePause() {
        setPaused(!isPaused)
    }

    func setPaused(_ paused: Bool) {
        guard isRecording, !isBusy, paused != isPaused else { return }
        isBusy = true
        capture.setPaused(paused)
    }

    func setZoom(_ value: Double, smoothly: Bool = false) {
        // Nothing to move between, as when Center Stage leaves no room.
        guard isReady, maxZoom > zoomSteps[0] else { return }
        zoom = min(max(zoomSteps[0], value), maxZoom)
        capture.setZoom(zoom * zoomBase, smoothly: smoothly)
        LastCamera.zoom = zoom
    }

    /// Brighter or darker than the camera chooses, in stops.
    var exposure: Float { preferredSettings.exposure }

    /// Picks the camera's format again for Center Stage, now on or off.
    private func applyCenterStage() {
        Task {
            guard let state = await capture.apply(preferredSettings) else { return }
            update(state)
            if CameraCapture.isCenterStageOn, state.hasCenterStage, !state.formatHasCenterStage {
                show(String(localized: "Center Stage isn't available with these camera settings."))
            }
        }
    }

    /// Makes the picture brighter or darker at once, mid-take too. Kept for
    /// next time once `saves` says the reader has let go.
    func setExposure(_ stops: Float, saves: Bool) {
        let range = CameraSettings.exposureRange
        let stops = stops.isFinite ? min(max(stops, range.lowerBound), range.upperBound) : 0
        if stops != preferredSettings.exposure {
            preferredSettings.exposure = stops
            capture.setExposure(stops)
        }
        guard saves else { return }
        var saved = CameraSettings.saved
        guard saved.exposure != stops else { return }
        saved.exposure = stops
        saved.save()
    }

    /// Focuses, and sets the brightness, where the reader touched: a point in
    /// the camera's own coordinates. Locked holds both there until the next
    /// touch. Nil when the camera can't.
    func focus(at point: CGPoint, locks: Bool) async -> CameraCapture.Focus? {
        guard isReady else { return nil }
        return await capture.focus(at: point, locks: locks)
    }

    /// Back to focusing and exposing on its own, as the camera starts.
    func resetFocus() {
        capture.resetFocus()
    }

    private func update(_ state: CameraState) {
        let device = state.device
        self.device = device
        activeSettings = state.settings
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        zoomBase = Double(CameraCapture.mainLensZoomFactor(of: device))
        let minZoom = Double(state.zoomRange.lowerBound) / zoomBase
        zoom = Double(device.videoZoomFactor) / zoomBase
        // The front camera has one lens, so every stop is a crop: 0.5× for
        // the whole of an ultra wide, 1× and 2×, and a pinch goes no further.
        guard device.position != .front else {
            maxZoom = max(min(Double(state.zoomRange.upperBound) / zoomBase, 2), minZoom)
            zoomSteps = Set([minZoom, 1, 2].map { ($0 * 10).rounded() / 10 })
                .filter { $0 >= minZoom - 0.01 && $0 <= maxZoom + 0.01 }
                .sorted()
            if zoomSteps.isEmpty { zoomSteps = [minZoom] }
            return
        }
        maxZoom = max(min(Double(state.zoomRange.upperBound) / zoomBase, 10), minZoom)
        // Only advertise real lens and native sensor-crop stops. Pinch still
        // permits digital zoom between and beyond them.
        let lenses = device.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue / zoomBase }
        let crops = device.activeFormat.secondaryNativeResolutionZoomFactors.map { Double($0) / zoomBase }
        zoomSteps = Set(([minZoom, 1] + lenses + crops).map { ($0 * 10).rounded() / 10 })
            .filter { $0 >= minZoom - 0.01 && $0 <= maxZoom + 0.01 }
            .sorted()
        if zoomSteps.isEmpty { zoomSteps = [minZoom] }
    }

    func stop() {
        guard isRecording || isStartingRecording else { return }
        isBusy = true
        beginBackgroundTask()
        capture.stop()
    }

    func suspend() {
        isVisible = false
        preparationID = UUID()
        isReady = false
        if isRecording || isStartingRecording { beginBackgroundTask() }
        capture.suspend()
    }

    func switchCamera() async {
        guard isReady, !isBusy, !isRecording else { return }
        isBusy = true
        isSwitchingCamera = true
        defer {
            isBusy = false
            isSwitchingCamera = false
        }
        do {
            update(try await capture.switchCamera())
            // The camera opens on this side, at this zoom, next time.
            if let device { LastCamera.position = device.position }
            LastCamera.zoom = zoom
        } catch {
            SupportDetails.recordProblem("Camera switch", error)
            show(error.localizedDescription)
        }
    }

    /// Move every take still in CueCard into Photos. One that can't go stays
    /// in CueCard and is tried again the next time the camera opens.
    func savePending() async {
        // Never while a take is still being written: it sits in the same folder.
        guard pendingURL != nil, !isBusy, startedAt == nil, !isStartingRecording else { return }
        isBusy = true
        defer {
            isBusy = false
            endBackgroundTask()
        }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            show(String(localized: "Your video is kept in CueCard. Allow Photos access in Settings to save it."), fadesAfter: 6)
            return
        }
        let saved = SavedAsset()
        while let url = pendingURL {
            do {
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                    request?.creationDate = created
                    saved.id = request?.placeholderForCreatedAsset?.localIdentifier
                }
                try? FileManager.default.removeItem(at: url)
                let next = Self.leftoverTake()
                pendingURL = next == url ? nil : next
            } catch {
                SupportDetails.recordProblem("Saving video to Photos", error)
                show(String(localized: "Your video is kept in CueCard. Saving failed; it will try again when you next open the camera."), fadesAfter: 6)
                return
            }
        }
        // Up for longer than most, to be in time for Watch.
        show(String(localized: "Video saved to Photos"), fadesAfter: 8)
        savedTakeID = saved.id
    }

    /// Shows `text` over the camera, in place of any note before it. One
    /// about something that just happened fades after a few seconds; one
    /// about how things stand, with `fadesAfter` nil, stays until replaced.
    private func show(_ text: String?, fadesAfter seconds: Double? = 3) {
        messageFade?.cancel()
        messageFade = nil
        savedTakeID = nil
        message = text
        guard text != nil, let seconds else { return }
        messageFade = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.message = nil
            self.savedTakeID = nil
            self.messageFade = nil
        }
    }

    private func handle(_ event: CameraCapture.Event) {
        switch event {
        case let .cinematicLighting(needsMoreLight):
            cinematicNeedsMoreLight = needsMoreLight
        case let .zoomRangeChanged(state):
            // Center Stage narrows the zoom once it's running: only stops
            // that still change the picture are offered.
            guard isReady, state.device == device else { return }
            update(state)
        case .centerStageChanged:
            // With the camera off, it follows the next time it's on.
            guard isReady else { return }
            if isRecording || isStartingRecording {
                centerStageChangedMidTake = true
            } else {
                applyCenterStage()
            }
        case let .configurationFailed(reason):
            show(reason)
        case .started:
            isStartingRecording = false
            if startedAt == nil { startedAt = Date() }
            isRecording = true
            isBusy = false
        case .paused:
            // Already paused when a take couldn't be resumed.
            if pausedAt == nil { pausedAt = Date() }
            isPaused = true
            isBusy = false
        case .recordingResumed:
            if let pausedAt { pausedDuration += Date().timeIntervalSince(pausedAt) }
            pausedAt = nil
            isPaused = false
            isBusy = false
        case .saving:
            // The camera has stopped; only the file is still being written.
            isRecording = false
            isPaused = false
            pausedAt = nil
            show(String(localized: "Saving video…"), fadesAfter: nil)
        case let .finished(url, error):
            isStartingRecording = false
            let start = startedAt ?? Date()
            startedAt = nil
            isRecording = false
            isPaused = false
            pausedAt = nil
            isBusy = false
            if let error {
                show(error, fadesAfter: 6)
                // Keep even an unsuccessful file available for recovery.
                if FileManager.default.fileExists(atPath: url.path) { pendingURL = url }
                endBackgroundTask()
            } else {
                pendingURL = url
                show(nil)
                if let scriptID {
                    TakeStore.shared.recordSession(scriptID: scriptID, start: start, end: Date())
                }
                Task { await savePending() }
            }
            // Anything changed in Settings or Control Center during the take.
            applySavedSettings()
            if centerStageChangedMidTake {
                centerStageChangedMidTake = false
                applyCenterStage()
            }
        case let .unavailable(reason):
            isReady = false
            unavailableReason = reason
            show(reason, fadesAfter: nil)
        case .resumed:
            isReady = isVisible
            // Gone with what kept the camera away.
            if let reason = unavailableReason, message == reason { show(nil) }
            unavailableReason = nil
        }
    }

    private func beginBackgroundTask() {
        savingSelf = self
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            Task { @MainActor in self?.endBackgroundTask() }
        }
    }

    private func endBackgroundTask() {
        savingSelf = nil
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

/// All mutable capture state is confined to queue. The preview layer is the
/// only consumer of session outside it, as required by AVFoundation.
final class CameraCapture: NSObject, @unchecked Sendable, AVCaptureFileOutputRecordingDelegate, AVCaptureMetadataOutputObjectsDelegate {
    enum Event {
        case started
        case paused
        case recordingResumed
        /// Recording ended, and the take's segments are being joined.
        case saving
        case finished(URL, String?)
        case unavailable(String)
        case resumed
        case cinematicLighting(Bool)
        case configurationFailed(String)
        /// Center Stage was turned on or off, in Settings or Control Center.
        case centerStageChanged
        /// The camera's zoom can now reach less or more than before.
        case zoomRangeChanged(CameraState)
    }
    let session = AVCaptureSession()
    var onEvent: ((Event) -> Void)?
    /// One for every capture: Center Stage is the same for them all.
    private static let queue = DispatchQueue(label: "com.thisisnsh.cuecard.camera")
    private var queue: DispatchQueue { Self.queue }
    private let output = AVCaptureMovieFileOutput()
    /// The faces the focus follows, and in Cinematic mode the faces and
    /// bodies it needs to find its subject.
    private let metadataOutput = AVCaptureMetadataOutput()
    /// The camera holds focus and brightness on the biggest face, as the
    /// Camera app does, so hands moved in front of it don't take the focus.
    /// Off once the reader taps a subject of their own, until focus starts over.
    private var followsFace = true
    /// The face the focus is held on.
    private var followedFaceID: Int?
    /// Where the followed face was when focus last moved to it, outside
    /// Cinematic mode: small moves don't send the lens hunting again.
    private var followedFacePoint: CGPoint?
    private var videoInput: AVCaptureDeviceInput?
    private var recordingRequested = false
    private var stopRequested = false
    // iOS 17 has no native movie pause. Keep its segments until a successful
    // export joins them without the paused intervals; never discard failed takes.
    private var fallbackPauseRequested = false
    private var fallbackPaused = false
    private var segments: [URL] = []
    private var recordingRotation: CGFloat = 90
    private var observers: [NSObjectProtocol] = []
    /// What the reader asked for; each camera records the nearest it can.
    private var preferred = CameraSettings()
    private var effective = CameraSettings()
    private var settingsApplied = false
    private var cinematicObservation: NSKeyValueObservation?
    private var zoomRangeObservations: [NSKeyValueObservation] = []
    private var subjectAreaObserver: NSObjectProtocol?
    /// Tells this capture's hold on Center Stage from another's.
    private let id = UUID()
    /// Whether Center Stage was on when the format was last picked.
    private var appliedCenterStage = false

    /// Whether a camera is on. It sets up the app's audio session for its
    /// video, and Voice Control then leaves that alone.
    static let isOn = OSAllocatedUnfairLock(initialState: false)

    override init() {
        super.init()
        // CueCard's button and Control Center both turn Center Stage on and
        // off, and the camera follows either.
        Self.shareCenterStageControl()
        Self.watchCenterStage()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: Self.centerStageDidChange, object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                // Not when the camera was set up with it this way already.
                guard Self.isCenterStageOn != self.appliedCenterStage else { return }
                self.onEvent?(.centerStageChanged)
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] notification in
            // Leaving the app interrupts the camera too, and that's no problem.
            let reason = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int
            if let reason, reason != AVCaptureSession.InterruptionReason.videoDeviceNotAvailableInBackground.rawValue {
                SupportDetails.recordProblem("Camera interrupted, reason \(reason)")
            }
            self?.stop()
            self?.onEvent?(.unavailable(String(localized: "Camera interrupted. Recording will stop and save.")))
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            self?.onEvent?(.resumed)
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] notification in
            SupportDetails.recordProblem("Camera stopped", notification.userInfo?[AVCaptureSessionErrorKey] as? Error)
            self?.stop()
            self?.onEvent?(.unavailable(String(localized: "The camera stopped. Close and reopen the camera to try again.")))
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        if let subjectAreaObserver { NotificationCenter.default.removeObserver(subjectAreaObserver) }
        // Once the session has gone too, which happens after this.
        Self.queue.asyncAfter(deadline: .now() + 1) { [id] in Self.releaseCenterStage(from: id) }
    }

    func prepare(settings: CameraSettings) async throws -> CameraState {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let isNew = self.videoInput == nil
                    let centerStageChanged = self.appliedCenterStage != Self.isCenterStageOn
                    if isNew || ((!self.settingsApplied || settings != self.preferred || centerStageChanged)
                                 && !self.recordingRequested) {
                        // Before configuring, which picks the camera for them.
                        self.preferred = settings
                        if isNew { try self.configure() }
                        try self.applySettings()
                    } else if self.usesDepth {
                        self.holdCenterStage(forNow: false)
                    }
                    Self.isOn.withLock { $0 = true }
                    self.session.startRunning()
                    guard self.session.isRunning, let state = self.state else { throw CameraError.unavailable }
                    continuation.resume(returning: state)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// Records with these settings from the next take, as near as this camera
    /// can. None once a take has been asked for.
    func apply(_ settings: CameraSettings) async -> CameraState? {
        await withCheckedContinuation { continuation in
            queue.async {
                guard !self.recordingRequested, self.videoInput != nil else {
                    continuation.resume(returning: nil)
                    return
                }
                self.preferred = settings
                // Cinematic mode can move to another of this side's cameras.
                do {
                    try self.applySettings()
                    continuation.resume(returning: self.state)
                } catch {
                    SupportDetails.recordProblem("Camera settings", error)
                    self.onEvent?(.configurationFailed(error.localizedDescription))
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// The camera in use and its zoom, as the window shows them.
    private var state: CameraState? {
        guard let input = videoInput else { return nil }
        let device = input.device
        let hasCenterStage = device.formats.contains(where: \.isCenterStageSupported)
        return CameraState(device: device, zoomRange: Self.zoomRange(of: input), settings: effective,
                           hasCenterStage: hasCenterStage,
                           formatHasCenterStage: hasCenterStage && device.activeFormat.isCenterStageSupported)
    }

    // MARK: Center Stage

    // Center Stage and depth, which Cinematic mode and Save Depth use, can't
    // be on together. Turning depth off with Center Stage on sends iOS round
    // in circles, each stopping and starting the other, until the app crashes.
    // So a capture holds Center Stage off from before it turns depth on until
    // after it's off. Meanwhile Control Center can't turn it on either.

    private struct CenterStageHold {
        /// The capture using depth.
        var holder: UUID?
        /// Center Stage was turned on meanwhile, and follows once it can.
        var isWanted = false
    }
    /// Changed only on the queue.
    private static let centerStageHold = OSAllocatedUnfairLock(initialState: CenterStageHold())

    /// Posted when Center Stage is turned on or off, in CueCard or Control Center.
    static let centerStageDidChange = Notification.Name("CameraCapture.centerStageDidChange")

    /// Posts that from now on, with a camera on or not.
    static func watchCenterStage() { _ = centerStageObserver }

    /// Whether Center Stage is on, or will be once depth is off.
    static var isCenterStageOn: Bool {
        centerStageHold.withLock { $0.isWanted } || AVCaptureDevice.isCenterStageEnabled
    }

    /// Turns Center Stage on or off for every camera, as Control Center does.
    /// A camera that's on picks its format again once it hears of the change.
    static func setCenterStageEnabled(_ enabled: Bool) {
        queue.async {
            let isHeld = centerStageHold.withLock { hold in
                hold.isWanted = enabled && hold.holder != nil
                return hold.holder != nil
            }
            if isHeld {
                NotificationCenter.default.post(name: centerStageDidChange, object: nil)
            } else {
                shareCenterStageControl()
                if AVCaptureDevice.isCenterStageEnabled != enabled { AVCaptureDevice.isCenterStageEnabled = enabled }
            }
        }
    }

    /// Center Stage goes off for a setting that uses depth. A camera that's on
    /// does that itself, once any take is done: the framing shouldn't jump
    /// in the middle of one.
    static func yieldCenterStage() {
        guard !isOn.withLock({ $0 }) else { return }
        setCenterStageEnabled(false)
    }

    /// Both CueCard and Control Center can turn Center Stage on and off.
    private static func shareCenterStageControl() {
        if AVCaptureDevice.centerStageControlMode == .user { AVCaptureDevice.centerStageControlMode = .cooperative }
    }

    /// Turns Center Stage off, and keeps it off. `forNow` if it was only in
    /// the way of turning depth off, and comes back after.
    private func holdCenterStage(forNow: Bool) {
        let isOn = Self.isCenterStageOn
        Self.centerStageHold.withLock { $0 = CenterStageHold(holder: id, isWanted: forNow && isOn) }
        AVCaptureDevice.centerStageControlMode = .app
        if AVCaptureDevice.isCenterStageEnabled { AVCaptureDevice.isCenterStageEnabled = false }
    }

    private static func releaseCenterStage(from id: UUID) {
        guard let isWanted = centerStageHold.withLock({ hold -> Bool? in
            guard hold.holder == id else { return nil }
            defer { hold = CenterStageHold() }
            return hold.isWanted
        }) else { return }
        AVCaptureDevice.centerStageControlMode = .cooperative
        if isWanted, !AVCaptureDevice.isCenterStageEnabled { AVCaptureDevice.isCenterStageEnabled = true }
    }

    /// Whether the camera is set up with depth now.
    private var usesDepth: Bool {
        if #available(iOS 26.0, *), videoInput?.isCinematicVideoCaptureEnabled == true { return true }
        if #available(iOS 27.0, *), Self.hasDepthCapture, output.isCinematicVideoMetadataCaptureEnabled { return true }
        return false
    }

    /// Whether what the reader asked for uses depth, on a camera that has it.
    private var wantsDepth: Bool {
        guard preferred.cinematic || preferred.savesDepth, let input = videoInput,
              let device = Self.camera(at: input.device.position, cinematic: preferred.cinematic) else { return false }
        var settings = preferred
        var options = CameraOptions()
        _ = Self.format(of: device, for: &settings, options: &options)
        return settings.cinematic || settings.savesDepth
    }

    /// Whether a camera, on this side or either, has Center Stage, for Settings.
    static func hasCenterStage(position: AVCaptureDevice.Position? = nil) -> Bool {
        (cameras + cinematicCameras)
            .filter { position == nil || $0.position == position }
            .contains { $0.formats.contains(where: \.isCenterStageSupported) }
    }

    /// The device zoom factors the camera can use. Cinematic mode has fewer.
    private static func zoomRange(of input: AVCaptureDeviceInput) -> ClosedRange<CGFloat> {
        let device = input.device
        var low = device.minAvailableVideoZoomFactor, high = device.maxAvailableVideoZoomFactor
        if #available(iOS 26.0, *), input.isCinematicVideoCaptureEnabled {
            low = max(low, device.activeFormat.videoMinZoomFactorForCinematicVideo)
            high = min(high, device.activeFormat.videoMaxZoomFactorForCinematicVideo)
        }
        return low...max(low, high)
    }

    /// What this iPhone's cameras can record with, for Settings, where no
    /// camera is on: every choice either camera has, given the rest, with the
    /// reader's choices moved to the nearest of those. Each camera then
    /// records the nearest it can.
    static func offered(for preferred: CameraSettings, position: AVCaptureDevice.Position? = nil) -> (settings: CameraSettings, options: CameraOptions) {
        typealias Settings = CameraSettings
        let cameras = (preferred.cinematic ? Self.cinematicCameras : Self.cameras)
            .filter { position == nil || $0.position == position }
        var options = CameraOptions(resolutions: [], frameRates: [], dynamicRanges: [], codecs: [],
                                    stabilizations: [], isFrontCamera: cameras.contains { $0.position == .front },
                                    cinematic: Self.cinematicCameras.contains { (position == nil || $0.position == position) && recordsCinematic($0) })
        // Cinematic mode only where it's on offer; else each camera's own.
        var preferred = preferred
        preferred.cinematic = preferred.cinematic && options.cinematic
        for device in cameras {
            var settings = preferred
            var own = CameraOptions()
            _ = format(of: device, for: &settings, options: &own)
            options.resolutions += own.resolutions
            options.frameRates += own.frameRates
            options.dynamicRanges += own.dynamicRanges
            options.stabilizations += own.stabilizations
            options.apertures += own.apertures
            options.autoFrameRate = options.autoFrameRate || own.autoFrameRate
            options.savesDepth = options.savesDepth || own.savesDepth
        }
        if cameras.isEmpty {
            options = CameraOptions(isFrontCamera: false)
        }
        func ordered<T: CaseIterable & Equatable>(_ values: [T]) -> [T] { T.allCases.filter(values.contains) }
        options.resolutions = ordered(options.resolutions)
        options.dynamicRanges = ordered(options.dynamicRanges)
        options.stabilizations = ordered(options.stabilizations)
        options.frameRates = Settings.frameRates.filter(options.frameRates.contains)
        options.apertures = Array(Set(options.apertures)).sorted()

        var settings = preferred
        settings.resolution = nearest(settings.resolution, in: options.resolutions)
        if !options.dynamicRanges.contains(settings.dynamicRange), let first = options.dynamicRanges.first {
            settings.dynamicRange = first
        }
        if !options.frameRates.contains(settings.frameRate), let first = options.frameRates.first {
            settings.frameRate = options.frameRates.last { $0 <= settings.frameRate } ?? first
        }
        settings.stabilization = nearest(settings.stabilization, in: options.stabilizations)
        // With a live camera, use a single coherent format's options, not a
        // union that offers unsupported combinations on this side.
        if let device = cameras.first, cameras.count == 1 {
            let cinematicAvailable = options.cinematic
            _ = format(of: device, for: &settings, options: &options)
            // Normal video may use a different physical front camera from
            // Cinematic. Keep the mode switch available for that other camera.
            options.cinematic = cinematicAvailable
        }

        // The same rules as the camera's encoder, below.
        var codecs: [Settings.Codec] = [.hevc]
        if settings.dynamicRange == .sdr { codecs.append(.h264) }
        if recordsProRes(cameras) { codecs.append(.proRes) }
        if settings.dynamicRange.isLog, codecs.contains(.proRes) { codecs = [.proRes] }
        if settings.cinematic { codecs = [.hevc] }
        if !codecs.contains(settings.codec) { settings.codec = codecs[0] }
        options.codecs = codecs
        return (settings, options)
    }

    /// The cameras the window switches between. Looked up once: Settings
    /// asks on every change.
    private static let cameras: [AVCaptureDevice] = [AVCaptureDevice.Position.front, .back]
        .compactMap { camera(at: $0, cinematic: false) }
    private static let cinematicCameras: [AVCaptureDevice] = [AVCaptureDevice.Position.front, .back]
        .compactMap { camera(at: $0, cinematic: true) }

    /// Whether the camera records in Cinematic mode, which needs iOS 26 and
    /// an iPhone that has it.
    private static func recordsCinematic(_ device: AVCaptureDevice) -> Bool {
        device.formats.contains(where: recordsCinematic)
    }

    private static func recordsCinematic(_ format: AVCaptureDevice.Format) -> Bool {
        if #available(iOS 26.0, *) { format.isCinematicVideoCaptureSupported } else { false }
    }

    /// Whether an ordinary video in this format can save depth.
    private static func savesDepth(_ format: AVCaptureDevice.Format) -> Bool {
        if #available(iOS 27.0, *), hasDepthCapture { format.isCinematicVideoMetadataCaptureSupported } else { false }
    }

    /// Whether this iOS has everything that saving depth calls. Its version
    /// isn't enough to go by: an iPhone on iOS 27.0 was without one of these,
    /// and calling what isn't there closes the app.
    private static let hasDepthCapture: Bool = {
        guard #available(iOS 27.0, *) else { return false }
        let output = [
            #selector(getter: AVCaptureMovieFileOutput.isCinematicVideoMetadataCaptureSupported),
            #selector(getter: AVCaptureMovieFileOutput.isCinematicVideoMetadataCaptureEnabled),
            #selector(setter: AVCaptureMovieFileOutput.isCinematicVideoMetadataCaptureEnabled),
            #selector(getter: AVCaptureMovieFileOutput.automaticallyAdjustsCinematicVideoMetadataCaptureEnabled),
            #selector(setter: AVCaptureMovieFileOutput.automaticallyAdjustsCinematicVideoMetadataCaptureEnabled)
        ]
        return output.allSatisfy(AVCaptureMovieFileOutput.instancesRespond(to:))
            && AVCaptureDevice.Format.instancesRespond(
                to: #selector(getter: AVCaptureDevice.Format.isCinematicVideoMetadataCaptureSupported))
    }()

    /// Whether this iPhone records ProRes, which the encoder only says once a
    /// camera is on. Every iPhone that records Apple Log does, and so do the
    /// 13 Pro and 14 Pro, from before Log.
    private static func recordsProRes(_ cameras: [AVCaptureDevice]) -> Bool {
        DeviceModel.recordsProResWithoutLog || cameras.contains { device in
            device.formats.contains(where: CameraSettings.DynamicRange.appleLog.isSupported(by:))
        }
    }

    private func applySettings() throws {
        let wantsDepth = wantsDepth
        if wantsDepth || usesDepth { holdCenterStage(forNow: !wantsDepth) }
        defer { if !usesDepth { Self.releaseCenterStage(from: id) } }
        do {
            try configureSettings()
        } catch {
            // Center Stage was turned on or off in the middle of it.
            guard appliedCenterStage != Self.isCenterStageOn else { throw error }
            try configureSettings()
        }
        // Once that's committed, when the output knows what the format allows.
        setDepthCapture(effective.savesDepth)
    }

    /// Saves depth with an ordinary video, or stops. Needs iOS 27 and a
    /// format that has it.
    private func setDepthCapture(_ enabled: Bool) {
        guard #available(iOS 27.0, *), Self.hasDepthCapture else { return }
        let captures = enabled && output.isCinematicVideoMetadataCaptureSupported
        guard output.automaticallyAdjustsCinematicVideoMetadataCaptureEnabled
                || output.isCinematicVideoMetadataCaptureEnabled != captures else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // The system may decide for itself until told not to, which also
        // turns it off.
        output.automaticallyAdjustsCinematicVideoMetadataCaptureEnabled = false
        if output.isCinematicVideoMetadataCaptureEnabled != captures {
            output.isCinematicVideoMetadataCaptureEnabled = captures
        }
    }

    /// Sets the camera's format, frame rate and color, then the encoder and
    /// stabilization, to the nearest this camera has to what was asked for.
    private func configureSettings() throws {
        settingsApplied = false
        appliedCenterStage = Self.isCenterStageOn
        // Commit the format, frame timing, color and Cinematic pipeline together.
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // The next format, or Cinematic mode, may not allow it.
        setDepthCapture(false)
        useCamera(for: preferred)
        guard let input = videoInput else { throw CameraError.unavailable }
        let device = input.device
        var settings = preferred
        var options = CameraOptions(isFrontCamera: device.position == .front)
        guard let format = Self.format(of: device, for: &settings, options: &options) else {
            throw CameraError.unavailable
        }
        let zoom = device.videoZoomFactor
        try device.lockForConfiguration()
        // Cinematic owns focus and has format-specific limits. Turn it off
        // before changing the format, then enable it on the final configuration.
        setCinematic(false, on: input)
        do {
            defer { device.unlockForConfiguration() }
            if #available(iOS 18.0, *), device.isAutoVideoFrameRateEnabled {
                device.isAutoVideoFrameRateEnabled = false
            }
            if device.activeFormat != format { device.activeFormat = format }
            if #available(iOS 26.0, *), format.supportedDynamicAspectRatios.contains(.ratio16x9) {
                device.setDynamicAspectRatio(.ratio16x9, completionHandler: nil)
            }
            if let space = settings.dynamicRange.colorSpace, format.supportedColorSpaces.contains(space) {
                device.activeColorSpace = space
            }
            let duration = CMTime(value: 1, timescale: CMTimeScale(settings.frameRate))
            // Center Stage, turned on since the format was picked, refuses some.
            try ExceptionCatcher.perform {
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
            }
            if #available(iOS 18.0, *), options.autoFrameRate {
                device.isAutoVideoFrameRateEnabled = settings.autoFrameRate
            }
            if device.isSmoothAutoFocusSupported { device.isSmoothAutoFocusEnabled = true }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { device.whiteBalanceMode = .continuousAutoWhiteBalance }
            // Brighter in dim rooms, on the cameras that can, as in the Camera app.
            if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = true }
        }
        // After the format: whether the camera can record Cinematic depends on it.
        setCinematic(settings.cinematic, on: input)
        if #available(iOS 26.0, *) {
            settings.cinematic = input.isCinematicVideoCaptureEnabled
            if settings.cinematic, format.minSimulatedAperture > 0 {
                let requested = settings.cinematicAperture ?? format.defaultSimulatedAperture
                input.simulatedAperture = min(max(requested.isFinite ? requested : format.defaultSimulatedAperture,
                                                 format.minSimulatedAperture), format.maxSimulatedAperture)
                settings.cinematicAperture = input.simulatedAperture
            }
        }
        observeCinematicLighting(on: input)
        // A new format starts zoomed out; stay on the lens that was in use,
        // within what Cinematic mode allows.
        if (try? device.lockForConfiguration()) != nil {
            let range = Self.zoomRange(of: input)
            device.videoZoomFactor = min(max(zoom, range.lowerBound), range.upperBound)
            device.unlockForConfiguration()
        }
        settings.exposure = Self.expose(device, by: settings.exposure)
        // What the encoder offers depends on the format now in use.
        let available = output.availableVideoCodecTypes
        var codecs: [CameraSettings.Codec] = []
        if available.contains(.hevc) { codecs.append(.hevc) }
        // H.264 can't carry HDR or Log.
        if settings.dynamicRange == .sdr, available.contains(.h264) { codecs.append(.h264) }
        if Self.proRes(in: available) != nil { codecs.append(.proRes) }
        // Log is recorded in ProRes, as in the Camera app.
        if settings.dynamicRange.isLog, codecs.contains(.proRes) { codecs = [.proRes] }
        // Cinematic is recorded in HEVC, as in the Camera app.
        if settings.cinematic, codecs.contains(.hevc) { codecs = [.hevc] }
        if !codecs.contains(settings.codec), let first = codecs.first { settings.codec = first }
        if let connection = output.connection(with: .video) {
            let type: AVVideoCodecType? = switch settings.codec {
            case .hevc: available.contains(.hevc) ? .hevc : nil
            case .h264: available.contains(.h264) ? .h264 : nil
            case .proRes: Self.proRes(in: available)
            }
            if let type { output.setOutputSettings([AVVideoCodecKey: type], for: connection) }
            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = settings.stabilization.mode
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrorsRecording
            }
        }
        // Let the virtual rear camera select the lens appropriate to zoom,
        // subject distance and light throughout the take, including macro.
        if device.activePrimaryConstituentDeviceSwitchingBehavior != .unsupported {
            output.setPrimaryConstituentDeviceSwitchingBehaviorForRecording(.auto, restrictedSwitchingBehaviorConditions: [])
        }
        settings.autoFrameRate = settings.autoFrameRate && options.autoFrameRate
        effective = settings
        settingsApplied = true
        resetFocusOnQueue()
        observeSubjectArea(on: device)
        observeZoomRange(on: device)
    }

    /// Center Stage, once it's running, and Cinematic mode change how far the
    /// camera can zoom, after its format is set.
    private func observeZoomRange(on device: AVCaptureDevice) {
        let changed: (AVCaptureDevice) -> Void = { [weak self] device in
            guard let self else { return }
            self.queue.async {
                guard self.videoInput?.device == device, let state = self.state else { return }
                self.onEvent?(.zoomRangeChanged(state))
            }
        }
        zoomRangeObservations = [
            device.observe(\.minAvailableVideoZoomFactor, options: [.new]) { device, _ in changed(device) },
            device.observe(\.maxAvailableVideoZoomFactor, options: [.new]) { device, _ in changed(device) },
            device.observe(\.isCenterStageActive, options: [.new]) { device, _ in changed(device) }
        ]
    }

    private func observeSubjectArea(on device: AVCaptureDevice) {
        if let subjectAreaObserver { NotificationCenter.default.removeObserver(subjectAreaObserver) }
        subjectAreaObserver = NotificationCenter.default.addObserver(forName: AVCaptureDevice.subjectAreaDidChangeNotification,
                                                                      object: device, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                // A queued notification must not break a later AE/AF lock or
                // change focus on a camera we've since switched away from. Nor
                // while this one is off: the camera is the same for the whole
                // app, and another reader may be the one using it now.
                guard self.session.isRunning, self.videoInput?.device == device,
                      device.isSubjectAreaChangeMonitoringEnabled else { return }
                self.resetFocusOnQueue()
            }
        }
    }

    private func observeCinematicLighting(on input: AVCaptureDeviceInput) {
        cinematicObservation = nil
        onEvent?(.cinematicLighting(false))
        guard #available(iOS 26.0, *), input.isCinematicVideoCaptureEnabled else { return }
        cinematicObservation = input.device.observe(\.cinematicVideoCaptureSceneMonitoringStatuses, options: [.initial, .new]) { [weak self] device, _ in
            self?.onEvent?(.cinematicLighting(device.cinematicVideoCaptureSceneMonitoringStatuses.contains(.notEnoughLight)))
        }
    }

    /// Turns Cinematic mode on where the camera, in its format now, has it,
    /// and off everywhere else.
    private func setCinematic(_ enabled: Bool, on input: AVCaptureDeviceInput) {
        var cinematic = false
        if #available(iOS 26.0, *) {
            cinematic = enabled && input.isCinematicVideoCaptureSupported
            if input.isCinematicVideoCaptureEnabled != cinematic {
                input.isCinematicVideoCaptureEnabled = cinematic
            }
        }
        watchFaces(cinematic: cinematic)
    }

    /// Finds faces for the focus to follow. Cinematic mode finds its subjects
    /// in this output's faces and bodies, and needs exactly the kinds it asks for.
    private func watchFaces(cinematic: Bool) {
        if !session.outputs.contains(metadataOutput) {
            guard session.canAddOutput(metadataOutput) else { return }
            session.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: queue)
        }
        if #available(iOS 26.0, *), cinematic {
            metadataOutput.metadataObjectTypes = metadataOutput.requiredMetadataObjectTypesForCinematicVideoCapture
        } else {
            metadataOutput.metadataObjectTypes = metadataOutput.availableMetadataObjectTypes.contains(.face) ? [.face] : []
        }
        forgetFace()
    }

    private func removeMetadataOutput() {
        guard session.outputs.contains(metadataOutput) else { return }
        metadataOutput.metadataObjectTypes = []
        session.removeOutput(metadataOutput)
        forgetFace()
    }

    private func forgetFace() {
        followedFaceID = nil
        followedFacePoint = nil
    }

    /// Holds focus on the biggest face in the picture, as the Camera app
    /// does, until it leaves; then the next one found.
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard followsFace, let input = videoInput else { return }
        if #available(iOS 26.0, *), input.isCinematicVideoCaptureEnabled {
            let faces = objects.filter { $0.type == .face && $0.objectID >= 0 }
            if let followedFaceID, faces.contains(where: { $0.objectID == followedFaceID }) { return }
            guard let face = faces.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) else {
                followedFaceID = nil
                return
            }
            let device = input.device
            guard (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if Self.moveCinematicFocus({
                device.setCinematicVideoTrackingFocus(detectedObjectID: face.objectID, focusMode: .strong)
            }) { followedFaceID = face.objectID }
            return
        }
        followFace(in: objects.compactMap { $0 as? AVMetadataFaceObject }, on: input.device)
    }

    /// Outside Cinematic mode, focuses and exposes on the face being followed,
    /// or else the biggest. While no face is found, focus stays where it was:
    /// a face turned away for a moment doesn't pull focus to the background.
    private func followFace(in faces: [AVMetadataFaceObject], on device: AVCaptureDevice) {
        let face = faces.first { $0.faceID == followedFaceID }
            ?? faces.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        guard let face else {
            forgetFace()
            return
        }
        // Face bounds share the focus point's coordinates: the camera's own.
        let point = CGPoint(x: face.bounds.midX, y: face.bounds.midY)
        if face.faceID == followedFaceID, let last = followedFacePoint,
           abs(point.x - last.x) < 0.04, abs(point.y - last.y) < 0.04 { return }
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        Self.meter(device, at: point)
        followedFaceID = face.faceID
        followedFacePoint = point
    }

    /// Focuses and exposes on this point, and keeps doing so as the picture changes.
    private static func meter(_ device: AVCaptureDevice, at point: CGPoint) {
        _ = expose(device, at: point, locks: false)
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusPointOfInterest = point
            device.focusMode = .continuousAutoFocus
        }
    }

    /// Moves to this side's camera for the settings: in Cinematic mode, the
    /// one that has it, such as the front TrueDepth camera.
    private func useCamera(for settings: CameraSettings) {
        guard let old = videoInput,
              let device = Self.camera(at: old.device.position, cinematic: settings.cinematic),
              device != old.device,
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        _ = replace(old, with: input)
    }

    /// Records from another camera, or keeps the old one if the session
    /// won't take it.
    private func replace(_ old: AVCaptureDeviceInput, with input: AVCaptureDeviceInput) -> Bool {
        session.beginConfiguration()
        setDepthCapture(false)
        // Cinematic mode needs the faces it's finding for as long as it's on.
        setCinematic(false, on: old)
        // A new camera starts without Cinematic mode, which adds it back.
        removeMetadataOutput()
        session.removeInput(old)
        let added = session.canAddInput(input)
        session.addInput(added ? input : old)
        if added { videoInput = input }
        session.commitConfiguration()
        if added {
            Self.zoomToMainLens(input.device)
            // A camera keeps a focus it was locked to, even once it's put away.
            resetFocusOnQueue()
        }
        return added
    }

    private var mirrorsRecording: Bool {
        preferred.mirrorsFrontCamera && videoInput?.device.position == .front
    }

    /// The best of the camera's formats for the settings, after moving each
    /// setting it can't do to the nearest it can, in order: Cinematic mode,
    /// resolution, dynamic range, frame rate, then stabilization. Fills in
    /// what it offers.
    private static func format(of device: AVCaptureDevice, for settings: inout CameraSettings,
                               options: inout CameraOptions) -> AVCaptureDevice.Format? {
        typealias Settings = CameraSettings
        // Cinematic mode has only some formats; the rest follow from those.
        let cinematicFormats = device.formats.filter(recordsCinematic)
        options.cinematic = !cinematicFormats.isEmpty
        if cinematicFormats.isEmpty { settings.cinematic = false }
        if settings.cinematic || !device.formats.contains(where: savesDepth) { settings.savesDepth = false }
        let formats = settings.cinematic ? cinematicFormats : device.formats
        let cinematic = settings.cinematic
        // Center Stage, when it's on, takes a format that has it, at a frame
        // rate it records: setting another would be refused. Depth turns it off.
        let centerStage = isCenterStageOn && !cinematic && !settings.savesDepth
        let byResolution = Dictionary(grouping: formats.filter { resolution(of: $0) != nil }) { resolution(of: $0)! }
        let resolutions = Settings.Resolution.allCases.filter { byResolution[$0] != nil }
        guard !resolutions.isEmpty else { return nil }
        settings.resolution = nearest(settings.resolution, in: resolutions)
        options.resolutions = resolutions

        let sized = byResolution[settings.resolution] ?? []
        let ranges = Settings.DynamicRange.allCases.filter { range in
            sized.contains { range.isSupported(by: $0) }
        }
        guard !ranges.isEmpty else { return nil }
        if !ranges.contains(settings.dynamicRange) { settings.dynamicRange = ranges[0] }
        options.dynamicRanges = ranges

        let colored = sized.filter { settings.dynamicRange.isSupported(by: $0) }
        // ProRes, which Log is recorded in too, goes past 30 fps in 4K only
        // to an external drive: recording it to the iPhone raises an exception.
        let recordsProRes = !cinematic && (settings.codec == .proRes || settings.dynamicRange.isLog)
        let maxRate = recordsProRes && settings.resolution == .uhd4K ? 30 : Int.max
        let rates = Settings.frameRates.filter { rate in
            rate <= maxRate
                && colored.contains { supports($0, frameRate: rate, cinematic: cinematic, centerStage: centerStage) }
        }
        guard !rates.isEmpty else { return nil }
        if !rates.contains(settings.frameRate) {
            settings.frameRate = rates.last { $0 <= settings.frameRate } ?? rates[0]
        }
        options.frameRates = rates

        let timed = colored.filter { supports($0, frameRate: settings.frameRate, cinematic: cinematic, centerStage: centerStage) }
        let modes = Settings.Stabilization.allCases.filter { mode in
            if mode == .enhanced, #unavailable(iOS 18.0) { return false }
            return mode == .off || mode == .automatic || timed.contains { $0.isVideoStabilizationModeSupported(mode.mode) }
        }
        settings.stabilization = nearest(settings.stabilization, in: modes)
        options.stabilizations = modes

        let stabilized = timed.filter {
            settings.stabilization == .off || settings.stabilization == .automatic || $0.isVideoStabilizationModeSupported(settings.stabilization.mode)
        }
        options.savesDepth = !cinematic && stabilized.contains(where: savesDepth)
        if settings.savesDepth, !options.savesDepth {
            // No depth with the rest of these, so Center Stage can be on.
            settings.savesDepth = false
            return Self.format(of: device, for: &settings, options: &options)
        }
        let wantsDepth = settings.savesDepth
        // Depth if it's asked for, then full sensor readout, then Auto FPS at the requested maximum,
        // 8-bit for SDR unless it's ProRes (10-bit is for HDR, Log and ProRes),
        // then the least headroom above the frame rate, which keeps the most detail.
        let wants8Bit = settings.dynamicRange == .sdr && settings.codec != .proRes
        let selected = stabilized.min { a, b in
            func rank(_ format: AVCaptureDevice.Format) -> (Int, Int, Int, Int, Int, Double) {
                (centerStage && !format.isCenterStageSupported ? 1 : 0,
                 wantsDepth && !savesDepth(format) ? 1 : 0,
                 format.isVideoBinned ? 1 : 0,
                 settings.autoFrameRate && supportsAutoFrameRate(format, settings: settings) ? 0 : 1,
                 wants8Bit && !is8Bit(format) ? 1 : 0,
                 format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0)
            }
            return rank(a) < rank(b)
        }
        if let selected {
            options.autoFrameRate = supportsAutoFrameRate(selected, settings: settings)
            if settings.cinematic, #available(iOS 26.0, *), selected.minSimulatedAperture > 0 {
                let stops: [Float] = [1.4, 2, 2.8, 4, 5.6, 8, 11, 16,
                                      selected.minSimulatedAperture, selected.maxSimulatedAperture, selected.defaultSimulatedAperture]
                options.apertures = Array(Set(stops.filter { $0 >= selected.minSimulatedAperture && $0 <= selected.maxSimulatedAperture })).sorted()
                if let aperture = settings.cinematicAperture {
                    settings.cinematicAperture = aperture.isFinite
                        ? min(max(aperture, selected.minSimulatedAperture), selected.maxSimulatedAperture) : nil
                    if let value = settings.cinematicAperture, !options.apertures.contains(value) {
                        options.apertures.append(value)
                        options.apertures.sort()
                    }
                }
            }
        }
        return selected
    }

    private static func supportsAutoFrameRate(_ format: AVCaptureDevice.Format, settings: CameraSettings) -> Bool {
        guard #available(iOS 18.0, *) else { return false }
        return settings.allowsAutoFrameRate(formatMaximum: format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
                                            supported: format.isAutoVideoFrameRateSupported)
    }

    /// Includes the newer front camera's square formats when they can deliver
    /// a 16:9 crop, plus portrait-native formats. RotationCoordinator handles
    /// sensor orientation; don't assume every sensor is mounted landscape.
    private static func resolution(of format: AVCaptureDevice.Format) -> CameraSettings.Resolution? {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let dynamic: Bool
        if #available(iOS 26.0, *) { dynamic = format.supportedDynamicAspectRatios.contains(.ratio16x9) }
        else { dynamic = false }
        return CameraSettings.Resolution.matchingVideoDimensions(width: Int(size.width), height: Int(size.height), supportsDynamic16x9: dynamic)
    }

    /// Cinematic mode and Center Stage have frame rates of their own, fewer
    /// than the format's.
    private static func supports(_ format: AVCaptureDevice.Format, frameRate: Int, cinematic: Bool,
                                 centerStage: Bool) -> Bool {
        var ranges = format.videoSupportedFrameRateRanges
        if cinematic, #available(iOS 26.0, *) {
            ranges = format.videoFrameRateRangeForCinematicVideo.map { [$0] } ?? []
        }
        if centerStage, format.isCenterStageSupported {
            guard let range = format.videoFrameRateRangeForCenterStage, range.contains(frameRate) else { return false }
        }
        return ranges.contains { $0.contains(frameRate) }
    }

    private static func is8Bit(_ format: AVCaptureDevice.Format) -> Bool {
        [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            .contains(CMFormatDescriptionGetMediaSubType(format.formatDescription))
    }

    /// The closest the camera has: the next one down, or else the lowest.
    private static func nearest<T: CaseIterable & Equatable>(_ value: T, in available: [T]) -> T {
        guard !available.isEmpty else { return value }
        guard !available.contains(value) else { return value }
        let all = Array(T.allCases)
        let index = all.firstIndex(of: value) ?? 0
        return available.last { (all.firstIndex(of: $0) ?? 0) < index } ?? available[0]
    }

    /// ProRes as the Camera app records it, 422 HQ, or the next best on offer.
    private static func proRes(in available: [AVVideoCodecType]) -> AVVideoCodecType? {
        [.proRes422HQ, .proRes422, .proRes422LT].first { available.contains($0) }
    }

    private func configure() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Roll back partial configuration if an input cannot be added.
        session.inputs.forEach { session.removeInput($0) }
        session.outputs.forEach { session.removeOutput($0) }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        // The color space follows the settings: SDR, HDR or Log.
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        // The side the camera was last on, the front the first time.
        guard let camera = Self.camera(at: LastCamera.position, cinematic: preferred.cinematic)
                ?? Self.camera(at: .front, cinematic: preferred.cinematic) ?? AVCaptureDevice.default(for: .video),
              let microphone = AVCaptureDevice.default(for: .audio) else { throw CameraError.unavailable }
        let video = try AVCaptureDeviceInput(device: camera)
        let audio = try AVCaptureDeviceInput(device: microphone)
        // Stereo with wind noise removed, as the Camera app records. Only the
        // iPhone's own microphones; an external or Bluetooth mic records as before.
        if #available(iOS 18.0, *), audio.isMultichannelAudioModeSupported(.stereo) {
            audio.multichannelAudioMode = .stereo
            if audio.isWindNoiseRemovalSupported { audio.isWindNoiseRemovalEnabled = true }
        }
        guard session.canAddInput(video) else { throw CameraError.unavailable }
        session.addInput(video)
        guard session.canAddInput(audio) else { throw CameraError.unavailable }
        session.addInput(audio)
        guard session.canAddOutput(output) else { throw CameraError.unavailable }
        session.addOutput(output)
        // Before iOS can turn depth on by itself.
        setDepthCapture(false)
        videoInput = video
        // Back to the zoom it was left at, as far as this camera reaches.
        Self.zoom(camera, to: camera.position == LastCamera.position ? LastCamera.zoom : 1)
    }

    /// The camera on that side as the Camera app uses it. On the back, every
    /// lens sits behind one device that switches between them as it zooms.
    /// In Cinematic mode, the first of that side's cameras that has it, which
    /// on the front is the TrueDepth camera; or else the usual one.
    private static func camera(at position: AVCaptureDevice.Position, cinematic: Bool) -> AVCaptureDevice? {
        typealias DeviceType = AVCaptureDevice.DeviceType
        func first(of types: [DeviceType], where test: (AVCaptureDevice) -> Bool = { _ in true }) -> AVCaptureDevice? {
            types.lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: position) }.first(where: test)
        }
        let usual: [DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTrueDepthCamera]
        guard cinematic else { return first(of: usual, where: { $0.formats.contains { resolution(of: $0) != nil } }) }
        let candidates = position == .front ? [.builtInTrueDepthCamera] + usual : usual
        return first(of: candidates, where: recordsCinematic) ?? first(of: usual)
    }

    /// The zoom factor of the main lens, the Camera app's 1×. A device with an
    /// ultra wide starts at it, 0.5×, and reaches the main lens at its first switch.
    /// On iOS 18 and later a back camera says so itself. A front ultra wide,
    /// such as the iPhone 17's square camera or an iPad's Center Stage camera,
    /// is 0.5× at its widest and 1× at its 2× crop, the Camera app's usual
    /// selfie view. Any other front camera is 1× at its widest.
    static func mainLensZoomFactor(of device: AVCaptureDevice) -> CGFloat {
        if device.position == .front {
            if #available(iOS 18.0, *), device.displayVideoZoomFactorMultiplier > 0,
               device.displayVideoZoomFactorMultiplier < 0.75 {
                return 1 / device.displayVideoZoomFactorMultiplier
            }
            return device.deviceType == .builtInUltraWideCamera ? 2 : 1
        }
        if #available(iOS 18.0, *), device.displayVideoZoomFactorMultiplier > 0, device.displayVideoZoomFactorMultiplier != 1 {
            return 1 / device.displayVideoZoomFactorMultiplier
        }
        guard device.constituentDevices.contains(where: { $0.deviceType == .builtInUltraWideCamera }),
              let main = device.virtualDeviceSwitchOverVideoZoomFactors.first else { return 1 }
        return CGFloat(truncating: main)
    }

    private static func zoomToMainLens(_ device: AVCaptureDevice) {
        zoom(device, to: 1)
    }

    /// Zooms to a stop as the Camera app counts it, 1× being the main lens.
    private static func zoom(_ device: AVCaptureDevice, to zoom: Double) {
        guard (try? device.lockForConfiguration()) != nil else { return }
        // Within what the camera allows now, which Center Stage narrows.
        let factor = CGFloat(zoom) * mainLensZoomFactor(of: device)
        device.videoZoomFactor = min(max(factor, device.minAvailableVideoZoomFactor),
                                     device.maxAvailableVideoZoomFactor)
        device.unlockForConfiguration()
    }

    func switchCamera() async throws -> CameraState {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    guard !self.recordingRequested, let old = self.videoInput,
                          let device = Self.camera(at: old.device.position == .front ? .back : .front,
                                                   cinematic: self.preferred.cinematic)
                    else { throw CameraError.unavailable }
                    let input = try AVCaptureDeviceInput(device: device)
                    if self.usesDepth { self.holdCenterStage(forNow: !self.wantsDepth) }
                    guard self.replace(old, with: input) else {
                        // Set up again, as the camera it was.
                        try self.applySettings()
                        throw CameraError.unavailable
                    }
                    try self.applySettings()
                    guard let state = self.state else { throw CameraError.unavailable }
                    continuation.resume(returning: state)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    /// What a touch on the picture did.
    enum Focus {
        /// Focused there. Cinematic can still transition to another subject.
        case point
        /// Focus and brightness held where they are.
        case locked
        /// Cinematic mode chooses the subject again.
        case automatic
    }

    func focus(at point: CGPoint, locks: Bool) async -> Focus? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.focusOnQueue(at: point, locks: locks)) }
        }
    }

    private func focusOnQueue(at point: CGPoint, locks: Bool) -> Focus? {
        guard let input = videoInput else { return nil }
        let device = input.device
        guard (try? device.lockForConfiguration()) != nil else { return nil }
        defer { device.unlockForConfiguration() }
        let exposed = Self.expose(device, at: point, locks: locks)
        device.isSubjectAreaChangeMonitoringEnabled = !locks
        // The reader's subject, not the face, until focus starts over.
        followsFace = false
        forgetFace()
        if #available(iOS 26.0, *), input.isCinematicVideoCaptureEnabled {
            // Cinematic mode owns the focus mode; it takes subjects instead.
            device.isSubjectAreaChangeMonitoringEnabled = false
            if locks {
                return Self.moveCinematicFocus { device.setCinematicVideoFixedFocus(at: point, focusMode: .strong) }
                    ? .locked : nil
            }
            // A normal tap selects a subject without disabling automatic
            // focus transitions. A long press explicitly locks the focus plane.
            return Self.moveCinematicFocus { device.setCinematicVideoTrackingFocus(at: point, focusMode: .weak) }
                ? .point : nil
        }
        // Focusing once and then holding is the lock; continuous keeps it sharp
        // as the reader moves a little.
        let mode: AVCaptureDevice.FocusMode = locks ? .autoFocus : .continuousAutoFocus
        if device.isFocusPointOfInterestSupported, device.isFocusModeSupported(mode) {
            device.focusPointOfInterest = point
            device.focusMode = mode
        } else if !exposed {
            return nil
        }
        return locks ? .locked : .point
    }

    /// Moves Cinematic mode's focus, and says whether it did. iOS raises an
    /// exception when the camera isn't set up for Cinematic any more, which
    /// can change between checking that and here.
    private static func moveCinematicFocus(_ move: () -> Void) -> Bool {
        (try? ExceptionCatcher.perform(move)) != nil
    }

    /// Sets the brightness from that point, and holds it there if locked.
    private static func expose(_ device: AVCaptureDevice, at point: CGPoint, locks: Bool) -> Bool {
        let mode: AVCaptureDevice.ExposureMode = locks ? .autoExpose : .continuousAutoExposure
        guard device.isExposurePointOfInterestSupported, device.isExposureModeSupported(mode) else { return false }
        device.exposurePointOfInterest = point
        device.exposureMode = mode
        return true
    }

    func resetFocus() {
        queue.async { self.resetFocusOnQueue() }
    }

    /// Makes the picture brighter or darker by this many stops, at once and
    /// mid-take too, in Cinematic mode or not.
    func setExposure(_ stops: Float) {
        queue.async {
            self.preferred.exposure = stops
            guard let device = self.videoInput?.device else { return }
            self.effective.exposure = Self.expose(device, by: stops)
        }
    }

    /// Biases the camera's automatic exposure by `stops`, within what it and
    /// the setting allow, and says what it set. It holds through a focus
    /// lock, and the camera keeps it until it's changed.
    private static func expose(_ device: AVCaptureDevice, by stops: Float) -> Float {
        let range = CameraSettings.exposureRange
        let low = max(range.lowerBound, device.minExposureTargetBias)
        let high = min(range.upperBound, device.maxExposureTargetBias)
        let bias = stops.isFinite && low <= high ? min(max(stops, low), high) : 0
        guard (try? device.lockForConfiguration()) != nil else { return device.exposureTargetBias }
        defer { device.unlockForConfiguration() }
        if device.exposureTargetBias != bias { device.setExposureTargetBias(bias, completionHandler: nil) }
        return bias
    }

    private func resetFocusOnQueue() {
        guard let input = videoInput else { return }
        let device = input.device
        guard (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        let center = CGPoint(x: 0.5, y: 0.5)
        // Outside Cinematic mode, focus already on a face stays there: the
        // reader moving changes the picture, and shouldn't send the focus to
        // the middle and back.
        let onFace = followsFace && followedFacePoint != nil
        device.isSubjectAreaChangeMonitoringEnabled = true
        followsFace = true
        if #available(iOS 26.0, *), input.isCinematicVideoCaptureEnabled {
            // Until a face is found, which then holds the focus.
            forgetFace()
            _ = Self.expose(device, at: center, locks: false)
            device.isSubjectAreaChangeMonitoringEnabled = false
            _ = Self.moveCinematicFocus { device.setCinematicVideoTrackingFocus(at: center, focusMode: .weak) }
        } else if !onFace {
            Self.meter(device, at: center)
        }
    }

    func setZoom(_ value: Double, smoothly: Bool) {
        queue.async {
            guard let input = self.videoInput else { return }
            let device = input.device
            do {
                try device.lockForConfiguration()
                defer { device.unlockForConfiguration() }
                let range = Self.zoomRange(of: input)
                let target = min(max(CGFloat(value), range.lowerBound), range.upperBound)
                device.cancelVideoZoomRamp()
                if smoothly {
                    device.ramp(toVideoZoomFactor: target, withRate: 2)
                } else {
                    device.videoZoomFactor = target
                }
            } catch {
                // Zoom failure should not interrupt a recording.
            }
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async {
            guard self.recordingRequested, !self.stopRequested else { return }
            if #available(iOS 18.0, *) {
                if paused { self.output.pauseRecording() } else { self.output.resumeRecording() }
            } else if paused {
                self.fallbackPauseRequested = true
                self.output.stopRecording()
            } else {
                guard self.fallbackPaused, let first = self.segments.first else { return }
                let url = first.deletingLastPathComponent().appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
                do {
                    guard self.session.isRunning, let connection = self.output.connection(with: .video),
                          connection.isActive else { throw CameraError.unavailable }
                    if connection.isVideoRotationAngleSupported(self.recordingRotation) {
                        connection.videoRotationAngle = self.recordingRotation
                    }
                    self.fallbackPaused = false
                    self.segments.append(url)
                    try self.startRecording(to: url)
                } catch {
                    SupportDetails.recordProblem("Video recording resume", error)
                    // The take so far is kept, and stays paused.
                    self.segments.removeAll { $0 == url }
                    self.fallbackPaused = true
                    self.onEvent?(.configurationFailed(String(localized: "Camera is not ready. Try again.")))
                    self.onEvent?(.paused)
                }
            }
        }
    }

    func start(url: URL, rotation: CGFloat) {
        queue.async {
            guard self.session.isRunning, self.settingsApplied, !self.recordingRequested,
                  let connection = self.output.connection(with: .video), connection.isActive else {
                SupportDetails.recordProblem("Video recording start, camera not ready")
                self.onEvent?(.finished(url, String(localized: "Camera is not ready. Try again.")))
                return
            }
            if connection.isVideoRotationAngleSupported(rotation) { connection.videoRotationAngle = rotation }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = self.mirrorsRecording
            }
            self.stopRequested = false
            self.fallbackPauseRequested = false
            self.fallbackPaused = false
            self.segments = [url]
            self.recordingRotation = rotation
            self.recordingRequested = true
            do {
                try self.startRecording(to: url)
            } catch {
                SupportDetails.recordProblem("Video recording start", error)
                self.recordingRequested = false
                self.segments = []
                self.onEvent?(.finished(url, String(localized: "Camera is not ready. Try again.")))
            }
        }
    }

    /// Raises an exception if the camera went away since it was checked.
    private func startRecording(to url: URL) throws {
        try ExceptionCatcher.perform { self.output.startRecording(to: url, recordingDelegate: self) }
    }

    func stop() {
        queue.async { self.stopOnQueue() }
    }

    private func stopOnQueue() {
        stopRequested = true
        if fallbackPaused {
            fallbackPaused = false
            finishRecording(error: nil)
        } else if output.isRecording {
            output.stopRecording()
        } else if #available(iOS 18.0, *), output.isRecordingPaused {
            output.stopRecording()
        }
    }

    func suspend() {
        queue.async {
            self.stopOnQueue()
            self.session.stopRunning()
            Self.isOn.withLock { $0 = false }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async {
            self.onEvent?(self.segments.count > 1 ? .recordingResumed : .started)
            if self.stopRequested { self.output.stopRecording() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection], error: Error?) {
        queue.async {
            let nsError = error as NSError?
            let succeeded = error == nil || (nsError?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true)
            if self.fallbackPauseRequested, !self.stopRequested, succeeded {
                self.fallbackPauseRequested = false
                self.fallbackPaused = true
                self.onEvent?(.paused)
            } else {
                if !succeeded { SupportDetails.recordProblem("Video recording", error) }
                self.finishRecording(error: succeeded ? nil : error?.localizedDescription)
            }
        }
    }

    @available(iOS 18.0, *)
    func fileOutput(_ output: AVCaptureFileOutput, didPauseRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async { self.onEvent?(.paused) }
    }

    @available(iOS 18.0, *)
    func fileOutput(_ output: AVCaptureFileOutput, didResumeRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        queue.async { self.onEvent?(.recordingResumed) }
    }

    private func finishRecording(error: String?) {
        recordingRequested = false
        guard let first = segments.first else { return }
        let files = segments
        segments = []
        guard error == nil, files.count > 1 else {
            onEvent?(.finished(first, error))
            return
        }
        onEvent?(.saving)
        // Below the reader's priority, so the script keeps scrolling smoothly.
        Task(priority: .utility) {
            do {
                let merged = try await Self.joinSegments(files)
                files.forEach { try? FileManager.default.removeItem(at: $0) }
                onEvent?(.finished(merged, nil))
            } catch {
                SupportDetails.recordProblem("Joining video", error)
                onEvent?(.finished(first, String(localized: "Could not join the recording. Your video segments are kept in CueCard for saving or sharing.")))
            }
        }
    }

    private static func joinSegments(_ files: [URL]) async throws -> URL {
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CameraError.unavailable }
        var cursor = CMTime.zero
        for file in files {
            let asset = AVURLAsset(url: file)
            let duration = try await asset.load(.duration)
            guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { throw CameraError.unavailable }
            if cursor == .zero { video.preferredTransform = try await sourceVideo.load(.preferredTransform) }
            try video.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: sourceVideo, at: cursor)
            if let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first {
                let audioRange = try await sourceAudio.load(.timeRange)
                let range = CMTimeRangeGetIntersection(audioRange, otherRange: CMTimeRange(start: .zero, duration: duration))
                try audio.insertTimeRange(range, of: sourceAudio, at: cursor + range.start)
            }
            cursor = cursor + duration
        }
        let url = files[0].deletingLastPathComponent().appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough)
        else { throw CameraError.unavailable }
        exporter.outputURL = url
        exporter.outputFileType = .mov
        await exporter.export()
        guard exporter.status == .completed else {
            try? FileManager.default.removeItem(at: url)
            throw exporter.error ?? CameraError.unavailable
        }
        return url
    }

    /// Hears Center Stage turned on or off, which is the same for every
    /// camera: by CueCard, or by the reader in Control Center. There's one,
    /// kept for good: a change can come on any thread, even as a camera closes.
    private static let centerStageObserver = CenterStageObserver()

    private final class CenterStageObserver: NSObject {
        private static let keyPath = "centerStageEnabled"

        override init() {
            super.init()
            (AVCaptureDevice.self as AnyObject).addObserver(self, forKeyPath: Self.keyPath, options: [.new], context: nil)
        }

        override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                   change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
            NotificationCenter.default.post(name: CameraCapture.centerStageDidChange, object: nil)
        }
    }

    private enum CameraError: LocalizedError {
        case unavailable
        var errorDescription: String? { String(localized: "Camera or microphone unavailable. Try again on a device with a camera.") }
    }
}

/// Carries a new video's ID out of the change that adds it to Photos.
private final class SavedAsset: @unchecked Sendable {
    var id: String?
}
