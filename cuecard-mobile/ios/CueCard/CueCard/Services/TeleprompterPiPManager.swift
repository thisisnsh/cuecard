import AVKit
import CoreMotion
import UIKit
import SwiftUI
#if DEBUG
import os

private let pipPerformanceLog = OSLog(subsystem: "com.thisisnsh.cuecard.ios", category: .pointsOfInterest)
#endif

/// The app and PiP read this same snapshot. Neither presentation owns a clock.
struct TeleprompterPlaybackState: Equatable {
    var elapsedTime: Double = 0
    var scriptTime: Double = 0
    var isPlaying = false
    var isCountingDown = false
    var countdownValue = 0
    var hasStarted = false
    var snapToken = 0
}

@MainActor
final class TeleprompterPiPManager: NSObject, ObservableObject {
    static let shared = TeleprompterPiPManager()

    @Published private(set) var playback = TeleprompterPlaybackState() {
        didSet { syncWatch() }
    }
    @Published private(set) var isPiPActive = false
    @Published private(set) var isPiPPossible = false
    /// The reader restores its scroll position while PiP's content is hidden.
    @Published private(set) var restorationRequest: UUID?
    private var restorationCompletion: ((Bool) -> Void)?
    private var restorationTimeout: DispatchWorkItem?

    private var settings: TeleprompterSettings = .default
    private var text = ""
    private var isDarkMode = false
    private var palette: ThemePalette { settings.theme.shown(in: isDarkMode ? .dark : .light) }
    private var referenceLineStarts: [Int] = []
    /// How far the reader's margin is set in past its narrowest, as a share of
    /// the reader's width. The floating window sets its own in as far.
    private var marginShare: CGFloat = 0
    private var clockTimer: Timer?
    private var playbackAnchor: CFTimeInterval?
    private var elapsedAtAnchor: Double = 0
    private var scriptAtAnchor: Double = 0
    private var overlayLineAtAnchor: Double = 0
    private var countdownDeadline: CFTimeInterval?

    private var pipController: AVPictureInPictureController?
    private var sourceView: UIView?
    private var pipViewController: TeleprompterPiPViewController?
    private var requestedContentSize: CGSize?
    private var contentView: TeleprompterPiPContentView?
    private weak var readerHost: TeleprompterReaderHostView?
    /// Remember the reader before leaving. During restoration the scene can
    /// temporarily report Home's portrait orientation; that is not our target.
    private var readerReturnOrientation: UIInterfaceOrientation = .portrait
    private var isRestoringToReader = false
    private var renderer: TeleprompterOverlayRenderer?
    private var possibilityObservation: NSKeyValueObservation?
    private var isStartingPiP = false
    private var isStoppingPiP = false
    private var isCameraPresented = false
    private var lastFrameTime: CFTimeInterval = 0
    /// The overlay line the floating window shows, easing toward the one
    /// playback is at, as the in-app reader eases its scroll. Voice Control
    /// moves the position in steps as words are heard; painted as they come,
    /// each step is a jump. Nil until the next paint places it outright.
    private var displayedOverlayLine: Double?
    private var displayedSnapToken = 0
    /// How the phone is held. The floating window is laid out in the
    /// interface of whatever app is in front, which needn't turn with the
    /// phone, so the page is turned to stay upright to the reader.
    private let holdMonitor = DeviceHoldMonitor()
    private var lifecycleObservers: [NSObjectProtocol] = []
    /// Locked with a passcode. iOS closes an app that draws then.
    private var isDeviceLocked = false
    /// Clockwise quarter turns the page is drawn at inside the window.
    private var pageTurns = 0
    /// What the watch was last told, so it is only told again on a change.
    private var watchTimer: TeleprompterTimerState?
    /// The script moves with the reader's voice, not the clock. The clock
    /// still runs, for the timer.
    private(set) var followsVoice = false
    /// The character Voice Control last brought to the reading line, until the
    /// script is moved some other way. Each layout shows the whole line it's
    /// on, so the reading line sits on a line's start rather than this
    /// character, and this keeps where the voice actually is.
    private var followedCharacter: Double?

    /// The overlay is repainted on the clock's tick. It is a view rather than a
    /// video, so there is no queue to fill ahead of time: each tick draws the
    /// position the clock is at when it fires.
    private static let paintRate: Double = 1.0 / 30
    /// The same easing as the in-app reader's scroll.
    private static let easingTimeConstant: Double = 0.12

    private override init() { super.init() }

    private var linesPerSecond: Double { Double(settings.linesPerMinute) / 60 }
    private var scriptDuration: Double {
        guard linesPerSecond > 0 else { return 0 }
        return Double(max(referenceLineStarts.count - 1, 0)) / linesPerSecond
    }
    private var characterPosition: Double { characterPosition(for: playback) }
    private func characterPosition(for state: TeleprompterPlaybackState) -> Double {
        TeleprompterTextLayout.characterPosition(
            forLine: state.scriptTime * linesPerSecond, starts: referenceLineStarts
        )
    }

    /// The presentation being watched moves at a steady rate in its own lines;
    /// the other follows it through the shared character position. Lines wrap
    /// differently in the two layouts, so a position driven by the full-screen
    /// lines lurches in the floating window at every line break, and vice versa.
    private var overlayDrives: Bool { isPiPActive || isStartingPiP }
    /// The lines/minute pace, converted so both layouts cover the script in the
    /// same time.
    private var overlayLinesPerSecond: Double {
        guard let renderer, renderer.lineCount > 1, referenceLineStarts.count > 1 else { return linesPerSecond }
        return linesPerSecond * Double(renderer.lineCount - 1) / Double(referenceLineStarts.count - 1)
    }
    private func overlayLine(for state: TeleprompterPlaybackState) -> Double {
        renderer?.linePosition(forCharacter: characterPosition(for: state)) ?? 0
    }
    private func scriptTime(forOverlayLine line: Double) -> Double {
        guard let renderer, linesPerSecond > 0 else { return playback.scriptTime }
        let character = renderer.characterPosition(forLine: line)
        return TeleprompterTextLayout.linePosition(forCharacter: character, starts: referenceLineStarts) / linesPerSecond
    }

    private struct Projection {
        var state: TeleprompterPlaybackState
        var overlayLine: Double
    }

    func configure(text: String, settings: TeleprompterSettings, timerDuration: Int, colorScheme: ColorScheme) {
        cleanup()
        self.settings = settings
        self.text = text
        isDarkMode = colorScheme == .dark
        playback = TeleprompterPlaybackState()
        referenceLineStarts = []
        renderer = TeleprompterOverlayRenderer(text: text, settings: settings, marginShare: marginShare,
                                            timerDuration: timerDuration, palette: palette)
        setupPiP()
        syncWatch()
    }

