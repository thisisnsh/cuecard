import SwiftUI
import UIKit
import FirebaseAnalytics
import FirebaseCrashlytics

struct TeleprompterView: View {
    let content: TeleprompterContent

    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) private var deviceColorScheme
    private var colorScheme: ColorScheme { showingCamera ? .dark : deviceColorScheme }
    @StateObject private var pipManager = TeleprompterPiPManager.shared
    /// Listens for Follow Me AI, which moves the script with the reader's words.
    @StateObject private var voice = VoiceFollower()
    /// Follow Me AI is on for this read. Off every time the teleprompter
    /// opens: it's turned on with its button above Play.
    @State private var followsVoice = false
    /// Records sound alone, from the microphone button at the top.
    @StateObject private var audio = AudioRecorder()
    /// The microphone's controls are up. The camera and it are never on together.
    @State private var showingMic = false
    /// Follow Me AI is turned on in Settings, under AI Features.
    @AppStorage(AppleIntelligenceSetting.followVoiceKey) private var isFollowVoiceEnabled = true

    private var isPlaying: Bool { pipManager.playback.isPlaying }
    private var elapsedTime: Double { pipManager.playback.elapsedTime }
    private var scriptTime: Double { pipManager.playback.scriptTime }
    private var isCountingDown: Bool { pipManager.playback.isCountingDown }
    private var countdownValue: Int { pipManager.playback.countdownValue }
    private var isMirrored: Bool { settings.mirrorsText }
    private var isFlippedVertically: Bool { settings.flipsTextVertically }
    /// During the countdown the play button shows the seconds left, in the cue
    /// color, and switches to the pause icon once playback starts. It still
    /// pauses while showing a number.
    private var showsCountdownNumber: Bool { isCountingDown }
    @State private var referenceLineStarts: [Int] = []
    @State private var hasConfiguredSession = false
    @State private var showControls = true
    /// The camera is on, filling the screen under the script: touches on the
    /// script focus and zoom it, and the controls stay up.
    @State private var showingCamera = false
    /// The camera is recording, paused or not: the header's buttons step
    /// aside and the timer takes the middle until it stops.
    @State private var cameraRecording = false
    @State private var cameraLink = CameraLink()
    /// The teleprompter's Settings are open, half height over the script.
    @State private var showingSettings = false
    @State private var controlsTimer: Timer?
    /// Where the reading guide is while it's being dragged. The script only
    /// lines up with it once it's let go.
    @State private var draggedReadingLine: CGFloat?
    @State private var readingLineAtDragStart: CGFloat?
    /// Where the margin line is while it's being dragged. The script only
    /// rewraps to it once it's let go.
    @State private var draggedMargin: CGFloat?
    @State private var marginAtDragStart: CGFloat?
    @Environment(\.scenePhase) private var scenePhase

    /// Settings are read live, so a size or speed changed mid-run shows at once.
    private var settings: TeleprompterSettings { settingsService.settings }

    // Timer properties
    private var timerDuration: Int { settings.timerDurationSeconds }
    private var remainingTime: Int {
        max(timerDuration - Int(elapsedTime), timerDuration > 0 ? Int(elapsedTime) - timerDuration : 0)
    }
    private var isOvertime: Bool {
        timerDuration > 0 && Int(elapsedTime) > timerDuration
    }

    private var timerColor: Color {
        if isCountingDown {
            return settings.timerStyle.countdownColor.color(for: colorScheme)
        }
        return settings.timerStyle
            .tint(remaining: timerDuration - Int(elapsedTime), duration: timerDuration)
            .color(for: colorScheme)
    }

    private var timeDisplay: String {
        // Show countdown if counting down (in mm:ss format)
        if isCountingDown {
            return " \(TeleprompterParser.formatTime(countdownValue)) "
        }
        if timerDuration > 0 {
            let remaining = timerDuration - Int(elapsedTime)
            return " \(TeleprompterParser.formatTime(remaining)) "
        }
        return " \(TeleprompterParser.formatTime(Int(elapsedTime))) "
    }

    /// How far the script fades into the background at each end, as in the
    /// editor. The top fade starts `topFadeOverlap` up under the header, so
    /// only `CueTextEditor.edgeFade` of it shows. The reading line sits clear
    /// of both.
    private static let topFadeOverlap: CGFloat = 22
    private static let topFade: CGFloat = CueTextEditor.edgeFade
    private static let bottomFade: CGFloat = 72

    /// Where the reading line sits, as a fraction of the height, with the guide
    /// turned off. Just above centre: high enough to leave the next few lines in
    /// view, low enough to read as the middle of the screen rather than the top.
    private static let unguidedReadingLine: CGFloat = 0.45

    /// How tall one line of the script is, so the guide can point at the middle
    /// of the line on the reading line rather than its top.
    private var lineHeight: CGFloat { UIFont.script(ofSize: CGFloat(settings.fontSize)).lineHeight }

    /// How far down the view the top of the line being read sits: wherever the
    /// reader has dragged the reading guide, or the default spot without it.
    ///
    /// It doubles as the script's top inset, so the first line starts on the
    /// reading line and a line's scroll target is its own position in the text.
    private func readingLine(in height: CGFloat) -> CGFloat {
        guard settings.showsReadingGuide else {
            return height * Self.unguidedReadingLine
        }
        return clampedReadingLine(height * CGFloat(settings.readingGuidePosition), in: height)
    }

    /// Keeps the line on the reading guide clear of the fades at both ends.
    private func clampedReadingLine(_ line: CGFloat, in height: CGFloat) -> CGFloat {
        let highest = Self.topFade
        let lowest = max(highest, height - Self.bottomFade - lineHeight)
        return min(max(line, highest), lowest)
    }

    /// How far the script sits in from each side: the reader's margin, held
    /// so the lines keep at least 40% of the width.
    private func scriptMargin(in width: CGFloat) -> CGFloat {
        clampedMargin(CGFloat(settings.scriptMargin), in: width)
    }

    /// How far the margin is set in past its narrowest, as a share of the
    /// width, which is how the floating window sizes its own.
    private func scriptMarginShare(in width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        return (scriptMargin(in: width) - CGFloat(TeleprompterSettings.scriptMarginRange.lowerBound)) / width
    }

    private func clampedMargin(_ margin: CGFloat, in width: CGFloat) -> CGFloat {
        let range = TeleprompterSettings.scriptMarginRange
        let lowest = CGFloat(range.lowerBound)
        let highest = max(lowest, min(CGFloat(range.upperBound), width * 0.3))
        return min(max(margin, lowest), highest)
    }

    /// The margin line is for setting up a read: it steps aside while the
    /// script moves, Follow Me AI is on, or the camera is recording.
    private var hidesMarginLine: Bool {
        isPlaying || isCountingDown || followsVoice || cameraRecording
    }

    var body: some View {
        CameraRecordingView(isPresented: $showingCamera, scriptID: settingsService.teleprompterScriptID,
                            showingSettings: $showingSettings, settingsPage: .reader(.teleprompter),
                            settingsColorScheme: deviceColorScheme,
                            link: cameraLink, isRecording: $cameraRecording, onControl: followCamera) {
            GeometryReader { geometry in
                ZStack {
                    // Background - matches device theme
                    AppColors.background(for: colorScheme)
                        .ignoresSafeArea()

                    // Under the script, so the lines stay in view over it.
                    CameraBackground()

                    // The script scrolls at the reader's own pace: so many rendered
                    // lines a minute, counted from the time on the clock.
                    WithFullScreenCamera { camera in
                        AttributedTextView(
                            content: content,
                            cueColor: settings.cueColor,
                            fontSize: CGFloat(settings.fontSize),
                            alignment: settings.textAlignment,
                            linePosition: scriptTime * Double(settings.linesPerMinute) / 60.0,
                            colorScheme: colorScheme,
                            seesThrough: showingCamera,
                            camera: camera,
                            topPadding: readingLine(in: geometry.size.height),
                            bottomPadding: geometry.size.height - readingLine(in: geometry.size.height),
                            horizontalPadding: scriptMargin(in: geometry.size.width),
                            snapToken: pipManager.playback.snapToken,
                            restorationRequest: pipManager.restorationRequest,
                            onRestorationReady: { request in
                                pipManager.completeRestoration(request)
                            },
                            onLayoutChange: { starts in
                                referenceLineStarts = starts
                                pipManager.updateReferenceLayout(starts)
                            },
                            onHandOff: { line in
                                handOff(toLine: line)
                            },
                            onTap: toggleControls
                        )
                        .scaleEffect(x: isMirrored ? -1 : 1, y: isFlippedVertically ? -1 : 1)
                        // Lines arrive and leave through a fade rather than being cut
                        // off flat against the header and the controls. A mask,
                        // not a painted fade, so the camera behind stays clear.
                        .scriptEdgeMask(top: Self.topFadeOverlap + Self.topFade, bottom: Self.bottomFade,
                                        topOverlap: Self.topFadeOverlap)
                    }

                    // Under the reading guide, so where their touch areas
                    // meet at the top, the guide wins. Not flipped with the
                    // script: the margins are the same on both sides, so it
                    // stays at the top left, where a drag right always widens them.
                    marginLine(in: geometry.size)
                        .fadedOut(hidesMarginLine)
                        // The floating window sets its script in to match.
                        .onChange(of: scriptMarginShare(in: geometry.size.width), initial: true) { _, share in
                            pipManager.updateMargin(share: share)
                        }

                    if settings.showsReadingGuide {
                        readingGuide(in: geometry.size)
                            // Flipped with the script, so it stays beside the same line.
                            .scaleEffect(x: isMirrored ? -1 : 1, y: isFlippedVertically ? -1 : 1)
                    }

                    // Controls overlay. Always laid out and faded rather than
                    // added and removed, so the glass fades with the icons
                    // instead of popping in.
                    VStack {
                        Spacer()

                        VStack(spacing: 0) {
                            if isFollowVoiceEnabled {
                                followVoiceButton
                                    .padding(.horizontal, 20)
                                    // Clear of the play button's glow.
                                    .padding(.bottom, 16)
                            }

                            playbackControls
                                .padding(.horizontal, 20)
                                .padding(.bottom, 20)
                        }
                        // The camera's notes and recording time sit above.
                        .cameraFooter()
                    }
                    // Up the whole time the camera fills the screen: a tap
                    // there focuses it instead.
                    .fadedOut(!showControls && !showingCamera)

                    // The microphone's controls stay up while they're open,
                    // just below the header.
                    if showingMic {
                        AudioRecorderBar(recorder: audio, scriptID: settingsService.teleprompterScriptID,
                                         mode: .teleprompter, settingsColorScheme: deviceColorScheme)
                            .padding(.horizontal, 20)
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .transition(.opacity)
                    }
                }
                .onAppear {
                    setupPiP()
                    // A video recorded from now until the teleprompter closes
                    // is a take of this script.
                    TakeStore.shared.begin(scriptID: settingsService.teleprompterScriptID)
                    // A read is a stretch of looking without touching, which is
                    // exactly what the idle timer takes for absence. Hold the
                    // screen for as long as the prompter is up.
                    UIApplication.shared.isIdleTimerDisabled = true
                    Analytics.logEvent("teleprompter_started", parameters: [
                        "word_count": content.words.count,
                        "timer_duration": timerDuration
                    ])
                }
            }
            .cameraArea()
            // A row of its own rather than a navigation bar, which would keep
            // taps from reaching the reader.
            .safeAreaInset(edge: .top, spacing: 0) { header }
        }
        .environment(\.colorScheme, colorScheme)
        .onChange(of: showingCamera) { _, presented in
            pipManager.setCameraPresented(presented)
            showControls = true
            stopControlsTimer()
        }
        .persistentSystemOverlays(.hidden)
        .onChange(of: showingMic) { _, showing in
            if showing {
                Task {
                    await audio.prepare(scriptID: settingsService.teleprompterScriptID,
                                        title: settingsService.currentNote?.title ?? String(localized: "New Script"))
                }
            } else {
                audio.close()
            }
        }
        .onDisappear {
            voice.stop()
            audio.close()
            stopControlsTimer()
            TakeStore.shared.end()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .background && !showingCamera && !pipManager.isPiPActive && pipManager.isPiPPossible {
                // Auto-start PiP when app goes to background (like YouTube)
                startPiP(minimizeApp: false)
            } else if newPhase == .active {
                // Catch an appearance change made while the app was away.
                pipManager.update(settings: settings, colorScheme: colorScheme)
                pipManager.refreshPresentation()
            }
        }
        .onChange(of: settingsService.settings) { _, newSettings in
            pipManager.update(settings: newSettings, colorScheme: colorScheme)
        }
        .onChange(of: colorScheme) { _, newScheme in
            // Going to the background, the system snapshots the app in the other
            // appearance as well, and the environment flips there and back. The
            // floating window keeps the appearance the reader last saw on screen.
            guard scenePhase == .active else { return }
            pipManager.update(settings: settings, colorScheme: newScheme)
        }
        .onChange(of: isPlaying) { _, playing in
            if playing { resetControlsTimer() } else { stopControlsTimer() }
        }
        .onChange(of: followsVoice) { _, follows in
            if follows {
                startFollowingVoice()
            } else {
                stopFollowingVoice()
            }
        }
    }

    // MARK: - Header

    /// Close and the timer on the left, the reading buttons on the right. The
    /// buttons fade like the ones below, in place. The timer stays up, and
    /// moves to the middle of the row while they're gone. A tap anywhere else
    /// on the row does what a tap on the script does.
    private var header: some View {
        let buttonsHidden = (!showControls && !showingCamera) || cameraRecording
        return HStack(spacing: 8) {
            headerButton("xmark") {
                AnalyticsEvents.logButtonClick("teleprompter_close", screen: "teleprompter")
                stopAndDismiss()
            }
            .accessibilityLabel("Close")
            .fadedOut(buttonsHidden)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                // The microphone and the camera share one surface; Settings
                // has its own. While audio records, neither can be switched:
                // Stop is on the recorder's own bar.
                HStack(spacing: 0) {
                    headerIcon(showingMic ? "mic.fill" : "mic",
                               tint: audio.isRecording ? AppColors.red(for: colorScheme) : nil) {
                        AnalyticsEvents.logButtonClick(showingMic ? "teleprompter_audio_close" : "teleprompter_audio",
                                                       screen: "teleprompter")
                        stopControlsTimer()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if !showingMic { showingCamera = false }
                            showingMic.toggle()
                        }
                    }
                    .disabled(audio.isRecording)
                    .accessibilityLabel(showingMic ? "Close Audio Recorder" : "Record Audio")

                    headerIcon(showingCamera ? "camera.fill" : "camera") {
                        AnalyticsEvents.logButtonClick("teleprompter_camera", screen: "teleprompter")
                        stopControlsTimer()
                        if !showingCamera { showingMic = false }
                        showingCamera.toggle()
                    }
                    .disabled(audio.isRecording)
                    .accessibilityLabel(showingCamera ? "Close Camera" : "Record Video")
                }
                .readerControlSurface(in: Capsule(), camera: showingCamera)

                headerButton("gearshape") {
                    AnalyticsEvents.logButtonClick("teleprompter_settings", screen: "teleprompter")
                    openSettings()
                }
                .accessibilityLabel("Settings")
            }
            .fadedOut(buttonsHidden)
        }
        .overlay {
            // Over the row rather than in it, so it can slide from beside
            // Close to the middle. Play shows the countdown too, so with the
            // timer turned off nothing goes missing.
            if settings.showsTimer {
                Text(timeDisplay)
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundStyle(timerColor)
                    .lineLimit(1)
                    .fixedSize()
                    // Match the quiet surface of the buttons beside it.
                    .padding(.horizontal, showingCamera ? 6 : 0)
                    .frame(height: showingCamera ? Self.headerButtonSize : nil)
                    .background {
                        if showingCamera { Color.clear.cameraControlSurface(in: Capsule()) }
                    }
                    .padding(.leading, buttonsHidden ? 0 : Self.headerButtonSize + 8)
                    .frame(maxWidth: .infinity, alignment: buttonsHidden ? .center : .leading)
                    .animation(controlsFade, value: buttonsHidden)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        // Past the row, so a tap on the status bar's strip counts too. Clear
        // over the full-screen camera, which runs up under it.
        .background {
            AppColors.background(for: colorScheme)
                .opacity(showingCamera ? 0 : 1)
                .ignoresSafeArea(edges: .top)
                .animation(.easeInOut(duration: 0.2), value: showingCamera)
        }
        .onTapGesture(perform: toggleControls)
    }

    private func headerButton(_ systemImage: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        headerIcon(systemImage, tint: tint, action: action)
            .readerControlSurface(in: Circle(), camera: showingCamera)
    }

    /// A header button with no surface of its own, for a group that shares one.
    private func headerIcon(_ systemImage: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint ?? AppColors.textPrimary(for: colorScheme))
                .frame(width: Self.headerButtonSize, height: Self.headerButtonSize)
                .contentShape(Rectangle())
        }
    }

    private static let headerButtonSize: CGFloat = 44

    private func toggleControls() {
        guard !showingCamera else { return }
        withAnimation(controlsFade) {
            showControls.toggle()
        }
        resetControlsTimer()
    }

    // MARK: - Footer

    /// The anchors out at the edges, when the script has any, and the
    /// floating window, Play and restart together in the middle.
    private var playbackControls: some View {
        HStack(spacing: 0) {
            anchorButton(forward: false)
                .hiddenUnless(content.hasAnchors)

            Spacer(minLength: 8)

            HStack(spacing: 16) {
                Button {
                    AnalyticsEvents.logButtonClick(pipManager.isPiPActive ? "pip_exit" : "pip_enter", screen: "teleprompter")
                    togglePiP()
                } label: {
                    Image(systemName: pipManager.isPiPActive ? "pip.exit" : "pip.enter")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .readerControlSurface(in: Circle(), camera: showingCamera)
                }
                .accessibilityLabel(pipManager.isPiPActive ? "Close Overlay" : "Start Overlay")
                .hiddenUnless(pipManager.isPiPPossible && !showingCamera)

                if followsVoice { voicePlayButton } else { playButton }

                Button {
                    AnalyticsEvents.logButtonClick("restart", screen: "teleprompter")
                    restart()
                    resetControlsTimer()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .readerControlSurface(in: Circle(), camera: showingCamera)
                }
                .accessibilityLabel("Restart")
            }

            Spacer(minLength: 8)

            anchorButton(forward: true)
                .hiddenUnless(content.hasAnchors)
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Play

    private var playButton: some View {
        Button(action: {
            AnalyticsEvents.logButtonClick((isPlaying || isCountingDown) ? "pause" : "play", screen: "teleprompter")
            togglePlayPause()
        }) {
            ZStack {
                if showsCountdownNumber {
                    Text("\(countdownValue)")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .transition(.opacity)
                } else {
                    Image(systemName: (isPlaying || isCountingDown) ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .transition(.opacity)
                }
            }
            .foregroundStyle(colorScheme == .dark ? .black : .white)
            .frame(width: 64, height: 64)
            .background(
                Circle()
                    .fill(showsCountdownNumber
                          ? settings.timerStyle.countdownColor.color(for: colorScheme)
                          : (showingCamera ? .white : AppColors.green(for: colorScheme)))
            )
            .readerControlSurface(in: Circle(), camera: showingCamera, filled: true)
            .animation(.easeInOut(duration: 0.12), value: showsCountdownNumber)
        }
        .accessibilityLabel(isCountingDown
                            ? "Pause, starting in \(countdownValue)"
                            : (isPlaying ? "Pause" : "Play"))
    }

    // MARK: - Follow Me AI

    /// Play and Pause while following the reader's voice, glowing to say so.
    /// They start and stop listening: the script only moves as words are said.
    private var voicePlayButton: some View {
        Button(action: {
            AnalyticsEvents.logButtonClick(voice.isListening ? "teleprompter_follow_voice_stop" : "teleprompter_follow_voice_listen",
                                           screen: "teleprompter")
            if voice.isListening {
                voice.stop()
                pipManager.pause()
            } else {
                listen()
            }
            resetControlsTimer()
        }) {
            Image(systemName: voice.isListening ? "pause.fill" : "play.fill")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppColors.purple(for: colorScheme))
                .frame(width: 64, height: 64)
                .readerControlSurface(in: Circle(), camera: showingCamera)
                .aiGlow()
                .contentShape(Circle())
        }
        .accessibilityLabel(voice.isListening ? "Pause" : "Play")
    }

    /// Follow Me AI's switch, centered over the play button: its name while
    /// it's off, and what it's doing, or why it can't, while it's on.
    private var followVoiceButton: some View {
        FollowVoiceButton(voice: voice, isOn: $followsVoice, isWaiting: !pipManager.playback.hasStarted,
                          screen: "teleprompter")
            .padding(.horizontal, 24)
    }

    /// Hand the script's movement to the reader's voice, and start listening.
    private func startFollowingVoice() {
        pipManager.pause()
        pipManager.setFollowsVoice(true)
        voice.readingCharacter = { pipManager.readingCharacter }
        voice.onProgress = { character in
            // The first words said start the clock, without a countdown:
            // the reader has already begun.
            if !pipManager.playback.isPlaying { pipManager.play(countsDown: false) }
            pipManager.follow(toCharacter: character)
        }
        listen()
    }

    private func listen() {
        let text = pipManager.readingText ?? content.fullText
        Task {
            await voice.start(text: text)
            // Picking up again after a stop carries the clock on at once.
            if voice.isListening, pipManager.playback.hasStarted, !isPlaying {
                pipManager.play(countsDown: false)
            }
        }
    }

    /// Back to scrolling at the set speed, paused.
    private func stopFollowingVoice() {
        voice.stop()
        pipManager.pause()
        pipManager.setFollowsVoice(false)
    }

    /// After a session long enough to judge, ask how it went.
    private func finishFollowingVoice() {
        guard followsVoice else { return }
        voice.stop()
        let metrics = voice.metrics
        Analytics.logEvent("follow_voice_session", parameters: VoiceFeedback.parameters(for: metrics))
        if metrics.listenedSeconds >= VoiceFeedback.minimumSeconds {
            VoiceFeedback.shared.pending = metrics
        }
    }

    // MARK: - Reading Guide

    /// Stays up while the buttons fade: it's there to read by.
    private func readingGuide(in size: CGSize) -> some View {
        let height = size.height
        let line = draggedReadingLine ?? readingLine(in: height)
        return ReadingGuide(
            y: line + lineHeight / 2,
            margin: draggedMargin ?? scriptMargin(in: size.width),
            colorScheme: colorScheme,
            onDrag: { translation in
                let start = readingLineAtDragStart ?? line
                readingLineAtDragStart = start
                // Upside down, a drag down the screen moves the guide up the script.
                let moved = isFlippedVertically ? -translation : translation
                draggedReadingLine = clampedReadingLine(start + moved, in: height)
            },
            onDragEnd: {
                if let draggedReadingLine, height > 0 {
                    settingsService.settings.readingGuidePosition = Double(draggedReadingLine / height)
                }
                draggedReadingLine = nil
                readingLineAtDragStart = nil
            },
            onStep: { lines in
                let lines = isFlippedVertically ? -lines : lines
                let moved = clampedReadingLine(line + lineHeight * CGFloat(lines), in: height)
                if height > 0 { settingsService.settings.readingGuidePosition = Double(moved / height) }
            }
        )
    }

    // MARK: - Margin Line

    private func marginLine(in size: CGSize) -> some View {
        let width = size.width
        let margin = draggedMargin ?? scriptMargin(in: width)
        return MarginLine(
            x: margin,
            bottom: size.height - Self.bottomFade,
            handleHeight: Self.topFade,
            colorScheme: colorScheme,
            onDrag: { translation in
                let start = marginAtDragStart ?? margin
                marginAtDragStart = start
                draggedMargin = clampedMargin(start + translation, in: width)
            },
            onDragEnd: {
                if let draggedMargin {
                    settingsService.settings.scriptMargin = Double(draggedMargin)
                }
                draggedMargin = nil
                marginAtDragStart = nil
            },
            onStep: { points in
                settingsService.settings.scriptMargin = Double(clampedMargin(margin + points, in: width))
            }
        )
    }

    /// Jumps to the next `[anchor]` in the script, or back to the one before.
    /// The top and the end of the script count as anchors. Faded while
    /// there's none that way.
    private func anchorButton(forward: Bool) -> some View {
        let isEnabled = forward ? pipManager.canJumpToNextAnchor : pipManager.canJumpToPreviousAnchor
        return Button(action: {
            AnalyticsEvents.logButtonClick(forward ? "next_anchor" : "previous_anchor", screen: "teleprompter")
            pipManager.jumpToAnchor(forward: forward)
            resetControlsTimer()
        }) {
            Image(systemName: forward ? "forward.end" : "backward.end")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .frame(width: 44, height: 44)
                .readerControlSurface(in: Circle(), camera: showingCamera)
        }
        .opacity(isEnabled ? 1 : 0.4)
        .disabled(!isEnabled)
        .accessibilityLabel(forward ? "Next Anchor" : "Previous Anchor")
    }

    // MARK: - Shared Playback Session

    private func setupPiP() {
        guard !hasConfiguredSession else { return }
        hasConfiguredSession = true
        pipManager.configure(
            text: content.fullText,
            settings: settings,
            timerDuration: timerDuration,
            colorScheme: colorScheme
        )
        pipManager.updateReferenceLayout(referenceLineStarts)
    }

    private func startPiP(minimizeApp: Bool = false) {
        if pipManager.startPiP(minimizeApp: minimizeApp) {
            Analytics.logEvent("teleprompter_pip_started", parameters: nil)
        }
    }

    private func togglePiP() {
        if pipManager.isPiPActive {
            pipManager.stopPiP()
            Analytics.logEvent("teleprompter_pip_stopped", parameters: nil)
        } else {
            startPiP(minimizeApp: true)
        }
    }

    /// - Parameter syncingCamera: Whether the camera's recording follows, when
    ///   that's turned on in Settings. Off when the camera is what asked.
    private func togglePlayPause(syncingCamera: Bool = true) {
        let wasRunning = isPlaying || isCountingDown
        // Animated so the buttons leave the toolbar, and come back, with the same fade.
        withAnimation(controlsFade) { pipManager.togglePlayPause() }
        Analytics.logEvent(wasRunning ? "teleprompter_pause" : "teleprompter_play", parameters: nil)
        if syncingCamera, settings.syncsCamera, showingCamera {
            if wasRunning { cameraLink.pause() } else { cameraLink.record() }
        }
        resetControlsTimer()
    }

    /// Plays when the camera starts or resumes recording, and pauses when it
    /// pauses or stops, if that's turned on in Settings.
    private func followCamera(_ control: CameraLink.Control) {
        guard settings.syncsCamera else { return }
        let shouldRun = control == .record
        if shouldRun != (isPlaying || isCountingDown) {
            togglePlayPause(syncingCamera: false)
        }
    }

    /// Pauses the script, and Follow Me AI's listening, so it stays put while
    /// its settings change. Never mid-take: the buttons are hidden then.
    private func openSettings() {
        if voice.isListening { voice.stop() }
        if isPlaying || isCountingDown {
            withAnimation(controlsFade) { pipManager.pause() }
        }
        stopControlsTimer()
        showingSettings = true
    }

    private func restart() {
        voice.restart()
        withAnimation(controlsFade) { pipManager.restart() }
        Analytics.logEvent("teleprompter_restart", parameters: nil)
    }

    private func handOff(toLine line: Double) {
        pipManager.seek(toLine: line)
    }

    private func stopAndDismiss() {
        finishFollowingVoice()
        pipManager.cleanup()
        TakeStore.shared.end()
        Analytics.logEvent("teleprompter_closed", parameters: ["elapsed_time": Int(elapsedTime)])
        ReviewPromptService.shared.recordCompletedSession()
        dismiss()
    }

    // MARK: - Controls Timer

    private func resetControlsTimer() {
        stopControlsTimer()
        if isPlaying && !showingCamera {
            controlsTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { _ in
                Task { @MainActor in
                    withAnimation(controlsFade) {
                        showControls = false
                    }
                }
            }
        }
    }

    private func stopControlsTimer() {
        controlsTimer?.invalidate()
        controlsTimer = nil
    }
}

/// How the teleprompter's buttons, top and bottom, fade out and back in.
private let controlsFade = Animation.easeInOut(duration: 0.3)

private extension View {
    /// Keep a button's place in the row while it has nothing to do, so the
    /// buttons around it don't move.
    func hiddenUnless(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .disabled(!isShown)
            .accessibilityHidden(!isShown)
    }

    /// Fade controls out and back in, and take them out of reach of taps and
    /// VoiceOver while they're gone.
    func fadedOut(_ isHidden: Bool) -> some View {
        opacity(isHidden ? 0 : 1)
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
            .animation(controlsFade, value: isHidden)
    }
}

/// A pointer in the margin beside the line being read, with a faint rule across
/// the script. Only the pointer takes touches, so the script under the rule
/// still scrolls by hand.
private struct ReadingGuide: View {
    /// Where the pointer's tip sits, from the top of the view.
    let y: CGFloat
    /// How far the script sits in from each side.
    let margin: CGFloat
    let colorScheme: ColorScheme
    /// How far the pointer has been dragged since the drag began.
    let onDrag: (CGFloat) -> Void
    let onDragEnd: () -> Void
    /// Moves the guide by this many lines, for VoiceOver's swipe up and down.
    let onStep: (Int) -> Void

    private static let touchSize: CGFloat = 44

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Across the script's column, a little past its start. Out to
            // the edge with the narrowest margin.
            Rectangle()
                .fill(AppColors.textPrimary(for: colorScheme).opacity(0.15))
                .frame(height: 1)
                .padding(.leading, margin - 4)
                .padding(.trailing, margin - 24)
                .offset(y: y - 0.5)
                .allowsHitTesting(false)

            // In the 24 points just left of the script, with the touch area
            // running off the edge of the screen at the narrowest margin.
            Image(systemName: "arrowtriangle.right.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppColors.green(for: colorScheme))
                .frame(width: Self.touchSize, height: Self.touchSize)
                .contentShape(Rectangle())
                .offset(x: margin - 12 - Self.touchSize / 2, y: y - Self.touchSize / 2)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { onDrag($0.translation.height) }
                        .onEnded { _ in onDragEnd() }
                )
                .accessibilityElement()
                .accessibilityLabel("Reading Guide")
                .accessibilityHint("Swipe up or down to move it.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: onStep(-1)
                    case .decrement: onStep(1)
                    @unknown default: break
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// A faint rule down the left edge of the script, with a pointer at its top
/// in the top fade, like a margin marker on a ruler. Dragging the pointer sets
/// both margins at once. Only the pointer takes touches, so the script beside
/// the rule still scrolls by hand.
private struct MarginLine: View {
    /// Where the rule sits, from the left of the view.
    let x: CGFloat
    /// Where the rule stops, clear of the controls at the bottom.
    let bottom: CGFloat
    /// How tall the strip at the top the pointer sits in is.
    let handleHeight: CGFloat
    let colorScheme: ColorScheme
    /// How far the pointer has been dragged since the drag began.
    let onDrag: (CGFloat) -> Void
    let onDragEnd: () -> Void
    /// Moves the margins by this many points, for VoiceOver's swipe up and down.
    let onStep: (CGFloat) -> Void

    private static let touchWidth: CGFloat = 44
    /// How far one VoiceOver swipe moves the margins.
    private static let step: CGFloat = 8

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(AppColors.textPrimary(for: colorScheme).opacity(0.15))
                .frame(width: 1, height: max(bottom - handleHeight / 2, 0))
                .offset(x: x - 0.5, y: handleHeight / 2)
                .allowsHitTesting(false)

            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppColors.green(for: colorScheme))
                // The touch area runs a little below the strip; where it meets
                // the reading guide's, the guide is on top.
                .frame(width: Self.touchWidth, height: handleHeight + 8, alignment: .top)
                .contentShape(Rectangle())
                .offset(x: x - Self.touchWidth / 2)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { onDrag($0.translation.width) }
                        .onEnded { _ in onDragEnd() }
                )
                .accessibilityElement()
                .accessibilityLabel("Margins")
                .accessibilityValue("\(Int(x.rounded())) points")
                .accessibilityHint("Swipe up or down to change them.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: onStep(Self.step)
                    case .decrement: onStep(-Self.step)
                    @unknown default: break
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Keep PiP's animation surface inside the reader and behind its text. The
/// returning window lands on the positioned reader without covering it with
/// a second, full-screen rendering of the floating window.
final class TeleprompterReaderHostView: UIView {
    let textView = UITextView(usingTextLayoutManager: false)
    var onLayoutChange: (() -> Void)?
    private weak var videoSource: UIView?
    private var seesThrough = false
    private var lastLayoutSize: CGSize = .zero
    private var videoSourceAspectRatio: CGFloat?
    private var isVideoSourceLayoutFrozen = false
    private struct FrozenSourceGeometry {
        weak var window: UIWindow?
        let windowBounds: CGRect
        let frame: CGRect
    }
    private var frozenSourceGeometry: FrozenSourceGeometry?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        textView.frame = bounds
        textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(textView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutVideoSource()
        guard bounds.size != lastLayoutSize else { return }
        lastLayoutSize = bounds.size
        onLayoutChange?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onLayoutChange?() }
    }

    func installVideoSource(_ source: UIView, aspectRatio: CGFloat?) {
        videoSourceAspectRatio = aspectRatio
        if videoSource !== source {
            videoSource?.removeFromSuperview()
            source.removeFromSuperview()
            source.isUserInteractionEnabled = false
            source.alpha = seesThrough ? 0 : 1
            insertSubview(source, belowSubview: textView)
            videoSource = source
        }
        layoutVideoSource()
    }

    /// Hold the source in window coordinates. Freezing only its local frame
    /// still lets header/safe-area layout move it with the reader underneath.
    func setVideoSourceLayoutFrozen(_ frozen: Bool) {
        guard frozen != isVideoSourceLayoutFrozen else { return }
        isVideoSourceLayoutFrozen = frozen
        if frozen, let window, let videoSource {
            frozenSourceGeometry = FrozenSourceGeometry(
                window: window, windowBounds: window.bounds,
                frame: videoSource.convert(videoSource.bounds, to: window)
            )
        } else {
            frozenSourceGeometry = nil
        }
        layoutVideoSource()
    }

    private func layoutVideoSource() {
        if isVideoSourceLayoutFrozen {
            // A real window rotation/resize has a new coordinate system. Don't
            // apply the old rectangle to it; keep the existing local frame.
            if let frozen = frozenSourceGeometry, let window, let videoSource,
               frozen.window === window, frozen.windowBounds == window.bounds {
                let frame = convert(frozen.frame, from: window)
                if videoSource.frame != frame {
                    UIView.performWithoutAnimation {
                        videoSource.frame = frame
                    }
                }
            }
            return
        }
        guard let videoSourceAspectRatio else {
            videoSource?.frame = bounds
            return
        }
        let width = min(bounds.width, bounds.height * videoSourceAspectRatio)
        let height = width / videoSourceAspectRatio
        videoSource?.frame = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                                   width: width, height: height)
    }

    /// Clears the script's background so the camera, drawn behind the reader,
    /// shows between the lines. The overlay's source view clears with it: the
    /// overlay doesn't open while the camera is on.
    func setBackground(_ color: UIColor, seesThrough: Bool) {
        guard seesThrough != self.seesThrough else {
            if !seesThrough { textView.backgroundColor = color }
            return
        }
        self.seesThrough = seesThrough
        // Matches the camera's own fade in and out.
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled || window == nil ? 0 : 0.2) {
            self.textView.backgroundColor = seesThrough ? .clear : color
            self.videoSource?.alpha = seesThrough ? 0 : 1
        }
    }

    func prepareVideoRestoration() -> Bool {
        guard window != nil, videoSource != nil else { return false }
        cancelVideoRestoration()
        return true
    }

    func cancelVideoRestoration() {
        guard let videoSource else { return }
        videoSource.layer.removeAllAnimations()
        // Keep the source opaque and attached for the next automatic PiP start.
        insertSubview(videoSource, belowSubview: textView)
        videoSource.alpha = seesThrough ? 0 : 1
    }
}

