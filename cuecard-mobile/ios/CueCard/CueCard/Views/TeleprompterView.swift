import SwiftUI
import UIKit
import AVFoundation
import Speech
import FirebaseAnalytics
import FirebaseCrashlytics

struct TeleprompterView: View {
    let content: TeleprompterContent

    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) private var deviceColorScheme
    private var colorScheme: ColorScheme { showingCamera ? .dark : deviceColorScheme }
    @StateObject private var pipManager = TeleprompterPiPManager.shared
    /// Listens for Voice Control, which moves the script with the reader's words.
    @StateObject private var voice = VoiceFollower()
    /// Voice Control is on for this read. Off every time the teleprompter
    /// opens: it's turned on with its capsule above Play.
    @State private var followsVoice = false
    /// Records sound alone, from the microphone button at the top.
    @StateObject private var audio = AudioRecorder()
    /// The microphone's controls are up. The camera and it are never on together.
    @State private var showingMic = false
    /// The camera or microphone left open last time has been opened again.
    @State private var hasReopenedRecorder = false
    /// How tall Voice Control's capsule is, for what drops into its place.
    @State private var voiceButtonHeight: CGFloat = 0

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
    /// script focus and zoom it, once the controls are up.
    @State private var showingCamera = false
    /// The camera is recording, paused or not: the header's buttons step
    /// aside and the timer takes the middle until it stops.
    @State private var cameraRecording = false
    @State private var cameraLink = CameraLink()
    /// The teleprompter's Settings are open, half height over the script.
    @State private var showingSettings = false
    @State private var walkthrough = Walkthrough()
    @State private var controlsTimer: Timer?
    @State private var showsTapHint = false
    @AppStorage("teleprompter_tap_hints_shown") private var tapHintsShown = 0
    /// Where the reading guide is while it's being dragged. The script only
    /// lines up with it once it's let go.
    @State private var draggedReadingLine: CGFloat?
    @State private var readingLineAtDragStart: CGFloat?
    /// The ruler is open, to set the margins.
    @State private var showingRuler = false
    /// The margins while one is being dragged. The script follows the top and
    /// bottom as they go, and only rewraps to the sides once they're let go.
    @State private var draggedArea: ReaderArea?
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
        let stage = isCountingDown ? .countdown
            : settings.timerStyle.stage(remaining: timerDuration - Int(elapsedTime), duration: timerDuration)
        return settings.theme.shown(in: colorScheme).color(of: stage).color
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

    /// How far below the header the reading line has to stay.
    private static let topClearance: CGFloat = CueTextEditor.edgeFade
    /// How far the script fades into the background at the bottom, behind the
    /// controls. At the top it fades behind the header instead, from the
    /// header's bottom edge to the top of the screen.
    private static let bottomFade: CGFloat = 72
    /// The least it fades at a margin, clear of the header and controls.
    private static let marginFade: CGFloat = 20

    /// How tall one line of the script is, so the guide can point at the middle
    /// of the line on the reading line rather than its top.
    private var lineHeight: CGFloat { settings.theme.font.script(ofSize: CGFloat(settings.fontSize)).lineHeight }

    /// How far down the view the top of the line being read sits: wherever the
    /// reader has dragged the reading guide, or the default spot without it,
    /// between the top and bottom margins.
    ///
    /// It doubles as the script's top inset, so the first line starts on the
    /// reading line and a line's scroll target is its own position in the text.
    private func readingLine(in size: CGSize) -> CGFloat {
        let span = readingSpan(in: size)
        guard settings.showsReadingGuide else { return span.unguided }
        return span.clamp(size.height * CGFloat(settings.readingGuidePosition))
    }

    /// Where the reading line can be: clear of the header, the bottom fade and
    /// the margins.
    private func readingSpan(in size: CGSize) -> ReadingSpan {
        let area = area(in: size)
        return ReadingSpan(area: area, height: size.height, headerClearance: Self.topClearance,
                           fade: bottomFade(of: area), lineHeight: lineHeight, isFlipped: isFlippedVertically)
    }

    // MARK: - Margins

    /// Where the script shows, with the margins as saved. The sides keep at
    /// least 40% of the width, and the top and bottom, three lines.
    private func savedArea(in size: CGSize) -> ReaderArea {
        let range = TeleprompterSettings.scriptMarginRange
        let lowest = CGFloat(range.lowerBound)
        let highest = max(lowest, min(CGFloat(range.upperBound), size.width * 0.3))
        return ReaderArea(
            bounds: CGRect(x: lowest, y: 0, width: max(size.width - 2 * lowest, 0),
                           height: max(size.height - Self.bottomFade, 0)),
            minimum: CGSize(width: max(size.width - 2 * highest, 0), height: ceil(lineHeight * 3) + 8),
            side: CGFloat(settings.scriptMargin) - lowest,
            topShare: CGFloat(settings.scriptTopMargin), bottomShare: CGFloat(settings.scriptBottomMargin)
        )
    }

    /// The same, with the margin being dragged where it is now.
    private func area(in size: CGSize) -> ReaderArea { draggedArea ?? savedArea(in: size) }

    /// How far the script fades out above the area: behind the header, as far
    /// as the top margin hasn't taken it clear of it.
    private func topFade(of area: ReaderArea, header: CGFloat) -> CGFloat {
        max(header - area.top, Self.marginFade)
    }

    /// How far it fades out below, behind the controls in the same way.
    private func bottomFade(of area: ReaderArea) -> CGFloat {
        max(Self.bottomFade - area.bottom, Self.marginFade)
    }

    /// How far the script sits in from each side.
    private func scriptMargin(in size: CGSize) -> CGFloat { savedArea(in: size).rect.minX }

    /// How far the side margins are set in past their narrowest, as a share of
    /// the width, which is how the floating window sizes its own.
    private func scriptMarginShare(in size: CGSize) -> CGFloat {
        size.width > 0 ? savedArea(in: size).side / size.width : 0
    }

    /// Keep the margin of the edge that was moved. The others stay as they're
    /// saved, even where this screen has no room for them.
    private func saveMargin(_ edge: ReaderArea.Edge, of area: ReaderArea) {
        switch edge {
        case .top: settingsService.settings.scriptTopMargin = Double(area.topShare)
        case .bottom: settingsService.settings.scriptBottomMargin = Double(area.bottomShare)
        case .left, .right: settingsService.settings.scriptMargin = Double(area.rect.minX)
        }
    }

    var body: some View {
        CameraRecordingView(isPresented: $showingCamera, scriptID: settingsService.teleprompterScriptID,
                            showingSettings: $showingSettings, settingsPage: .reader(.teleprompter),
                            settingsColorScheme: deviceColorScheme, walkthrough: walkthrough,
                            isAdjustingMargins: showingRuler, onAdjustMargins: openRuler,
                            link: cameraLink, isRecording: $cameraRecording, controlsDrop: controlsDrop,
                            onControl: followCamera) {
            GeometryReader { geometry in
                ZStack {
                    // Background - matches device theme
                    AppColors.background(for: colorScheme)
                        .ignoresSafeArea()

                    // Under the script, so the lines stay in view over it.
                    CameraBackground()

                    // The script scrolls at the reader's own pace: so many rendered
                    // lines a minute, counted from the time on the clock.
                    // It runs up behind the header to the top of the screen.
                    let headerHeight = geometry.safeAreaInsets.top
                    let area = area(in: geometry.size)
                    let topFade = topFade(of: area, header: headerHeight)
                    let bottomFade = bottomFade(of: area)
                    WithFullScreenCamera { camera in
                        AttributedTextView(
                            content: content,
                            theme: settings.theme,
                            fontSize: CGFloat(settings.fontSize),
                            alignment: settings.textAlignment,
                            visibility: settings.textVisibility,
                            linePosition: scriptTime * Double(settings.linesPerMinute) / 60.0,
                            colorScheme: colorScheme,
                            seesThrough: showingCamera,
                            camera: camera,
                            topPadding: readingLine(in: geometry.size),
                            // Flipped, the script's end is what's behind the header.
                            topExtension: isFlippedVertically ? 0 : headerHeight,
                            bottomPadding: geometry.size.height - readingLine(in: geometry.size)
                                + (isFlippedVertically ? headerHeight : 0),
                            horizontalPadding: scriptMargin(in: geometry.size),
                            topMargin: area.top,
                            bottomMargin: area.bottom,
                            maxImageHeight: savedArea(in: geometry.size).rect.height * 0.8,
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
                            onTap: toggleControls,
                            tapFocusesCamera: showControls
                        )
                        .scaleEffect(x: isMirrored ? -1 : 1, y: isFlippedVertically ? -1 : 1)
                        // Lines arrive and leave through a fade rather than being cut
                        // off flat at the screen's edge and the controls. A mask,
                        // not a painted fade, so the camera behind stays clear.
                        .scriptEdgeMask(top: topFade, topInset: (headerHeight + area.top - topFade).rounded(),
                                        bottom: bottomFade, bottomInset: (Self.bottomFade + area.bottom - bottomFade).rounded())
                        .ignoresSafeArea(.container, edges: .top)
                    }

                    // Around the line being read, as the script fills the screen.
                    Color.clear
                        .frame(height: 44)
                        .walkthroughSpot(.readingArea, in: walkthrough)
                        .padding(.horizontal, 12)
                        .position(x: geometry.size.width / 2,
                                  y: isFlippedVertically ? geometry.size.height - readingLine(in: geometry.size)
                                      : readingLine(in: geometry.size))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    if settings.showsReadingGuide {
                        // Still there with the ruler over it, but not to drag.
                        readingGuide(in: geometry.size)
                            // Flipped with the script, so it stays beside the same line.
                            .scaleEffect(x: isMirrored ? -1 : 1, y: isFlippedVertically ? -1 : 1)
                    }

                    // Controls overlay. Always laid out and faded rather than
                    // added and removed, so the glass fades with the icons
                    // instead of popping in. Whatever stays up through a
                    // read drops into the place of the playback controls
                    // while they're gone, and rises again with them.
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)

                        // Any note, then the recording time. At the top, so
                        // nothing below moves as they come and go.
                        Group {
                            if showingMic { AudioRecorderStatus(recorder: audio) }
                            if showingCamera { CameraRecorderStatus() }
                        }
                        .offset(y: statusDrop)
                        .transition(.opacity)

                        // Up through a read the voice leads, so it can be
                        // stopped there and then.
                        // The countdown can be skipped from the same place.
                        ZStack {
                            followVoiceButton
                                .fadedOut(isCountingDown)
                            if isCountingDown {
                                startNowButton
                                    .transition(.opacity)
                            }
                        }
                            .padding(.horizontal, 20)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { voiceButtonHeight = $0 }
                            .fadedOut(hidesVoiceButton)
                            .offset(y: controlsDrop)

                        // The microphone's controls, just above the
                        // teleprompter's own. They stay up while they're
                        // open, so Stop is always in reach.
                        if showingMic {
                            AudioRecorderBar(recorder: audio, scriptID: settingsService.teleprompterScriptID,
                                             mode: .teleprompter, settingsColorScheme: deviceColorScheme,
                                             walkthrough: walkthrough)
                                .padding(.horizontal, 20)
                                .padding(.top, RecorderControls.stackSpacing)
                                .offset(y: controlsDrop)
                                .transition(.opacity)
                        }

                        // The camera's buttons, in the same place. It draws
                        // them itself, and drops them by as much.
                        if showingCamera {
                            CameraButtonRow()
                                .padding(.top, RecorderControls.stackSpacing)
                        }

                        playbackControls
                            .padding(.horizontal, 20)
                            // Clear of the play button's glow.
                            .padding(.top, Self.playbackTopPadding)
                            .padding(.bottom, readerBottomPadding(safeArea: geometry.safeAreaInsets.bottom))
                            .fadedOut(!showControls)
                            .offset(y: controlsDrop)
                    }
                    .overlay(alignment: .bottom) {
                        if showsTapHint {
                            tapHint
                                .padding(.bottom, readerBottomPadding(safeArea: geometry.safeAreaInsets.bottom) + 16)
                                .transition(.opacity)
                        }
                    }
                    .fadedOut(showingRuler)

                    if showingRuler {
                        MarginsRuler(area: savedArea(in: geometry.size), dragged: $draggedArea,
                                     colorScheme: colorScheme) { area, edge in
                            saveMargin(edge, of: area)
                        }
                        .transition(.opacity)
                    }
                }
                // The floating window sets its script in to match.
                .onChange(of: scriptMarginShare(in: geometry.size), initial: true) { _, share in
                    pipManager.updateMargin(share: share)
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
            .walkthroughTips(tips, in: walkthrough, available: showControls && !showingSettings
                             && !showingRuler && !cameraRecording && !isReading && !isCountingDown,
                             allowsAutomatic: !showingCamera && !showingMic)
            .safeAreaInset(edge: .top, spacing: 0) { header }
        }
        .environment(\.colorScheme, colorScheme)
        .onAppear {
            guard !hasReopenedRecorder else { return }
            hasReopenedRecorder = true
            // As it was left, like the rest of the app.
            switch RecorderKind.lastOpen(in: .teleprompter) {
            case .video: showingCamera = true
            case .audio: showingMic = true
            case nil: break
            }
        }
        .onChange(of: showingCamera) { _, presented in
            pipManager.setCameraPresented(presented)
            showControls = true
            resetControlsTimer()
        }
        .persistentSystemOverlays(.hidden)
        .task(id: showControls) { await showTapHint() }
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
        .onChange(of: isReading) { _, reading in
            // Started from the watch or Control Center.
            if reading {
                closeRuler()
            }
            // Back up once the read stops, however it was stopped, so Play
            // is there to carry on with.
            if !reading { withAnimation(controlsFade) { showControls = true } }
            resetControlsTimer()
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

    /// The buttons fade like the ones below. A tap anywhere else on the row
    /// does what a tap on the script does.
    private var header: some View {
        ReaderHeader(
            colorScheme: colorScheme,
            showingMic: showingMic,
            showingCamera: showingCamera,
            isRecordingAudio: audio.isRecording,
            buttonsHidden: !showControls || cameraRecording || showingRuler,
            // Play shows the countdown too, so with the timer turned off
            // nothing goes missing.
            showsTimer: settings.showsTimer,
            isOverScript: true,
            onClose: {
                AnalyticsEvents.logButtonClick("teleprompter_close", screen: "teleprompter")
                stopAndDismiss()
            },
            onMic: {
                AnalyticsEvents.logButtonClick(showingMic ? "teleprompter_audio_close" : "teleprompter_audio",
                                               screen: "teleprompter")
                resetControlsTimer()
                RecorderKind.setLastOpen(showingMic ? nil : .audio, in: .teleprompter)
                withAnimation(.easeInOut(duration: 0.2)) {
                    if !showingMic { showingCamera = false }
                    showingMic.toggle()
                }
            },
            onCamera: {
                AnalyticsEvents.logButtonClick("teleprompter_camera", screen: "teleprompter")
                RecorderKind.setLastOpen(showingCamera ? nil : .video, in: .teleprompter)
                if !showingCamera { showingMic = false }
                showingCamera.toggle()
            },
            onSettings: {
                AnalyticsEvents.logButtonClick("teleprompter_settings", screen: "teleprompter")
                openSettings()
            },
            walkthrough: walkthrough
        ) {
            Text(timeDisplay)
                .foregroundStyle(timerColor)
        }
        .onTapGesture(perform: toggleControls)
        .overlay(alignment: .trailing) {
            if showingRuler {
                MarginsDoneButton(colorScheme: colorScheme, showingCamera: showingCamera) {
                    AnalyticsEvents.logButtonClick("teleprompter_margins_done", screen: "teleprompter")
                    closeRuler()
                }
                .transition(.opacity)
            }
        }
    }

    private var tips: WalkthroughCatalog {
        WalkthroughCatalog(page: .teleprompter, steps: WalkthroughGuide.teleprompter(
            showsGuide: settings.showsReadingGuide,
            showsFloatingWindow: pipManager.isPiPPossible && !showingCamera,
            hasAnchors: content.hasAnchors
        ))
    }

    /// The script is moving at its set speed, or the voice is being listened
    /// for: the controls fade until a tap brings them back.
    private var isReading: Bool { followsVoice ? voice.isListening : isPlaying }

    private static let playButtonSize: CGFloat = 64
    private static let playbackTopPadding: CGFloat = 16

    /// How far what stays up has dropped: into the place of the playback
    /// controls while they're hidden. With nothing staying up, the controls
    /// fade where they are.
    private var controlsDrop: CGFloat {
        guard !showControls, followsVoice || showingMic || showingCamera else { return 0 }
        return Self.playButtonSize + Self.playbackTopPadding
    }

    /// Voice Control's capsule stays up only through a read it leads.
    private var hidesVoiceButton: Bool { !showControls && !followsVoice }

    /// How far the recording time and any note have dropped: with the buttons
    /// below them, and into Voice Control's place while it's hidden.
    private var statusDrop: CGFloat {
        controlsDrop + (hidesVoiceButton ? voiceButtonHeight + RecorderControls.stackSpacing : 0)
    }

    /// How to get the controls back, for a moment once they've faded.
    private var tapHint: some View {
        Text("Tap anywhere for the controls")
            .font(.theme(.footnote).weight(.semibold))
            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassedEffect(in: Capsule())
            .allowsHitTesting(false)
    }

    /// Shown the first few times only: by then it's known. Not where
    /// something stays up in the controls' place.
    private func showTapHint() async {
        withAnimation(controlsFade) { showsTapHint = false }
        guard !showControls, isReading, !followsVoice, !showingMic, !showingCamera,
              tapHintsShown < Self.tapHintLimit else { return }
        tapHintsShown += 1
        withAnimation(controlsFade) { showsTapHint = true }
        try? await Task.sleep(for: .seconds(3))
        guard !Task.isCancelled else { return }
        withAnimation(controlsFade) { showsTapHint = false }
    }

    private static let tapHintLimit = 3

    private func toggleControls() {
        guard !showingRuler else { return }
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
                .walkthroughSpot(.floatingWindow, in: walkthrough)
                .hiddenUnless(pipManager.isPiPPossible && !showingCamera)

                Group {
                    if followsVoice { voicePlayButton } else { playButton }
                }
                .walkthroughSpot(.playback, in: walkthrough)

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
                        .font(.theme(size: 30, weight: .bold))
                        .monospacedDigit()
                        .transition(.opacity)
                } else {
                    Image(systemName: (isPlaying || isCountingDown) ? "pause.fill" : "play.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .transition(.opacity)
                }
            }
            .foregroundStyle(colorScheme == .dark ? .black : .white)
            .frame(width: Self.playButtonSize, height: Self.playButtonSize)
            .background(
                Circle()
                    .fill(showsCountdownNumber
                          ? settings.theme.shown(in: colorScheme).timer.color
                          : (showingCamera ? .white : AppColors.green(for: colorScheme)))
            )
            .readerControlSurface(in: Circle(), camera: showingCamera, filled: true)
            .animation(.easeInOut(duration: 0.12), value: showsCountdownNumber)
        }
        .accessibilityLabel(isCountingDown
                            ? "Pause, starting in \(countdownValue)"
                            : (isPlaying ? "Pause" : "Play"))
    }

    /// Starts the script without waiting out the countdown.
    private var startNowButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("countdown_skip", screen: "teleprompter")
            withAnimation(controlsFade) { pipManager.skipCountdown() }
            resetControlsTimer()
        } label: {
            Label("Start Now", systemImage: "forward.end.fill")
                .font(.theme(.footnote).weight(.semibold))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassedEffect(in: Capsule())
                .padding(.vertical, 5)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -5)
    }

    // MARK: - Voice Control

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
                .frame(width: Self.playButtonSize, height: Self.playButtonSize)
                .readerControlSurface(in: Circle(), camera: showingCamera)
                .aiGlow()
                .contentShape(Circle())
        }
        .accessibilityLabel(voice.isListening ? "Pause" : "Play")
    }

    /// Starts and stops Voice Control, centered over the play button.
    private var followVoiceButton: some View {
        FollowVoiceButton(voice: voice, isOn: $followsVoice, screen: "teleprompter")
            .walkthroughSpot(.voiceControl, in: walkthrough)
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

    /// After a session long enough to judge, ask how it went, whether or not
    /// it was stopped first.
    private func finishFollowingVoice() {
        voice.stop()
        guard followsVoice || voice.metrics.listenedSeconds > 0 else { return }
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
        let span = readingSpan(in: size)
        let line = draggedReadingLine ?? readingLine(in: size)
        return ReadingGuide(
            y: line + lineHeight / 2,
            margin: area(in: size).rect.minX,
            colorScheme: colorScheme,
            walkthrough: walkthrough,
            onDrag: { translation in
                let start = readingLineAtDragStart ?? line
                readingLineAtDragStart = start
                // Upside down, a drag down the screen moves the guide up the script.
                let moved = isFlippedVertically ? -translation : translation
                draggedReadingLine = span.clamp(start + moved)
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
                let moved = span.clamp(line + lineHeight * CGFloat(lines))
                if height > 0 { settingsService.settings.readingGuidePosition = Double(moved / height) }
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
        // One of the two, for the walkthrough to point at.
        .walkthroughSpot(.anchors, in: forward ? walkthrough : nil)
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

    /// Pauses the script, and Voice Control's listening, so it stays put while
    /// its settings change. Never mid-take: the buttons are hidden then.
    private func openSettings() {
        holdStill()
        showingSettings = true
    }

    /// Stop the script, with the controls staying up.
    private func holdStill() {
        if voice.isActive { voice.stop() }
        if isPlaying || isCountingDown {
            withAnimation(controlsFade) { pipManager.pause() }
        }
        stopControlsTimer()
    }

    /// Set the margins over the script, in place of the controls.
    private func openRuler() {
        withAnimation(controlsFade) {
            showControls = true
            showingRuler = true
        }
    }

    private func closeRuler() {
        guard showingRuler else { return }
        draggedArea = nil
        withAnimation(controlsFade) { showingRuler = false }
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
        if isReading {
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

private extension View {
    /// Keep a button's place in the row while it has nothing to do, so the
    /// buttons around it don't move.
    func hiddenUnless(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .disabled(!isShown)
            .accessibilityHidden(!isShown)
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
    let walkthrough: Walkthrough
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
                .walkthroughSpot(.readingGuide, in: walkthrough)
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

/// Keep PiP's animation surface inside the reader and behind its text. The
/// returning window lands on the positioned reader without covering it with
/// a second, full-screen rendering of the floating window.
final class TeleprompterReaderHostView: UIView {
    let textView = UITextView(usingTextLayoutManager: false)
    /// The script's background. Its own view rather than the text view's, so
    /// it still hides the overlay's source view when the script is faded.
    private let backdrop = UIView()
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
        textView.backgroundColor = .clear
        for view in [backdrop, textView] {
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }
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
            insertSubview(source, belowSubview: backdrop)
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
        backdrop.backgroundColor = color
        guard seesThrough != self.seesThrough else { return }
        self.seesThrough = seesThrough
        // Matches the camera's own fade in and out.
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled || window == nil ? 0 : 0.2) {
            self.backdrop.alpha = seesThrough ? 0 : 1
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
        insertSubview(videoSource, belowSubview: backdrop)
        videoSource.alpha = seesThrough ? 0 : 1
    }
}

/// UITextView wrapper that scrolls the script by rendered line
///
/// The script is one continuous block at one brightness — the position on the
/// screen is what says where the reader is, so nothing is highlighted.
struct AttributedTextView: UIViewRepresentable {
    let content: TeleprompterContent
    let theme: AppTheme
    let fontSize: CGFloat
    let alignment: TeleprompterTextAlignment
    /// How strongly the script shows, from 0 to 1.
    var visibility: Double = 1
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
    /// How far the view runs up past where `topPadding` is measured from,
    /// behind the header.
    var topExtension: CGFloat = 0
    let bottomPadding: CGFloat
    /// How far the script sits in from each side.
    var horizontalPadding: CGFloat = 24
    /// How far the script stops short of the top and bottom. `topPadding` has
    /// them in it already; moving one carries the line being read along.
    var topMargin: CGFloat = 0
    var bottomMargin: CGFloat = 0
    /// The most of the height an image takes, to be seen whole between them.
    var maxImageHeight: CGFloat = .infinity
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
    /// Off while the controls are hidden over the camera: a tap then brings
    /// them back, as it does without the camera, and leaves the focus alone.
    var tapFocusesCamera = true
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
        var lastTheme: AppTheme?
        var lastColorScheme: ColorScheme = .dark
        /// The scroll offset that puts each rendered line on the reading line.
        var lineOffsets: [CGFloat] = []
        var lastLayoutSize: CGSize = .zero
        var lastHorizontalPadding: CGFloat = -1
        var lastTopPadding: CGFloat?
        /// The top and bottom margins at the last update.
        var lastMargins: CGSize?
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
        var tapFocusesCamera = true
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
            if let camera, tapFocusesCamera {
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
        theme.shown(in: colorScheme).background.uiColor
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
        textView.textContainerInset = UIEdgeInsets(top: topPadding + topExtension, left: horizontalPadding,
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
        coordinator.tapFocusesCamera = tapFocusesCamera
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
        textView.alpha = visibility
        coordinator.onTap = onTap
        coordinator.onHandOff = onHandOff
        // How far the reading line moved since the last update, when the reader
        // moves the reading guide. The header's share isn't part of it: that
        // changing leaves the reader on the same line.
        let readingLineShift = topPadding - (coordinator.lastTopPadding ?? topPadding)
        coordinator.lastTopPadding = topPadding
        // Moved by a margin instead, it takes the line being read with it.
        let margins = CGSize(width: topMargin, height: bottomMargin)
        let readingLineWasPushed = coordinator.lastMargins.map { $0 != margins } ?? false
        coordinator.lastMargins = margins
        textView.textContainerInset = UIEdgeInsets(top: topPadding + topExtension, left: horizontalPadding,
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
        let imageHeight = content.hasImages ? floor(min(textView.bounds.height * 0.5, maxImageHeight)) : 0
        let needsFullRebuild = coordinator.lastContentId != contentId
            || coordinator.lastFontSize != fontSize
            || coordinator.lastAlignment != alignment
            || coordinator.lastTheme != theme
            || coordinator.lastColorScheme != colorScheme
            || coordinator.lastImageHeight != imageHeight

        if needsFullRebuild {
            textView.attributedText = TeleprompterTextLayout.attributedString(
                text: content.fullText, fontSize: fontSize, font: theme.font,
                palette: theme.shown(in: colorScheme),
                alignment: alignment, maxImageHeight: imageHeight
            )
            textView.layoutIfNeeded()

            coordinator.lastContentId = contentId
            coordinator.lastFontSize = fontSize
            coordinator.lastAlignment = alignment
            coordinator.lastImageHeight = imageHeight
            coordinator.lastTheme = theme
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
        if readingLineShift != 0, !readingLineWasPushed, !isNewLayout, !needsFullRebuild, !needsRestoration {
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

        // The margin moved the script with its inset, which can leave the
        // scroll a little off where it was.
        if readingLineWasPushed, !isNewLayout {
            coordinator.settle(at: scrollY, in: textView)
            return
        }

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

/// Starts and stops Voice Control, on a capsule of glass. If it can't listen,
/// or the script's language has to be downloaded first, the capsule says so
/// instead, and a tap puts that away.
struct FollowVoiceButton: View {
    @ObservedObject var voice: VoiceFollower
    @Binding var isOn: Bool
    /// Where it is, for what a tap is logged as.
    let screen: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    /// How far above and below the capsule a tap still counts.
    private static let touchMargin: CGFloat = 5

    /// Why it can't listen, once it has been asked to.
    private var problem: String? {
        guard isOn, case .unavailable(let reason) = voice.status else { return nil }
        return reason
    }

    /// The language it's waiting on, once it has been asked to listen.
    private var downloading: String? {
        guard isOn, case .downloading(let language) = voice.status else { return nil }
        return String(localized: "Downloading \(language)…")
    }

    /// The microphone or speech was turned off for CueCard, which only the
    /// Settings app can undo.
    private var isDenied: Bool {
        problem != nil && (AVAudioApplication.shared.recordPermission == .denied
            || SFSpeechRecognizer.authorizationStatus() == .denied)
    }

    var body: some View {
        if isDenied {
            HStack(spacing: 6) {
                settingsButton
                toggle
            }
        } else {
            toggle
        }
    }

    /// Opens CueCard's page in the Settings app, to allow what was denied.
    private var settingsButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("\(screen)_follow_voice_settings", screen: screen)
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        } label: {
            Label("Allow Mic and Speech", systemImage: "gear")
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .font(.theme(.footnote).weight(.semibold))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassedEffect(in: Capsule())
                .padding(.vertical, Self.touchMargin)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -Self.touchMargin)
        .accessibilityHint("Opens the Settings app")
    }

    private var toggle: some View {
        Button {
            AnalyticsEvents.logButtonClick(isOn ? "\(screen)_follow_voice_off" : "\(screen)_follow_voice_on", screen: screen)
            // Animated, as the capsule may be dropped, and rises as it stops.
            withAnimation(controlsFade) { isOn.toggle() }
        } label: {
            // One line, however long the reason: it shrinks a little, then
            // trails off, rather than wrapping.
            HStack(spacing: 8) {
                // Denied, the button beside it says what's wrong.
                if !isDenied { icon }
                Group {
                    if isDenied {
                        EmptyView()
                    } else if let note = problem ?? downloading {
                        Text(verbatim: note)
                    } else {
                        Text(isOn ? "Stop Voice Control" : "Start Voice Control")
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                if problem != nil || downloading != nil {
                    Image(systemName: "xmark")
                        .font(.theme(.caption2).weight(.bold))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
            }
            .font(.theme(.footnote).weight(.semibold))
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassedEffect(in: Capsule())
            // Easier to tap than it is tall, without taking more room than
            // it shows, so the gaps around it match the rest of the stack.
            .padding(.vertical, Self.touchMargin)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -Self.touchMargin)
        .accessibilityLabel(isOn ? "Stop Voice Control" : "Start Voice Control")
        .accessibilityValue(Text(verbatim: problem ?? downloading ?? ""))
    }

    /// A microphone in turning colors to start, and a waveform that moves
    /// for as long as it's listening.
    @ViewBuilder
    private var icon: some View {
        if problem != nil {
            Image(systemName: "exclamationmark.triangle")
        } else if !isOn {
            Image(systemName: "mic.fill")
                .aiColors()
        } else if downloading != nil {
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(AppColors.purple(for: colorScheme))
                .symbolEffect(.pulse)
        } else {
            Image(systemName: voice.isListening ? "waveform" : "mic.slash")
                .foregroundStyle(AppColors.purple(for: colorScheme))
                .symbolEffect(.variableColor.iterative, isActive: voice.isListening)
        }
    }
}