    /// Settings changed mid-session. The reader stays on the same line through
    /// a speed change, and the floating window is redrawn for anything it shows.
    func update(settings newSettings: TeleprompterSettings, colorScheme: ColorScheme) {
        let newIsDarkMode = colorScheme == .dark
        guard newSettings != settings || newIsDarkMode != isDarkMode else { return }
        advanceClock()
        let line = playback.scriptTime * linesPerSecond
        let needsRedraw = newSettings.pipFontSize != settings.pipFontSize
            || newSettings.overlayAspectRatio != settings.overlayAspectRatio
            || newSettings.theme != settings.theme
            || newSettings.timerDurationSeconds != settings.timerDurationSeconds
            || newSettings.timerStyle != settings.timerStyle
            || newSettings.showsTimer != settings.showsTimer
            || newSettings.mirrorsText != settings.mirrorsText
            || newSettings.flipsTextVertically != settings.flipsTextVertically
            || newSettings.textAlignment != settings.textAlignment
            || newIsDarkMode != isDarkMode
        let speedChanged = newSettings.linesPerMinute != settings.linesPerMinute
        let rotationChanged = newSettings.pipRotation != settings.pipRotation
        settings = newSettings
        isDarkMode = newIsDarkMode

        if speedChanged && linesPerSecond > 0 {
            var state = playback
            state.scriptTime = line / linesPerSecond
            playback = state
        }
        if needsRedraw && renderer != nil { rebuildRenderer() }
        if speedChanged || needsRedraw {
            // A new overlay layout changes its line count and pace as well.
            reanchorPlayback()
            repaintOverlay()
            renderFrame(force: true)
        }
        if rotationChanged { updatePageTurns() }
    }

    /// The reader's margin changed, or the width it's measured against did.
    func updateMargin(share: CGFloat) {
        guard share != marginShare else { return }
        marginShare = share
        guard renderer != nil else { return }
        advanceClock()
        rebuildRenderer()
        // New margins rewrap the overlay, which changes its line count and pace.
        reanchorPlayback()
        repaintOverlay()
        renderFrame(force: true)
    }

    private func rebuildRenderer() {
        let redrawn = TeleprompterOverlayRenderer(text: text, settings: settings, marginShare: marginShare,
                                                timerDuration: settings.timerDurationSeconds, palette: palette)
        renderer = redrawn
        displayedOverlayLine = nil
        sourceView?.backgroundColor = redrawn.backgroundColor
        contentView?.renderer = redrawn
        pipViewController?.view.backgroundColor = redrawn.backgroundColor
        applyPreferredContentSize()
    }

    /// Full-screen line starts are the definition of the lines/minute setting.
    /// Both layouts address the same UTF-16 text, including cues and whitespace.
    func updateReferenceLayout(_ starts: [Int]) {
        guard starts != referenceLineStarts else { return }
        advanceClock()
        let character = followedCharacter ?? characterPosition
        let hadLayout = !referenceLineStarts.isEmpty
        referenceLineStarts = starts
        if hadLayout && linesPerSecond > 0 {
            var line = TeleprompterTextLayout.linePosition(forCharacter: character, starts: starts)
            if followedCharacter != nil { line = Self.wholeLine(line) }
            var state = playback
            state.scriptTime = line / linesPerSecond
            state.snapToken += 1
            playback = state
            reanchorPlayback()
        }
        repaintOverlay()
        renderFrame(force: true)
    }

    func togglePlayPause() {
        if playback.isPlaying || playback.isCountingDown { pause() } else { play() }
    }

    /// Native PiP Play and the in-app Play button follow the same start delay.
    /// Following a voice, the reader starting to speak is the start, so
    /// there's no delay to count down.
    func play(countsDown: Bool = true) {
        guard !playback.isPlaying, !playback.isCountingDown else { return }
        var state = playback
        if countsDown && !state.hasStarted && settings.countdownSeconds > 0 {
            state.isCountingDown = true
            state.countdownValue = settings.countdownSeconds
            countdownDeadline = CACurrentMediaTime() + Double(settings.countdownSeconds)
        } else {
            state.isPlaying = true
            state.hasStarted = true
        }
        playback = state
        reanchorPlayback()
        startClock()
        repaintOverlay()
        renderFrame(force: true)
    }

    /// Start scrolling now, without waiting out the rest of the countdown.
    func skipCountdown() {
        guard countdownDeadline != nil else { return }
        countdownDeadline = CACurrentMediaTime()
        advanceClock()
    }

    func pause() {
        advanceClock()
        var state = playback
        state.isPlaying = false
        state.isCountingDown = false
        state.countdownValue = 0
        playback = state
        countdownDeadline = nil
        playbackAnchor = nil
        syncClock()
        repaintOverlay()
        renderFrame(force: true)
    }

    func restart() {
        countdownDeadline = nil
        playbackAnchor = nil
        followedCharacter = nil
        let nextSnap = playback.snapToken + 1
        playback = TeleprompterPlaybackState(snapToken: nextSnap)
        syncClock()
        repaintOverlay()
        renderFrame(force: true)
    }

    /// A drag or native skip changes only the script position, never the timer.
    func seek(toLine line: Double) {
        guard line.isFinite, linesPerSecond > 0 else { return }
        seek(toScriptTime: line / linesPerSecond)
    }

    /// Move the script with the reader's voice instead of the clock, or back.
    func setFollowsVoice(_ follows: Bool) {
        guard follows != followsVoice else { return }
        advanceClock()
        followsVoice = follows
        followedCharacter = nil
        reanchorPlayback()
        repaintOverlay()
    }

    /// The script as the teleprompter sets it, which reading positions count
    /// characters of.
    var readingText: String? { renderer?.string }

    /// Where the reading line is in `readingText`.
    var readingCharacter: Double { followedCharacter ?? characterPosition }

    /// Bring the line the reader's voice has reached to the reading line,
    /// scrolling there rather than jumping: on the reading guide in the app,
    /// and at the top of the floating window.
    func follow(toCharacter character: Double) {
        guard character.isFinite, linesPerSecond > 0, referenceLineStarts.count > 1 else { return }
        let line = TeleprompterTextLayout.linePosition(forCharacter: character, starts: referenceLineStarts)
        seek(toScriptTime: Self.wholeLine(line) / linesPerSecond, snaps: false)
        followedCharacter = character
        repaintOverlay()
    }

    /// The line a fractional line position is on. A position that lands a
    /// hair short of a line's start, after a round trip through seconds,
    /// still counts as that line.
    private static func wholeLine(_ position: Double) -> Double {
        (position + 1e-6).rounded(.down)
    }

    /// The overlay line the floating window shows on its reading line.
    /// Following a voice, that's the whole line the voice is on, read from
    /// the top of the window.
    private func shownOverlayLine(for state: TeleprompterPlaybackState) -> Double {
        guard followsVoice, let renderer else { return overlayLine(for: state) }
        return Self.wholeLine(renderer.linePosition(forCharacter: followedCharacter ?? characterPosition(for: state)))
    }

    /// A script is open in the teleprompter, so there is playback to control.
    var hasSession: Bool { renderer != nil }

    /// Move the script by a number of its seconds, from where it shows now.
    /// Playing on past the last line leaves the text resting there, so a skip
    /// back from the end counts from the last line rather than the clock.
    func skip(bySeconds seconds: Double) {
        advanceClock()
        seek(toScriptTime: min(playback.scriptTime, scriptDuration) + seconds)
    }

    /// The full-screen line each `[anchor]` in the script is on, in order.
    private var anchorLines: [Double] {
        (renderer?.anchorPositions ?? []).map {
            TeleprompterTextLayout.linePosition(forCharacter: Double($0), starts: referenceLineStarts).rounded(.down)
        }
    }

    /// The line the script shows on the reading line now. Past the last line
    /// the text rests there.
    private var currentLine: Double {
        min(playback.scriptTime, scriptDuration) * linesPerSecond
    }