/// UITextView wrapper that scrolls the script by rendered line
///
/// The script is one continuous block at one brightness — the position on the
/// screen is what says where the reader is, so nothing is highlighted.
struct AttributedTextView: UIViewRepresentable {
    let content: TeleprompterContent
    let cueColor: CueColor
    let fontSize: CGFloat
    let alignment: TeleprompterTextAlignment
    /// How far into the script the reader is, in rendered lines. Fractional: the
    /// scroll interpolates between lines rather than stepping between them.
    let linePosition: Double
    let colorScheme: ColorScheme
    /// Leaves the background clear for the camera behind it.
    var seesThrough = false
    /// While the camera fills the screen behind the script, a tap focuses
    /// it, touch and hold locks focus, and a pinch zooms, instead of a tap
    /// showing and hiding the controls. Two fingers then pinch rather than
    /// scroll.
    var camera: FullScreenCamera? = nil
    let topPadding: CGFloat
    let bottomPadding: CGFloat
    /// How far the script sits in from each side.
    var horizontalPadding: CGFloat = 24
    /// Changes when the position was set from outside this view's own clock —
    /// coming back from the overlay. The script settles at the new position
    /// instead of easing there.
    let snapToken: Int
    let restorationRequest: UUID?
    let onRestorationReady: (UUID) -> Void
    /// UTF-16 starts of the full-screen lines define scroll speed and let PiP
    /// find the same text despite using a different font and line wrapping.
    let onLayoutChange: ([Int]) -> Void
    /// Reports the line the reader left on the reading line, so playback can carry
    /// on from there.
    let onHandOff: (Double) -> Void
    let onTap: (() -> Void)?
    var attachesPiPSource = true

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap, onHandOff: onHandOff)
    }

    @MainActor
    class Coordinator: NSObject, UITextViewDelegate {
        var updateReader: (() -> Void)?
        private var pendingUpdate: DispatchWorkItem?
        var lastContentId: String?
        var lastFontSize: CGFloat = 0
        var lastAlignment: TeleprompterTextAlignment?
        var lastImageHeight: CGFloat = 0
        var lastCueColor: CueColor?
        var lastColorScheme: ColorScheme = .dark
        /// The scroll offset that puts each rendered line on the reading line.
        var lineOffsets: [CGFloat] = []
        var lastLayoutSize: CGSize = .zero
        var lastHorizontalPadding: CGFloat = -1
        var lastReportedLineStarts: [Int] = []
        var lastTarget: CGFloat = -1
        var lastSnapToken = 0
        var lastRestorationRequest: UUID?
        var restorationCommitPending = false
        /// True from the moment a drag starts until the script comes to rest, so
        /// playback leaves the scroll alone while the reader has hold of it.
        var isUserScrolling = false
        var isScrollSuspended = false
        var onTap: (() -> Void)?
        var onHandOff: ((Double) -> Void)?
        var camera: FullScreenCamera?
        var cameraGestures: [UIGestureRecognizer] = []

        /// The scroll eases toward the target on its own display link rather than
        /// being written straight to the text view. Playback moves the target in
        /// small steps and the easing is invisible; a restart or a drag moves it a
        /// long way and the same easing carries the script there smoothly.
        private static let timeConstant: Double = 0.12
        private weak var textView: UITextView?
        private var displayLink: CADisplayLink?
        private var lastTimestamp: CFTimeInterval = 0

        init(onTap: (() -> Void)?, onHandOff: ((Double) -> Void)?) {
            self.onTap = onTap
            self.onHandOff = onHandOff
        }

        /// UIKit layout and AVKit setup can invalidate SwiftUI's layout graph.
        /// Coalesce updates and run them after its current update/layout pass.
        func scheduleUpdate(after delay: TimeInterval = 0) {
            guard pendingUpdate == nil else { return }
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingUpdate = nil
                self.updateReader?()
            }
            pendingUpdate = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }

        func cancelUpdates() {
            pendingUpdate?.cancel()
            pendingUpdate = nil
            updateReader = nil
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            if let camera {
                camera.focus(at: recognizer.location(in: nil), locks: false)
            } else {
                onTap?()
            }
        }

        @objc func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .began else { return }
            camera?.focus(at: recognizer.location(in: nil), locks: true)
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .changed: camera?.zoom(by: recognizer.scale, ended: false)
            case .ended, .cancelled, .failed: camera?.zoom(by: recognizer.scale, ended: true)
            default: break
            }
        }

        /// Only while the camera fills the screen.
        func setCamera(_ camera: FullScreenCamera?, in textView: UITextView) {
            self.camera = camera
            cameraGestures.forEach { $0.isEnabled = camera != nil }
            textView.panGestureRecognizer.maximumNumberOfTouches = camera == nil ? Int.max : 1
        }

        /// Place the script without easing, for the first layout and after a rebuild.
        func settle(at offset: CGFloat, in textView: UITextView) {
            stopEasing()
            lastTarget = offset
            self.textView = textView
            textView.contentOffset = CGPoint(x: 0, y: offset)
        }

        func ease(to offset: CGFloat, in textView: UITextView) {
            lastTarget = offset
            self.textView = textView

            guard displayLink == nil else { return }
            lastTimestamp = 0
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            displayLink = link
        }

        func stopEasing() {
            displayLink?.invalidate()
            displayLink = nil
        }

        // MARK: Dragging

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isUserScrolling = true
            stopEasing()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            guard !decelerate else { return }
            handOffScroll(scrollView)
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            handOffScroll(scrollView)
        }

        /// Hand the resting position back as a line number and take it as the new
        /// target, so the next update has nothing to correct. Only the script's own
        /// position is handed over — the timer is untouched, so going back for a
        /// line costs nothing on it.
        private func handOffScroll(_ scrollView: UIScrollView) {
            guard isUserScrolling else { return }
            isUserScrolling = false

            let offset = scrollView.contentOffset.y
            lastTarget = offset
            onHandOff?(linePosition(forOffset: offset))
        }

        /// The inverse of the line-to-offset map: which line, fractionally, sits on
        /// the reading line at this scroll offset.
        func linePosition(forOffset offset: CGFloat) -> Double {
            guard lineOffsets.count > 1 else { return 0 }
            guard offset > lineOffsets[0] else { return 0 }
            guard offset < lineOffsets[lineOffsets.count - 1] else { return Double(lineOffsets.count - 1) }

            var low = 0
            var high = lineOffsets.count - 1
            while low + 1 < high {
                let mid = (low + high) / 2
                if lineOffsets[mid] <= offset {
                    low = mid
                } else {
                    high = mid
                }
            }

            let span = lineOffsets[low + 1] - lineOffsets[low]
            guard span > 0 else { return Double(low) }
            return Double(low) + Double((offset - lineOffsets[low]) / span)
        }

        @objc private func step(_ link: CADisplayLink) {
            guard let textView else {
                stopEasing()
                return
            }

            let elapsed = lastTimestamp == 0 ? link.duration : link.timestamp - lastTimestamp
            lastTimestamp = link.timestamp

            let distance = lastTarget - textView.contentOffset.y
            guard abs(distance) > 0.05 else {
                textView.contentOffset = CGPoint(x: 0, y: lastTarget)
                stopEasing()
                return
            }

            let advance = distance * (1 - exp(-elapsed / Self.timeConstant))
            textView.contentOffset = CGPoint(x: 0, y: textView.contentOffset.y + advance)
        }
    }

    private var backgroundColor: UIColor {
        colorScheme == .dark ? AppColors.UIColors.Dark.background : AppColors.UIColors.Light.background
    }

    func makeUIView(context: Context) -> TeleprompterReaderHostView {
        let host = TeleprompterReaderHostView()
        let textView = host.textView
        textView.isEditable = false
        textView.isSelectable = false
        host.setBackground(backgroundColor, seesThrough: seesThrough)
        textView.delegate = context.coordinator
        textView.showsVerticalScrollIndicator = false
        textView.alwaysBounceVertical = true
        // A tap on the status bar would jump the script back to the first line
        // without telling playback, which then pulls it back down.
        textView.scrollsToTop = false
        textView.textContainerInset = UIEdgeInsets(top: topPadding, left: horizontalPadding,
                                                   bottom: bottomPadding, right: horizontalPadding)
        textView.textContainer.lineFragmentPadding = 0
        // The room at each end is in the insets already, and the mask's fades
        // stand in for the system's own edge effects, which would add a much
        // taller fade of their own under the header and above the bottom edge.
        textView.contentInsetAdjustmentBehavior = .never
        if #available(iOS 26.0, *) {
            textView.topEdgeEffect.isHidden = true
            textView.bottomEdgeEffect.isHidden = true
        }

        let tapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tapGesture.cancelsTouchesInView = false
        textView.addGestureRecognizer(tapGesture)
        let longPress = UILongPressGestureRecognizer(target: context.coordinator,
                                                     action: #selector(Coordinator.handleLongPress(_:)))
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        for gesture in [longPress, pinch] as [UIGestureRecognizer] {
            gesture.cancelsTouchesInView = false
            textView.addGestureRecognizer(gesture)
        }
        context.coordinator.cameraGestures = [longPress, pinch]
        context.coordinator.setCamera(camera, in: textView)
        host.onLayoutChange = { [weak coordinator = context.coordinator] in
            coordinator?.scheduleUpdate()
        }
        return host
    }

    static func dismantleUIView(_ uiView: TeleprompterReaderHostView, coordinator: Coordinator) {
        uiView.onLayoutChange = nil
        coordinator.cancelUpdates()
        coordinator.stopEasing()
        uiView.cancelVideoRestoration()
    }

    func updateUIView(_ host: TeleprompterReaderHostView, context: Context) {
        let coordinator = context.coordinator
        coordinator.setCamera(camera, in: host.textView)
        coordinator.updateReader = { [weak host, weak coordinator] in
            guard let host, let coordinator else { return }
            updateReader(host, coordinator: coordinator)
        }
        coordinator.scheduleUpdate()
    }

    private func updateReader(_ host: TeleprompterReaderHostView, coordinator: Coordinator) {
        guard host.window != nil, host.bounds.width > 0, host.bounds.height > 0 else { return }
        // PiP owns presentation while the app is in the background. Updating
        // the hidden UITextView and its display link competes with video frames.
        if UIApplication.shared.applicationState == .background && restorationRequest == nil {
            coordinator.stopEasing()
            coordinator.isScrollSuspended = true
            return
        }
        let textView = host.textView
        host.layoutIfNeeded()
        if attachesPiPSource { TeleprompterPiPManager.shared.attachReader(host) }
        host.setBackground(backgroundColor, seesThrough: seesThrough)
        coordinator.onTap = onTap
        coordinator.onHandOff = onHandOff
        // How far the reading line moved since the last update, when the reader
        // moves the reading guide.
        let readingLineShift = topPadding - textView.textContainerInset.top
        textView.textContainerInset = UIEdgeInsets(top: topPadding, left: horizontalPadding,
                                                   bottom: bottomPadding, right: horizontalPadding)
        // New margins rewrap the script, like a new screen size.
        let marginsChanged = coordinator.lastHorizontalPadding != horizontalPadding
        if marginsChanged {
            coordinator.lastHorizontalPadding = horizontalPadding
            textView.layoutIfNeeded()
        }

        let needsSnap = coordinator.lastSnapToken != snapToken || coordinator.isScrollSuspended
        coordinator.isScrollSuspended = false
        coordinator.lastSnapToken = snapToken
        let needsRestoration = restorationRequest != nil
            && coordinator.lastRestorationRequest != restorationRequest

        let contentId = content.fullText
        // An image is at most half the screen tall, so the reading line and
        // the image passing it are in view together.
        let imageHeight = content.hasImages ? floor(textView.bounds.height * 0.5) : 0
        let needsFullRebuild = coordinator.lastContentId != contentId
            || coordinator.lastFontSize != fontSize
            || coordinator.lastAlignment != alignment
            || coordinator.lastCueColor != cueColor
            || coordinator.lastColorScheme != colorScheme
            || coordinator.lastImageHeight != imageHeight

        if needsFullRebuild {
            textView.attributedText = TeleprompterTextLayout.attributedString(
                text: content.fullText, fontSize: fontSize, cueColor: cueColor, isDarkMode: colorScheme == .dark,
                alignment: alignment, maxImageHeight: imageHeight
            )
            textView.layoutIfNeeded()

            coordinator.lastContentId = contentId
            coordinator.lastFontSize = fontSize
            coordinator.lastAlignment = alignment
            coordinator.lastImageHeight = imageHeight
            coordinator.lastCueColor = cueColor
            coordinator.lastColorScheme = colorScheme
            coordinator.lineOffsets = []
            coordinator.lastLayoutSize = .zero
        }

        // The line the reader is on sits on the reading line, and the text is inset
        // from the top by exactly that distance — so a line's target offset is just
        // its own position within the laid-out text.
        let layoutSize = textView.bounds.size
        let isFirstLayout = coordinator.lineOffsets.isEmpty
        let isNewLayout = isFirstLayout || coordinator.lastLayoutSize != layoutSize || marginsChanged
        if isNewLayout {
            coordinator.lastLayoutSize = layoutSize
            let layout = layoutLines(for: textView)
            coordinator.lineOffsets = layout.offsets

            if layout.starts != coordinator.lastReportedLineStarts {
                coordinator.lastReportedLineStarts = layout.starts
                // This entire update is already outside SwiftUI's layout pass.
                onLayoutChange(layout.starts)
                if needsRestoration {
                    // The new line wrapping changes scriptTime. Restore using
                    // that updated position on the next SwiftUI pass.
                    coordinator.scheduleUpdate(after: 1.0 / 60)
                    return
                }
            }
        }

        let offsets = coordinator.lineOffsets
        guard textView.bounds.width > 0, textView.bounds.height > 0 else { return }
        guard offsets.count > 1 else {
            if needsRestoration {
                restoreReader(host, coordinator: coordinator, at: offsets.first ?? 0)
            }
            return
        }

        // The reading line moved on a screen of the same size: the script stays
        // where it is, and the line now on the reading line is the one being read.
        if readingLineShift != 0, !isNewLayout, !needsFullRebuild, !needsRestoration {
            let maxY = max(0, textView.contentSize.height - textView.bounds.height)
            let offset = min(max(textView.contentOffset.y + readingLineShift, 0), maxY)
            coordinator.settle(at: offset, in: textView)
            onHandOff(coordinator.linePosition(forOffset: offset))
            return
        }

        let position = min(max(linePosition, 0), Double(offsets.count - 1))
        let line = min(Int(position), offsets.count - 2)
        let fraction = CGFloat(position - Double(line))
        let target = offsets[line] + (offsets[line + 1] - offsets[line]) * fraction

        let maxY = max(0, textView.contentSize.height - textView.bounds.height)
        let scrollY = min(max(target, 0), maxY)

        if needsRestoration {
            restoreReader(host, coordinator: coordinator, at: scrollY)
            return
        }

        if isFirstLayout || needsFullRebuild || needsSnap {
            coordinator.settle(at: scrollY, in: textView)
            return
        }

        // A drag in progress owns the scroll; playback picks up from wherever it
        // is let go of.
        guard !coordinator.isUserScrolling else { return }

        // Only move when the target itself moved, so a script the reader has
        // dragged by hand while paused stays where they put it.
        guard abs(scrollY - coordinator.lastTarget) > 0.05 else { return }
        coordinator.ease(to: scrollY, in: textView)
    }

    private func restoreReader(_ host: TeleprompterReaderHostView, coordinator: Coordinator, at offset: CGFloat) {
        let textView = host.textView
        // AVKit can be waiting for this completion before foreground activation
        // finishes. Requiring foregroundActive here stalls that same transition.
        guard let request = restorationRequest, !coordinator.restorationCommitPending,
              let scene = textView.window?.windowScene,
              scene.activationState == .foregroundActive || scene.activationState == .foregroundInactive else { return }
        guard host.prepareVideoRestoration() else { return }
        coordinator.restorationCommitPending = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock {
            DispatchQueue.main.async {
                coordinator.restorationCommitPending = false
                coordinator.lastRestorationRequest = request
                onRestorationReady(request)
            }
        }
        coordinator.settle(at: offset, in: textView)
        textView.layoutIfNeeded()
        CATransaction.commit()
    }

    /// The scroll offset that puts each rendered line on the reading line, one
    /// entry per line the script actually wraps into on this screen.
    private func layoutLines(for textView: UITextView) -> (offsets: [CGFloat], starts: [Int]) {
        let layoutManager = textView.layoutManager
        let container = textView.textContainer
        layoutManager.ensureLayout(for: container)

        // Line fragments are measured inside the text container, which is already
        // the offset that line should be scrolled to.
        var offsets: [CGFloat] = []
        var starts: [Int] = []
        let glyphRange = layoutManager.glyphRange(for: container)
        var glyphIndex = glyphRange.location

        while glyphIndex < NSMaxRange(glyphRange) {
            var lineRange = NSRange(location: 0, length: 0)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: &lineRange)
            let start = layoutManager.characterIndexForGlyph(at: glyphIndex)
            for line in TeleprompterTextLayout.readingLines(in: fragment, startingAt: start, of: textView.textStorage) {
                offsets.append(line.offset)
                starts.append(line.start)
            }

            guard lineRange.length > 0 else { break }
            glyphIndex = NSMaxRange(lineRange)
        }

        return (offsets, starts)
    }

}