    /// The anchor the next jump forward lands on, if there's one ahead. The
    /// end of the script counts as one, after the last.
    private var nextAnchorLine: Double? {
        let current = currentLine
        return (anchorLines + [scriptDuration * linesPerSecond]).first { $0 > current + 0.05 }
    }

    /// Where a jump back lands: the start of the stretch being read, or —
    /// within its first line — the anchor before that. The start of the
    /// script counts as one.
    private var previousAnchorLine: Double? {
        let current = currentLine
        return ([0] + anchorLines).last { $0 < current - 1 }
    }

    var canJumpToNextAnchor: Bool { nextAnchorLine != nil }
    var canJumpToPreviousAnchor: Bool { previousAnchorLine != nil }

    /// Move the script to the next `[anchor]`, or back to the one before. Like a
    /// drag, the timer is left as it is.
    func jumpToAnchor(forward: Bool) {
        advanceClock()
        guard let line = forward ? nextAnchorLine : previousAnchorLine, linesPerSecond > 0 else { return }
        seek(toScriptTime: line / linesPerSecond, snaps: false)
    }

    /// - Parameter snaps: Whether the script settles there at once. Otherwise
    ///   it scrolls there, so the reader sees which way it went.
    private func seek(toScriptTime seconds: Double, snaps: Bool = true) {
        guard seconds.isFinite else { return }
        advanceClock()
        followedCharacter = nil
        var state = playback
        state.scriptTime = min(max(seconds, 0), scriptDuration)
        if snaps { state.snapToken += 1 }
        playback = state
        reanchorPlayback()
        repaintOverlay()
        renderFrame(force: true)
    }

    /// The session timer as the watch shows it. Nil while no script is open.
    var timerState: TeleprompterTimerState? {
        guard hasSession else { return nil }
        return Self.timerState(
            for: playback,
            countdownRemaining: countdownDeadline.map { max(0, $0 - CACurrentMediaTime()) },
            timerDuration: settings.timerDurationSeconds,
            style: settings.timerStyle
        )
    }

    /// The same time and color as the in-app timer.
    private static func timerState(for playback: TeleprompterPlaybackState,
                                   countdownRemaining: Double?,
                                   timerDuration: Int,
                                   style: TimerStyle) -> TeleprompterTimerState {
        let now = Date()
        if playback.isCountingDown {
            return TeleprompterTimerState(phase: .countingDown, stage: .countdown,
                                          zeroDate: now.addingTimeInterval(countdownRemaining ?? Double(playback.countdownValue)),
                                          pausedSeconds: 0, isOvertime: false)
        }

        let elapsed = playback.elapsedTime
        let remaining = timerDuration - Int(elapsed)
        let isOvertime = timerDuration > 0 && remaining < 0
        let stage = style.stage(remaining: remaining, duration: timerDuration)

        if playback.isPlaying {
            return TeleprompterTimerState(phase: .playing, stage: stage,
                                          zeroDate: now.addingTimeInterval(Double(timerDuration) - elapsed),
                                          pausedSeconds: 0, isOvertime: isOvertime)
        }
        return TeleprompterTimerState(phase: .paused, stage: stage,
                                      zeroDate: Date(timeIntervalSince1970: 0),
                                      pausedSeconds: timerDuration > 0 ? remaining : Int(elapsed),
                                      isOvertime: isOvertime)
    }

    /// The watch ticks the running time itself, so it is only told when what
    /// it shows changes.
    private func syncWatch() {
        let state = timerState
        switch (state, watchTimer) {
        case (nil, nil):
            return
        case let (state?, last?) where state.matches(last):
            return
        default:
            watchTimer = state
            WatchSessionService.shared.stateChanged()
        }
    }

    private func reanchorPlayback() {
        elapsedAtAnchor = playback.elapsedTime
        scriptAtAnchor = playback.scriptTime
        overlayLineAtAnchor = overlayLine(for: playback)
        playbackAnchor = playback.isPlaying ? CACurrentMediaTime() : nil
    }

    /// The clock timer also paints the floating window, so it keeps running
    /// while that window is up even with playback paused. A paused window that
    /// loses its picture is repainted on the next tick instead of staying black
    /// until something happens to redraw it.
    private var needsClock: Bool {
        playback.isPlaying || playback.isCountingDown || isPiPActive || isStartingPiP
    }

    private func syncClock() {
        if needsClock { startClock() } else { stopClock() }
    }

    private func startClock() {
        guard clockTimer == nil else { return }
        let timer = Timer(timeInterval: Self.paintRate, target: self,
                          selector: #selector(clockTick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        clockTimer = timer
    }

    private func stopClock() {
        clockTimer?.invalidate()
        clockTimer = nil
    }

    /// Playback as it stands at any host time, past or future, without touching
    /// the shared state. The same projection serves the clock and the frames
    /// queued ahead of it, so a frame's content depends only on its own time.
    private func projection(at hostTime: CFTimeInterval) -> Projection {
        var state = playback
        var anchor = playbackAnchor
        var elapsedBase = elapsedAtAnchor
        var scriptBase = scriptAtAnchor
        var overlayBase = overlayLineAtAnchor
        if let deadline = countdownDeadline {
            if hostTime < deadline {
                let remaining = deadline - hostTime
                state.countdownValue = Int(ceil(remaining))
                return Projection(state: state, overlayLine: overlayLine(for: state))
            }
            state.isCountingDown = false
            state.countdownValue = 0
            state.isPlaying = true
            state.hasStarted = true
            anchor = deadline
            elapsedBase = state.elapsedTime
            scriptBase = state.scriptTime
            overlayBase = overlayLine(for: state)
        }
        guard state.isPlaying, let anchor else {
            return Projection(state: state, overlayLine: overlayLine(for: state))
        }
        let elapsed = max(0, hostTime - anchor)
        state.elapsedTime = elapsedBase + elapsed
        // Following a voice, the script stays where the voice last put it.
        let scrolled = followsVoice ? 0 : elapsed
        if overlayDrives {
            let line = overlayBase + overlayLinesPerSecond * scrolled
            state.scriptTime = scriptTime(forOverlayLine: line)
            return Projection(state: state, overlayLine: line)
        }
        // Deliberately unbounded. Only the rendered text clamps at its last
        // line; reaching it must not pause the video or the session clock.
        state.scriptTime = scriptBase + scrolled
        return Projection(state: state, overlayLine: overlayLine(for: state))
    }

    /// Use a monotonic anchor, so delayed callbacks do not slow playback or the
    /// countdown. This clock continues across PiP entry, exit and restoration.
    private func advanceClock() {
        let now = CACurrentMediaTime()
        let state = projection(at: now).state
        var countdownFinished = false
        if let deadline = countdownDeadline, now >= deadline {
            elapsedAtAnchor = playback.elapsedTime
            scriptAtAnchor = playback.scriptTime
            overlayLineAtAnchor = overlayLine(for: playback)
            playbackAnchor = deadline
            countdownDeadline = nil
            countdownFinished = true
        }
        if state != playback { playback = state }
        if countdownFinished { repaintOverlay() }
    }

    /// Bring the clock up to date under the outgoing driver before a change of
    /// presentation; re-anchoring after the change paces from there.
    private func switchDriver() {
        advanceClock()
    }

    @objc private func clockTick() {
        #if DEBUG
        if isPiPActive || isStartingPiP {
            os_signpost(.event, log: pipPerformanceLog, name: "PiP clock tick")
        }
        #endif
        advanceClock()
        renderFrame()
    }

    /// Every jump in the shared position comes through here. The overlay holds
    /// no queued frames, so a jump is simply the next paint.
    private func repaintOverlay() {
        renderFrame(force: true)
    }

    /// Paint the overlay at the position the clock is at now. The floating
    /// window is a hosted view, not a video: there is no queue to fill ahead and
    /// nothing in the media pipeline for another app to take away, which is what
    /// let a camera recording blank the old sample-buffer window.
    private func renderFrame(force: Bool = false) {
        guard let contentView, renderer != nil, !isDeviceLocked else { return }
        let hostNow = CACurrentMediaTime()
        let renderingPiP = isPiPActive || isStartingPiP || isRestoringToReader
        #if DEBUG
        let signpostID = OSSignpostID(log: pipPerformanceLog)
        os_signpost(.begin, log: pipPerformanceLog, name: "PiP render", signpostID: signpostID)
        defer { os_signpost(.end, log: pipPerformanceLog, name: "PiP render", signpostID: signpostID) }
        #endif
        // Off the overlay the mirrored view only has to stay roughly current for
        // the transition into it; on it, every tick is a frame of the scroll.
        if !renderingPiP && !force {
            guard hostNow - lastFrameTime >= 0.2 else { return }
        }
        contentView.present(linePosition: easedOverlayLine(at: hostNow, easing: renderingPiP), state: playback,
                            readsFromTop: followsVoice,
                            isMirrored: settings.mirrorsText, isFlippedVertically: settings.flipsTextVertically)
        #if DEBUG
        os_signpost(.event, log: pipPerformanceLog, name: "PiP frame submitted")
        #endif
        lastFrameTime = hostNow
    }

    /// The line to paint now: a step toward playback's own, or playback's own
    /// after a snap, before the first paint, and off the overlay, where the
    /// mirrored view has to be exactly where the transition into it starts.
    private func easedOverlayLine(at hostNow: CFTimeInterval, easing: Bool) -> Double {
        let target = shownOverlayLine(for: playback)
        defer { displayedSnapToken = playback.snapToken }
        guard easing, let shown = displayedOverlayLine, displayedSnapToken == playback.snapToken else {
            displayedOverlayLine = target
            return target
        }
        // A late tick catches up no further than a regular one would have.
        let elapsed = min(max(hostNow - lastFrameTime, 0), 0.1)
        let distance = target - shown
        let next = abs(distance) < 0.002
            ? target
            : shown + distance * (1 - exp(-elapsed / Self.easingTimeConstant))
        displayedOverlayLine = next
        return next
    }

    @discardableResult
    func startPiP(minimizeApp: Bool = false) -> Bool {
        guard !isCameraPresented, !isPiPActive, !isStartingPiP,
              let controller = pipController, controller.isPictureInPicturePossible else { return false }
        prepareForPiPEntry()
        if minimizeApp && UIApplication.shared.applicationState == .active {
            // Use the same automatic PiP entry as swiping Home. Starting PiP
            // first and suspending in didStart stacks two system transitions,
            // which can briefly change the content's corner mask on iOS 27.
            // The scene's background handler also requests PiP if needed.
            UIApplication.shared.perform(#selector(NSXPCConnection.suspend))
            return true
        }
        switchDriver()
        renderFrame(force: true)
        isStartingPiP = true
        reanchorPlayback()
        controller.startPictureInPicture()
        return true
    }

    func stopPiP() { pipController?.stopPictureInPicture() }

    private func prepareForPiPEntry() {
        guard !isCameraPresented, !isPiPActive, !isStartingPiP,
              !isStoppingPiP, !isRestoringToReader else { return }
        updatePageTurns()
        readerHost?.setVideoSourceLayoutFrozen(true)
        pipViewController?.setContentHidden(false)
    }

    /// The in-app camera never runs alongside system PiP. Playback is left
    /// alone: recording and the script are started and paused separately.
    /// Turning off automatic start alone still let swiping Home open an empty
    /// black window over the camera, so the controller is let go entirely
    /// and built again once the camera closes.
    func setCameraPresented(_ presented: Bool) {
        guard presented != isCameraPresented else { return }
        isCameraPresented = presented
        if presented {
            // An open window closes first; its stop delegate lets it go.
            if isPiPActive || isStartingPiP { stopPiP() } else { releaseController() }
        } else if pipController == nil {
            setupPiP()
        }
    }

    private func releaseController() {
        possibilityObservation = nil
        holdMonitor.stop()
        holdMonitor.onChange = nil
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers = []
        pipController?.delegate = nil
        pipController = nil
        contentView?.removeFromSuperview()
        contentView = nil
        pipViewController = nil
        requestedContentSize = nil
        sourceView?.removeFromSuperview()
        sourceView = nil
        readerHost?.setVideoSourceLayoutFrozen(false)
        isPiPPossible = false
    }

    /// Called when returning to the foreground; there is no state to copy back.
    func refreshPresentation() {
        advanceClock()
        renderFrame(force: true)
    }

    func attachReader(_ host: TeleprompterReaderHostView) {
        readerHost = host
        if UIApplication.shared.applicationState == .active,
           !isPiPActive, !isStartingPiP, !isStoppingPiP, !isRestoringToReader,
           let orientation = host.window?.windowScene?.effectiveGeometry.interfaceOrientation,
           orientation != .unknown {
            readerReturnOrientation = orientation
        }
        if let sourceView {
            host.installVideoSource(sourceView, aspectRatio: sourceAspectRatio)
        } else if renderer != nil {
            setupPiP()
        }
    }

    func completeRestoration(_ request: UUID, restored: Bool = true) {
        guard restorationRequest == request else { return }
        let completion = restorationCompletion
        restorationCompletion = nil
        restorationTimeout?.cancel()
        restorationTimeout = nil
        restorationRequest = nil
        if !restored {
            isRestoringToReader = false
            readerHost?.cancelVideoRestoration()
            if isPiPActive && !isStoppingPiP {
                readerHost?.setVideoSourceLayoutFrozen(true)
                pipViewController?.setContentHidden(false)
            }
        }
        completion?(restored)
    }

    func cleanup() {
        if let request = restorationRequest { completeRestoration(request, restored: false) }
        stopClock()
        countdownDeadline = nil
        playbackAnchor = nil
        possibilityObservation = nil
        holdMonitor.stop()
        holdMonitor.onChange = nil
        lifecycleObservers.forEach { NotificationCenter.default.removeObserver($0) }
        lifecycleObservers = []
        pageTurns = 0
        pipController?.delegate = nil
        pipController?.stopPictureInPicture()
        pipController = nil
        contentView?.removeFromSuperview()
        contentView = nil
        pipViewController = nil
        requestedContentSize = nil
        sourceView?.removeFromSuperview()
        sourceView = nil
        readerHost?.cancelVideoRestoration()
        readerHost?.setVideoSourceLayoutFrozen(false)
        isRestoringToReader = false
        renderer = nil
        isPiPActive = false
        isPiPPossible = false
        isStartingPiP = false
        isStoppingPiP = false
        isCameraPresented = false
        followsVoice = false
        followedCharacter = nil
        lastFrameTime = 0
        displayedOverlayLine = nil
        syncWatch()
    }

    func disable() { cleanup() }

    /// Prepare for the interface PiP will be over, even while the reader is
    /// still visible. Switching between the reader and Home Screen coordinates
    /// on lifecycle notifications caused a second rotation after PiP opened.
    private var floatingHostQuarterTurns: Int {
        return UIDevice.current.userInterfaceIdiom == .pad ? holdMonitor.quarterTurns : 0
    }

    private var floatingPageTurns: Int {
        switch settings.pipRotation {
        case .auto: return (holdMonitor.quarterTurns - floatingHostQuarterTurns + 4) % 4
        case .portrait: return 0
        case .landscape: return (holdMonitor.sidewaysQuarterTurns - floatingHostQuarterTurns + 4) % 4
        }
    }

    private var readerPageTurns: Int {
        let readerTurns: Int
        switch readerHost?.window?.windowScene?.effectiveGeometry.interfaceOrientation {
        case .landscapeRight: readerTurns = 1
        case .portraitUpsideDown: readerTurns = 2
        case .landscapeLeft: readerTurns = 3
        default: readerTurns = 0
        }
        return (pageTurns + floatingHostQuarterTurns - readerTurns + 4) % 4
    }

    private var sourceAspectRatio: CGFloat? {
        // Keep the existing full-reader transition in portrait.
        guard readerHost?.window?.windowScene?.effectiveGeometry.interfaceOrientation.isLandscape == true else {
            return nil
        }
        guard let size = renderer?.logicalSize else { return 16.0 / 9.0 }
        return readerPageTurns % 2 == 0 ? size.width / size.height : size.height / size.width
    }

    private func startFollowingHold() {
        holdMonitor.onChange = { [weak self] in self?.updatePageTurns() }
        holdMonitor.start()
        isDeviceLocked = !UIApplication.shared.isProtectedDataAvailable
        let center = NotificationCenter.default
        lifecycleObservers = [
            UIApplication.willResignActiveNotification,
            UIApplication.didBecomeActiveNotification,
            UIApplication.protectedDataWillBecomeUnavailableNotification,
            UIApplication.protectedDataDidBecomeAvailableNotification
        ].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch name {
                    case UIApplication.protectedDataWillBecomeUnavailableNotification:
                        self.isDeviceLocked = true
                    case UIApplication.protectedDataDidBecomeAvailableNotification:
                        self.isDeviceLocked = false
                        self.renderFrame(force: true)
                    case UIApplication.willResignActiveNotification:
                        self.prepareForPiPEntry()
                    default:
                        self.isDeviceLocked = false
                        // Returning from Control Center or cancelling Home may
                        // reactivate the reader without ever starting PiP.
                        if !self.isPiPActive, !self.isStartingPiP,
                           !self.isStoppingPiP, !self.isRestoringToReader {
                            self.readerHost?.setVideoSourceLayoutFrozen(false)
                        }
                        self.updatePageTurns()
                    }
                }
            }
        }
        updatePageTurns()
    }

    /// The hidden PiP view is kept ready in its destination shape. Text and
    /// size change in the same transaction, before AVKit starts shrinking it.
    private func updatePageTurns() {
        guard !isStartingPiP, !isStoppingPiP, !isRestoringToReader else { return }
        UIView.performWithoutAnimation {
            pageTurns = floatingPageTurns
            contentView?.quarterTurns = pageTurns
            applyPreferredContentSize()
            if let sourceView {
                readerHost?.installVideoSource(sourceView, aspectRatio: sourceAspectRatio)
            }
            pipViewController?.view.layoutIfNeeded()
            contentView?.layer.displayIfNeeded()
        }
    }

    private func applyPreferredContentSize() {
        guard !isStartingPiP, !isStoppingPiP, !isRestoringToReader else { return }
        guard let renderer, let pipViewController else { return }
        let size = renderer.logicalSize
        let preferredSize = pageTurns % 2 == 1
            ? CGSize(width: size.height, height: size.width) : size
        // AVKit may adjust its size while docking. Compare with our last
        // request, not that adjusted value, so didStart doesn't request a
        // second resize and nudge the window after the swipe has finished.
        if requestedContentSize != preferredSize {
            requestedContentSize = preferredSize
            pipViewController.preferredContentSize = preferredSize
        }
    }

    private func setupPiP() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        guard !isCameraPresented, pipController == nil, let host = readerHost, let renderer else { return }
        // Match the page's aspect ratio inside the reader. Using the entire
        // wide landscape reader as a source made AVKit stretch the page during
        // the change to the portrait-coordinate Home Screen.
        let source = UIView()
        source.backgroundColor = renderer.backgroundColor
        host.installVideoSource(source, aspectRatio: sourceAspectRatio)
        sourceView = source

        // A video-call overlay hosts this app's own views. Nothing goes through
        // the media pipeline, so no other app's recording can take it away, and
        // no audio session is needed to hold it open.
        let controller = TeleprompterPiPViewController()
        // Answer at every point, not only once restoration has started: AVKit
        // can ask before it calls the restore delegate.
        controller.readerOrientation = { [weak self] in self?.readerReturnOrientation }
        controller.preferredContentSize = renderer.logicalSize
        requestedContentSize = renderer.logicalSize
        controller.view.backgroundColor = renderer.backgroundColor
        let content = TeleprompterPiPContentView(renderer: renderer)
        content.translatesAutoresizingMaskIntoConstraints = false
        controller.view.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: controller.view.topAnchor),
            content.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor)
        ])
        controller.hostedContent = content
        pipViewController = controller
        contentView = content
        startFollowingHold()

        let pip = AVPictureInPictureController(contentSource: .init(
            activeVideoCallSourceView: source, contentViewController: controller
        ))
        pip.delegate = self
        pip.canStartPictureInPictureAutomaticallyFromInline = true
        pipController = pip
        possibilityObservation = pip.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            Task { @MainActor in
                guard let self, self.pipController === controller else { return }
                self.isPiPPossible = controller.isPictureInPicturePossible
            }
        }
        renderFrame(force: true)
    }
}