#Preview {
    TeleprompterView(content: TeleprompterParser.parseNotes(""))
        .environmentObject(SettingsService.shared)
}

/// What Follow Me AI is doing, or why it can't, on a capsule of glass.
/// Turns Follow Me AI on and off for a read: a capsule with its name while
/// it's off, and with what it's doing while it's on.
struct FollowVoiceButton: View {
    @ObservedObject var voice: VoiceFollower
    @Binding var isOn: Bool
    /// Listening, with nothing read yet.
    var isWaiting = false
    /// Where it is, for what a tap is logged as.
    let screen: String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            AnalyticsEvents.logButtonClick(isOn ? "\(screen)_follow_voice_off" : "\(screen)_follow_voice_on", screen: screen)
            isOn.toggle()
        } label: {
            if isOn {
                FollowVoiceStatus(voice: voice, isWaiting: isWaiting, turnsOff: true)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "waveform")
                        .foregroundStyle(AppColors.purple(for: colorScheme))
                    Text("Follow Me AI")
                        .lineLimit(1)
                    BetaBadge()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassedEffect(in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .frame(minHeight: 44)
        .contentShape(Capsule())
        .accessibilityLabel(isOn ? "Turn Off Follow Me AI" : "Turn On Follow Me AI")
    }
}

struct FollowVoiceStatus: View {
    @ObservedObject var voice: VoiceFollower
    /// Listening, with nothing read yet.
    var isWaiting = false
    /// A tap on it turns Follow Me AI off, which a cross at its end says.
    var turnsOff = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let label: (text: String, icon: String) = switch voice.status {
        case .unavailable(let reason): (reason, "exclamationmark.triangle")
        case .listening where isWaiting:
            (String(localized: "Start reading"), "waveform")
        case .listening: (String(localized: "Listening"), "waveform")
        case .idle: (String(localized: "Not listening"), "mic.slash")
        }
        // One line, however long the reason: it shrinks a little, then
        // trails off, rather than wrapping.
        HStack(spacing: 8) {
            Image(systemName: label.icon)
                .symbolEffect(.variableColor.iterative, isActive: voice.isListening)
            Text(label.text)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            BetaBadge()
            if turnsOff {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .accessibilityHidden(true)
            }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassedEffect(in: Capsule())
    }
}