extension TeleprompterPiPManager: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard pipController === pictureInPictureController else { return }
        if let request = restorationRequest { completeRestoration(request, restored: false) }
        readerHost?.cancelVideoRestoration()
        isRestoringToReader = false
        isStoppingPiP = false
        switchDriver()
        prepareForPiPEntry()
        isStartingPiP = true
        reanchorPlayback()
        syncClock()
        renderFrame(force: true)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard pipController === pictureInPictureController else { return }
        isStartingPiP = false
        isPiPActive = true
        // Don't lay out the source again at the end of Home's animation.
        // A genuine device turn during entry still needs to be applied.
        if floatingPageTurns != pageTurns { updatePageTurns() }
        // The window is now this app's to keep painting, paused or not.
        syncClock()
        renderFrame(force: true)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard pipController === pictureInPictureController else { return }
        switchDriver()
        if let request = restorationRequest { completeRestoration(request, restored: false) }
        isPiPActive = false
        isStartingPiP = false
        isStoppingPiP = false
        isRestoringToReader = false
        readerHost?.cancelVideoRestoration()
        readerHost?.setVideoSourceLayoutFrozen(false)
        updatePageTurns()
        reanchorPlayback()
        syncClock()
        refreshPresentation()
        if isCameraPresented { releaseController() }
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        guard pipController === pictureInPictureController else { return }
        isStoppingPiP = true
        // Hide the entire hosted surface, including its background, before
        // AVKit expands it. The app's own reader stays visible underneath.
        pipViewController?.setContentHidden(true)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        guard pipController === pictureInPictureController else { return }
        switchDriver()
        isStartingPiP = false
        isStoppingPiP = false
        isPiPActive = false
        isRestoringToReader = false
        pipViewController?.setContentHidden(true)
        readerHost?.setVideoSourceLayoutFrozen(false)
        updatePageTurns()
        reanchorPlayback()
        syncClock()
        readerHost?.cancelVideoRestoration()
        print("Could not start PiP: \(error)")
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        guard pipController === pictureInPictureController else {
            completionHandler(false)
            return
        }
        advanceClock()
        if let request = restorationRequest { completeRestoration(request, restored: false) }
        let request = UUID()
        isRestoringToReader = true
        // Hide the entire hosted surface, including its background, before
        // AVKit expands it. The app's own reader stays visible underneath.
        // AVKit can ask for this before willStop, so willStop's hide is not enough.
        pipViewController?.setContentHidden(true)
        readerHost?.setVideoSourceLayoutFrozen(false)
        restorationCompletion = completionHandler
        restorationRequest = request
        // A detached/dismissed reader must not leave AVKit waiting forever.
        // Success comes only from the reader's committed layout, not a delay.
        let timeout = DispatchWorkItem { [weak self] in
            self?.completeRestoration(request, restored: false)
        }
        restorationTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
    }
}

/// AVKit presents this controller during restoration. Its default preferred
/// orientation follows the status bar, which can still be portrait over Home.
/// Prefer the actual reader so a landscape return does not visit portrait.
@MainActor
private final class TeleprompterPiPViewController: AVPictureInPictureVideoCallViewController {
    var readerOrientation: (() -> UIInterfaceOrientation?)?
    /// Hidden on its own too: AVKit can reset the view's alpha while it animates.
    weak var hostedContent: UIView?

    func setContentHidden(_ hidden: Bool) {
        UIView.performWithoutAnimation {
            hostedContent?.isHidden = hidden
            view.alpha = hidden ? 0 : 1
        }
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        if let orientation = readerOrientation?(), orientation != .unknown {
            return orientation
        }
        return super.preferredInterfaceOrientationForPresentation
    }
}

/// The overlay's page, hosted as a view. This is the same drawing the video
/// renderer did, going to a layer the system composites instead of to a sample
/// buffer — which is what keeps it painting while another app uses the camera.
@MainActor
private final class TeleprompterPiPContentView: UIView {
    var renderer: TeleprompterOverlayRenderer {
        didSet {
            backgroundColor = renderer.backgroundColor
            setNeedsDisplay()
        }
    }
    private var linePosition: Double = 0
    private var state = TeleprompterPlaybackState()
    private var readsFromTop = false
    private var isMirrored = false
    private var isFlippedVertically = false
    /// Clockwise quarter turns of the page, to keep it upright to the reader
    /// when the window's interface doesn't turn with the phone.
    var quarterTurns = 0 {
        didSet { if quarterTurns != oldValue { setNeedsDisplay() } }
    }

    init(renderer: TeleprompterOverlayRenderer) {
        self.renderer = renderer
        super.init(frame: CGRect(origin: .zero, size: renderer.logicalSize))
        backgroundColor = renderer.backgroundColor
        isOpaque = true
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func present(linePosition: Double, state: TeleprompterPlaybackState, readsFromTop: Bool,
                 isMirrored: Bool, isFlippedVertically: Bool) {
        guard linePosition != self.linePosition || state != self.state || readsFromTop != self.readsFromTop
            || isMirrored != self.isMirrored || isFlippedVertically != self.isFlippedVertically else { return }
        self.linePosition = linePosition
        self.state = state
        self.readsFromTop = readsFromTop
        self.isMirrored = isMirrored
        self.isFlippedVertically = isFlippedVertically
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(), bounds.width > 0, bounds.height > 0 else { return }
        // The page keeps a fixed logical size, as it did as a video: resizing the
        // overlay scales the page rather than re-wrapping the script, so the line
        // being read never moves under the reader when the window changes size.
        let size = renderer.logicalSize
        let shown = quarterTurns % 2 == 1 ? CGSize(width: size.height, height: size.width) : size
        let scale = min(bounds.width / shown.width, bounds.height / shown.height)
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(quarterTurns) * .pi / 2)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        renderer.draw(in: context, linePosition: linePosition, state: state, readsFromTop: readsFromTop,
                      isMirrored: isMirrored, isFlippedVertically: isFlippedVertically)
        context.restoreGState()
    }
}

/// Shared text construction is essential: character offsets cannot synchronize
/// two layouts if one preserves spaces and the other splits text into words.
@MainActor
enum TeleprompterTextLayout {
    /// Takes no room, and allows no line break beside it. An image is
    /// followed by a run of these, one for each reading line it takes after
    /// the first, so every layout of the script counts its reading time in
    /// characters of its own.
    private static let wordJoiner = "\u{2060}"

    /// The script set for reading, its lines set as `alignment` says. Images
    /// are centered on lines of their own, no taller than `maxImageHeight`.
    static func attributedString(text: String, fontSize: CGFloat, font: ThemeFont, palette: ThemePalette,
                                 alignment: TeleprompterTextAlignment,
                                 maxImageHeight: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var imageRanges: [NSRange] = []
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: font.script(ofSize: fontSize),
            .foregroundColor: palette.text.uiColor
        ]
        let cueAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.cue(ofSize: fontSize * 0.72),
            .foregroundColor: palette.cue.uiColor
        ]
        // An anchor takes no room. It marks whatever is written after it.
        var anchors: [Int] = []
        var isAnchorPending = false
        for (paragraphIndex, paragraph) in text.components(separatedBy: "\n\n").enumerated() {
            if paragraphIndex > 0 { result.append(NSAttributedString(string: "\n")) }
            for (lineIndex, line) in paragraph.components(separatedBy: "\n").enumerated() {
                if lineIndex > 0 { result.append(NSAttributedString(string: "\n")) }
                var follows: CueSegment?
                for segment in TeleprompterParser.segments(in: line) {
                    if case .anchor = segment {
                        isAnchorPending = true
                        continue
                    }
                    switch (follows, segment) {
                    case (nil, _): break
                    case (.image, _), (_, .image):
                        result.append(NSAttributedString(string: "\n", attributes: textAttributes))
                    default:
                        result.append(NSAttributedString(string: " ", attributes: textAttributes))
                    }
                    follows = segment
                    if isAnchorPending {
                        isAnchorPending = false
                        if anchors.last != result.length { anchors.append(result.length) }
                    }
                    switch segment {
                    case .text(let text):
                        for run in RichText.styled(text).runs {
                            var attributes = textAttributes
                            attributes[.font] = font.script(ofSize: fontSize, style: run.style)
                            result.append(NSAttributedString(string: run.text, attributes: attributes))
                        }
                    case .cue(let cue):
                        result.append(NSAttributedString(string: cue, attributes: cueAttributes))
                    case .image(let name):
                        let attachment = ScriptImageAttachment(name: name, maxHeight: maxImageHeight)
                        let image = NSMutableAttributedString(attachment: attachment)
                        image.append(NSAttributedString(
                            string: String(repeating: wordJoiner, count: attachment.readingLines - 1)))
                        image.addAttributes(textAttributes, range: NSRange(location: 0, length: image.length))
                        imageRanges.append(NSRange(location: result.length, length: image.length))
                        result.append(image)
                    case .anchor:
                        break
                    }
                }
            }
        }
        // Each its own value, so anchors on neighboring characters stay apart.
        for (index, anchor) in anchors.enumerated() where anchor < result.length {
            result.addAttribute(anchorKey, value: index, range: NSRange(location: anchor, length: 1))
        }
        let paragraphStyle = NSParagraphStyle.script(ofSize: fontSize, isWide: text.hasWideScript,
                                                     lineSpacing: fontSize * 0.18, paragraphSpacing: fontSize * 0.45,
                                                     alignment: alignment.textAlignment)
        result.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSRange(location: 0, length: result.length))
        if !imageRanges.isEmpty, let centered = paragraphStyle.mutableCopy() as? NSMutableParagraphStyle {
            centered.alignment = .center
            for range in imageRanges {
                result.addAttribute(.paragraphStyle, value: centered, range: range)
            }
        }
        return result
    }

    /// Marks the character an `[anchor]` in the script points at.
    private static let anchorKey = NSAttributedString.Key("CueCardScriptAnchor")

    /// Where each anchor in a script set by `attributedString` points, in order.
    static func anchorPositions(in text: NSAttributedString) -> [Int] {
        var positions: [Int] = []
        text.enumerateAttribute(anchorKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { positions.append(range.location) }
        }
        return positions
    }

    /// The reading lines a laid-out line of the script holds, each with the
    /// offset that puts it on the reading line and the character it starts
    /// at. A line of text is one. A line with an image is as many as the
    /// image takes, spread evenly down it, so the image scrolls past at the
    /// pace of the words around it rather than in the time of one line.
    static func readingLines(in fragment: CGRect, startingAt character: Int,
                             of text: NSAttributedString) -> [(offset: CGFloat, start: Int)] {
        guard character < text.length,
              text.attribute(.attachment, at: character, effectiveRange: nil) is ScriptImageAttachment
        else { return [(fragment.minY, character)] }

        let string = text.string as NSString
        let joiner = (wordJoiner as NSString).character(at: 0)
        var count = 1
        while character + count < string.length, string.character(at: character + count) == joiner {
            count += 1
        }
        return (0..<count).map { line in
            (fragment.minY + fragment.height * CGFloat(line) / CGFloat(count), character + line)
        }
    }

    static func characterPosition(forLine position: Double, starts: [Int]) -> Double {
        guard let last = starts.last else { return 0 }
        let line = max(position, 0)
        guard line < Double(starts.count - 1) else { return Double(last) }
        let index = Int(line)
        return Double(starts[index]) + (line - Double(index)) * Double(starts[index + 1] - starts[index])
    }

    static func linePosition(forCharacter position: Double, starts: [Int]) -> Double {
        guard starts.count > 1 else { return 0 }
        if position <= Double(starts[0]) { return 0 }
        if position >= Double(starts[starts.count - 1]) { return Double(starts.count - 1) }
        var low = 0
        var high = starts.count - 1
        while low + 1 < high {
            let middle = (low + high) / 2
            if Double(starts[middle]) <= position { low = middle } else { high = middle }
        }
        let length = starts[low + 1] - starts[low]
        return Double(low) + (length > 0 ? (position - Double(starts[low])) / Double(length) : 0)
    }
}

/// Draw glyphs directly into the overlay's context. Capturing a UITextView's
/// layers captures cached raster tiles, which can be low-resolution or stale
/// offscreen, which is what used to make the script flicker and drop out.
@MainActor
private final class TeleprompterOverlayRenderer {
    let backgroundColor: UIColor
    let logicalSize: CGSize
    /// How far the script sits in from each side of the window.
    private let margin: CGFloat
    /// The narrowest margin, which the reader's narrowest maps to.
    private static let minimumMargin: CGFloat = 12
    /// The fade is rasterized at the resolution the page was drawn at when it
    /// was a video, which is comfortably above any size the overlay is shown at.
    private let rasterWidth: CGFloat = 1280
    private let edgeFade: UIImage
    private let textStorage: NSTextStorage
    private let layoutManager = NSLayoutManager()
    private let textContainer: NSTextContainer
    private var lineStarts: [Int] = []
    private var lineOffsets: [CGFloat] = []
    var lineCount: Int { lineStarts.count }
    /// The script as set, which positions in it count characters of.
    var string: String { textStorage.string }
    /// Where each `[anchor]` points, in characters of the script.
    let anchorPositions: [Int]
    private let timerDuration: Int
    private let timerStyle: TimerStyle
    private let timerFont: UIFont
    /// The timer is drawn above the script. Turned off, the script has the
    /// whole window, and only a countdown is drawn, over its top fade.
    private let showsTimer: Bool
    private let palette: ThemePalette
    /// The in-app timer is 16 pt over 28 pt text by default. The overlay keeps
    /// that proportion to its own text size, so the timer never outgrows it.
    private static let timerToTextRatio: CGFloat = 16.0 / 28.0

    /// - Parameter marginShare: How far the reader's margin is set in past its
    ///   narrowest, as a share of the reader's width. The script here is set in
    ///   as far again past this window's narrowest, and like the reader's, keeps
    ///   at least 40% of the width.
    init(text: String, settings: TeleprompterSettings, marginShare: CGFloat, timerDuration: Int, palette: ThemePalette) {
        self.timerDuration = timerDuration
        timerStyle = settings.timerStyle
        showsTimer = settings.showsTimer
        // The same face as the in-app timer: SF Mono, bold.
        timerFont = UIFont.monospacedSystemFont(
            ofSize: CGFloat(settings.pipFontSize) * Self.timerToTextRatio, weight: .bold
        )
        self.palette = palette
        backgroundColor = palette.background.uiColor
        logicalSize = CGSize(width: 320, height: 320 / settings.overlayAspectRatio.ratio)
        margin = min(Self.minimumMargin + max(marginShare, 0) * logicalSize.width, logicalSize.width * 0.3)
        let textWidth = logicalSize.width - 2 * margin
        // The fade never changes during playback. Rasterize it once at video
        // resolution instead of evaluating two gradients on every frame.
        let fadeFormat = UIGraphicsImageRendererFormat()
        fadeFormat.scale = rasterWidth / logicalSize.width
        fadeFormat.opaque = false
        fadeFormat.preferredRange = .standard
        let colors = [backgroundColor.cgColor, backgroundColor.withAlphaComponent(0).cgColor] as CFArray
        edgeFade = UIGraphicsImageRenderer(size: CGSize(width: textWidth, height: Self.edgeFadeHeight), format: fadeFormat).image { context in
            if let fade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(fade, start: .zero, end: CGPoint(x: 0, y: Self.edgeFadeHeight), options: [])
            }
        }
        // An image fits the space under the timer, as `draw` lays it out.
        let viewportHeight = logicalSize.height - Self.viewportTop(timerFont: timerFont, showsTimer: showsTimer) - 8
        let script = TeleprompterTextLayout.attributedString(
            text: text, fontSize: CGFloat(settings.pipFontSize), font: settings.theme.font, palette: palette,
            alignment: settings.textAlignment, maxImageHeight: floor(viewportHeight * 0.8)
        )
        textStorage = NSTextStorage(attributedString: script)
        anchorPositions = TeleprompterTextLayout.anchorPositions(in: script)
        textContainer = NSTextContainer(size: CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: textContainer)
        let glyphs = layoutManager.glyphRange(for: textContainer)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { [self] rect, _, _, range, _ in
            let start = layoutManager.characterIndexForGlyph(at: range.location)
            for line in TeleprompterTextLayout.readingLines(in: rect, startingAt: start, of: textStorage) {
                lineStarts.append(line.start)
                lineOffsets.append(line.offset)
            }
        }
    }

    func linePosition(forCharacter position: Double) -> Double {
        TeleprompterTextLayout.linePosition(forCharacter: position, starts: lineStarts)
    }

    func characterPosition(forLine position: Double) -> Double {
        TeleprompterTextLayout.characterPosition(forLine: position, starts: lineStarts)
    }

    /// How tall the fade is at each end of the script.
    private static let edgeFadeHeight: CGFloat = 18

    /// Where the script starts: under the timer, or near the top without it.
    private static func viewportTop(timerFont: UIFont, showsTimer: Bool) -> CGFloat {
        showsTimer ? 6 + ceil(timerFont.lineHeight) + 6 : 8
    }

    /// Draw the script with `linePosition` (fractional, in this layout's lines)
    /// on the reading line, into a context already scaled to `logicalSize`.
    /// The reading line is a little above the middle, or with `readsFromTop`,
    /// at the top, just clear of the fade.
    func draw(in context: CGContext, linePosition: Double, state: TeleprompterPlaybackState,
              readsFromTop: Bool, isMirrored: Bool, isFlippedVertically: Bool) {
        context.setFillColor(backgroundColor.cgColor)
        context.fill(CGRect(origin: .zero, size: logicalSize))
        let remaining = timerDuration > 0 ? timerDuration - Int(state.elapsedTime) : Int(state.elapsedTime)
        let time = TeleprompterParser.formatTime(state.isCountingDown ? state.countdownValue : remaining)
        let stage = state.isCountingDown ? .countdown : timerStyle.stage(remaining: remaining, duration: timerDuration)
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let timerRect = CGRect(x: 12, y: 6, width: 296, height: ceil(timerFont.lineHeight))
        let timerAttributes: [NSAttributedString.Key: Any] = [
            .font: timerFont,
            .foregroundColor: palette.color(of: stage).uiColor,
            .paragraphStyle: style
        ]
        if showsTimer {
            (time as NSString).draw(in: timerRect, withAttributes: timerAttributes)
        }

        let viewportTop = Self.viewportTop(timerFont: timerFont, showsTimer: showsTimer)
        let viewport = CGRect(x: margin, y: viewportTop, width: logicalSize.width - 2 * margin,
                              height: logicalSize.height - viewportTop - 8)
        let readingY = readsFromTop ? Self.edgeFadeHeight : viewport.height * 0.45
        let position = min(max(linePosition, 0), Double(max(lineOffsets.count - 1, 0)))
        let line = min(Int(position), max(lineOffsets.count - 1, 0))
        var offset: CGFloat = 0
        if !lineOffsets.isEmpty {
            offset = lineOffsets[line]
            if line + 1 < lineOffsets.count {
                offset += CGFloat(position - Double(line)) * (lineOffsets[line + 1] - lineOffsets[line])
            }
        }
        context.saveGState()
        context.clip(to: viewport)
        context.translateBy(x: viewport.minX, y: viewport.minY)
        if isMirrored {
            context.translateBy(x: viewport.width, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        // Flipped about the viewport, as the in-app script is about its view, so
        // the reading line lands where the glass reflects it back into place.
        if isFlippedVertically {
            context.translateBy(x: 0, y: viewport.height)
            context.scaleBy(x: 1, y: -1)
        }
        context.translateBy(x: 0, y: readingY - offset)
        let visibleRect = CGRect(x: 0, y: offset - readingY, width: viewport.width, height: viewport.height)
        let glyphs = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        layoutManager.drawBackground(forGlyphRange: glyphs, at: .zero)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: .zero)
        context.restoreGState()

        edgeFade.draw(in: CGRect(x: viewport.minX, y: viewport.minY, width: viewport.width, height: Self.edgeFadeHeight))
        context.saveGState()
        context.translateBy(x: viewport.minX, y: viewport.maxY)
        context.scaleBy(x: 1, y: -1)
        edgeFade.draw(in: CGRect(x: 0, y: 0, width: viewport.width, height: Self.edgeFadeHeight))
        context.restoreGState()

        // There's no Play button in here to count down on, so the countdown
        // shows even with the timer turned off.
        if !showsTimer && state.isCountingDown {
            (time as NSString).draw(in: timerRect, withAttributes: timerAttributes)
        }
    }
}

/// Which edge of the phone is up, from gravity. The app keeps running behind
/// the floating window, but UIKit stops turning it once it's in the
/// background, so this reads the accelerometer rather than the interface.
@MainActor
private final class DeviceHoldMonitor {
    /// Counterclockwise quarter turns from upright: 1 is the top pointing
    /// left, 2 upside down, 3 the top pointing right.
    private(set) var quarterTurns = 0
    /// The last sideways hold, 1 or 3, for a page kept sideways while the
    /// phone is upright. Top pointing left until the phone is first turned.
    private(set) var sidewaysQuarterTurns = 1
    var onChange: (() -> Void)?
    private let motion = CMMotionManager()
    private var gravity: (x: Double, y: Double)?
    private var hasHold = false
    private var candidate = 0
    private var candidateSince: TimeInterval = 0
    /// A new hold counts once it has lasted this long, so passing through
    /// one on the way to another, or a wobble, doesn't turn the page.
    private static let settleTime: TimeInterval = 0.5

    func start() {
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        gravity = nil
        hasHold = false
        motion.accelerometerUpdateInterval = 0.1
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated { self?.ingest(data) }
        }
    }

    func stop() {
        motion.stopAccelerometerUpdates()
    }

    private func ingest(_ data: CMAccelerometerData) {
        let reading = data.acceleration
        var smoothed = gravity ?? (x: reading.x, y: reading.y)
        smoothed.x += (reading.x - smoothed.x) * 0.3
        smoothed.y += (reading.y - smoothed.y) * 0.3
        gravity = smoothed
        let (x, y) = smoothed
        // Lying near flat, or tilted between two edges, keeps the hold it had.
        guard hypot(x, y) > 0.45 else { return }
        let turns: Int
        if abs(y) > abs(x) * 1.5 {
            turns = y < 0 ? 0 : 2
        } else if abs(x) > abs(y) * 1.5 {
            turns = x < 0 ? 1 : 3
        } else {
            return
        }
        if !hasHold {
            // The first clear reading is how the phone is already held.
            hasHold = true
            candidate = turns
            commit(turns)
            return
        }
        guard turns != quarterTurns else {
            candidate = turns
            return
        }
        if turns != candidate {
            candidate = turns
            candidateSince = data.timestamp
        } else if data.timestamp - candidateSince >= Self.settleTime {
            commit(turns)
        }
    }

    private func commit(_ turns: Int) {
        guard turns != quarterTurns else { return }
        quarterTurns = turns
        if turns % 2 == 1 { sidewaysQuarterTurns = turns }
        onChange?()
    }
}
