import SwiftUI
import FirebaseAnalytics

/// Cards mode: one card at a time, synced with widgets and the Live Activity.
struct CueCardsView: View {
    /// The deck to open. Nil when it is already open: opened from the watch.
    let cards: [String]?
    /// What the watch calls the deck.
    let title: String
    /// The saved note the deck came from, so the watch can match it to its
    /// own copy.
    let deckID: UUID?

    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var deviceColorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private var colorScheme: ColorScheme { showingCamera ? .dark : deviceColorScheme }
    @ObservedObject private var session = CueCardsSession.shared
    @State private var hasOpenedDeck = false
    @State private var dragOffset: CGFloat = 0
    @State private var showingLockScreenHelp = false
    @State private var showingCamera = false
    /// The deck's Settings are open, half height over it.
    @State private var showingSettings = false
    /// The camera is recording, paused or not: Close and the camera button
    /// step aside, leaving the timer, until it stops.
    @State private var cameraRecording = false
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Listens for Follow Me AI, which turns the cards as the reader says
    /// their words. The watch and the Lock Screen turn with them.
    @StateObject private var voice = VoiceFollower(mode: .cards)
    /// Follow Me AI is on for this deck. Off every time a deck opens: it's
    /// turned on with its button above the deck's controls.
    @State private var followsVoice = false
    /// Records sound alone, from the microphone button at the top.
    @StateObject private var audio = AudioRecorder()
    /// The microphone's controls are up. The camera and it are never on together.
    @State private var showingMic = false
    /// Follow Me AI is turned on in Settings, under AI Features.
    @AppStorage(AppleIntelligenceSetting.followVoiceKey) private var isFollowVoiceEnabled = true
    /// The deck's words, as Follow Me AI listens for them.
    @State private var spokenDeck: SpokenDeck?
    /// Where the voice last reached, and the card it showed then.
    @State private var voicePlace: VoicePlace?
    /// Some of the deck has been read aloud since listening began.
    @State private var hasHeardReader = false
    /// Turns the card once the reader has paused at its end.
    @State private var endOfCardTurn: Task<Void, Never>?

    private var settings: TeleprompterSettings { settingsService.settings }
    /// What the deck's takes are filed under: its saved note, or the ID it
    /// will be saved under.
    private var scriptID: UUID { session.deckID ?? settingsService.cardsScriptID }

    /// The camera's buttons, 44 points with the record button 52, on their surface.
    private static let cameraButtonRowHeight: CGFloat = 64
    /// How far a card has to be dragged to count as a swipe.
    private static let swipeDistance: CGFloat = 90
    private static let deckAnimation = Animation.spring(response: 0.4, dampingFraction: 0.84)
    /// How far below the top card each card behind it peeks out.
    private static let peek: CGFloat = 14

    private var progress: String {
        session.isFinished ? String(localized: "Done")
            : String(localized: "\(session.index + 1) of \(session.cards.count)", comment: "Card number out of the deck's total")
    }

    private var nextLabel: String {
        if session.isFinished { return String(localized: "Start Over") }
        return session.index == session.cards.count - 1 ? String(localized: "Finish") : String(localized: "Next Card")
    }

    private var animation: Animation? { reduceMotion ? nil : Self.deckAnimation }

    var body: some View {
        CameraRecordingView(isPresented: $showingCamera, scriptID: scriptID,
                            showingSettings: $showingSettings, settingsPage: .reader(.cards),
                            settingsColorScheme: deviceColorScheme,
                            isRecording: $cameraRecording) {
            NavigationStack {
                GeometryReader { geometry in
                    ZStack {
                        AppColors.background(for: colorScheme)
                            .ignoresSafeArea()

                        // Under the cards, up past the navigation bar.
                        CameraBackground()

                        VStack(spacing: 0) {
                            PageDots(count: session.cards.count, index: session.index, colorScheme: colorScheme)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                // Glass, or the camera's quiet surface over it,
                                // like the deck's other controls.
                                .readerControlSurface(in: Capsule(), camera: showingCamera)
                                .padding(.horizontal, 24)
                                .padding(.top, 12)
                                // The timer reads out where the deck is,
                                // while it's shown.
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(progress)
                                .accessibilityHidden(settings.cards.showsTimer)

                            deck(width: geometry.size.width)
                                .padding(.horizontal, 20)
                                .padding(.top, 20)
                                .padding(.bottom, Self.peek * 2)
                                .frame(maxHeight: .infinity)

                            VStack(spacing: 0) {
                                hint
                                    .padding(.horizontal, 32)
                                    .padding(.top, 12)

                                // The microphone's controls, just above the
                                // deck's own.
                                if showingMic {
                                    AudioRecorderBar(recorder: audio, scriptID: scriptID, mode: .cards,
                                                     settingsColorScheme: deviceColorScheme)
                                        .padding(.top, 8)
                                        .transition(.opacity)
                                }

                                // The camera's buttons, in a row just above
                                // the deck's own.
                                if showingCamera {
                                    Color.clear
                                        .frame(height: Self.cameraButtonRowHeight)
                                        .cameraButtonRow()
                                        .padding(.top, 8)
                                }

                                controls
                                    .frame(maxWidth: 600)
                                    .frame(maxWidth: .infinity)
                                    .padding(.horizontal, 20)
                                    .padding(.top, 16)
                                    .padding(.bottom, 16)
                            }
                            // The camera's notes and recording time sit above.
                            .cameraFooter()
                        }
                    }
                    // Over the full-screen camera, touches between the
                    // buttons focus and zoom it.
                    .fullScreenCameraGestures()
                }
                .cameraArea()
                // No title: the dots show where the deck is, and the middle
                // of the bar is the timer's, or empty without it.
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(AppColors.background(for: colorScheme), for: .navigationBar)
                // Clear over the full-screen camera, which runs up under it.
                .toolbarBackground(showingCamera ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    if !cameraRecording {
                        ToolbarItem(placement: .topBarLeading) {
                            Button(action: {
                                AnalyticsEvents.logButtonClick("cards_close", screen: "cards")
                                finishFollowingVoice()
                                session.end()
                                TakeStore.shared.end()
                                dismiss()
                            }) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                            }
                            .accessibilityLabel("Close")
                        }
                    }
                    if settings.cards.showsTimer {
                        ToolbarItem(placement: .principal) {
                            // The dots show where the deck is, so the title
                            // bar is the timer's.
                            TimelineView(.periodic(from: session.startedAt, by: 1)) { context in
                                timerText(at: context.date)
                            }
                            // Match the teleprompter's camera controls.
                            .padding(.horizontal, showingCamera ? 6 : 0)
                            .frame(height: showingCamera ? 44 : nil)
                            .background {
                                if showingCamera { Color.clear.cameraControlSurface(in: Capsule()) }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityValue(progress)
                        }
                    }
                    if !cameraRecording {
                        // While audio records, neither can be switched: Stop
                        // is on the recorder's own bar.
                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Button {
                                AnalyticsEvents.logButtonClick(showingMic ? "cards_audio_close" : "cards_audio", screen: "cards")
                                // The deck makes room for the recorder smoothly.
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                    if !showingMic { showingCamera = false }
                                    showingMic.toggle()
                                }
                            } label: {
                                Image(systemName: showingMic ? "mic.fill" : "mic")
                                    .foregroundStyle(audio.isRecording ? AppColors.red(for: colorScheme)
                                                     : AppColors.textPrimary(for: colorScheme))
                            }
                            .disabled(audio.isRecording)
                            .accessibilityLabel(showingMic ? "Close Audio Recorder" : "Record Audio")
                            Button {
                                AnalyticsEvents.logButtonClick("cards_camera", screen: "cards")
                                // The deck makes room for the camera's buttons smoothly.
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                                    if !showingCamera { showingMic = false }
                                    showingCamera.toggle()
                                }
                            } label: {
                                Image(systemName: showingCamera ? "camera.fill" : "camera")
                                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                            }
                            .disabled(audio.isRecording)
                            .accessibilityLabel(showingCamera ? "Close Camera" : "Record Video")
                        }
                        // Settings in a group of its own, apart from the
                        // microphone and the camera.
                        if #available(iOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                AnalyticsEvents.logButtonClick("cards_settings", screen: "cards")
                                // Follow Me AI stops listening, so no card
                                // turns while its settings change.
                                if voice.isListening { voice.stop() }
                                showingSettings = true
                            } label: {
                                Image(systemName: "gearshape")
                                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                            }
                            .accessibilityLabel("Settings")
                        }
                    }
                }
                .sheet(isPresented: $showingLockScreenHelp) {
                    NavigationStack {
                        List {
                            Section {
                                Label("Use Back and Next on the Live Activity to turn cards.", systemImage: "hand.tap")
                                Label("Authenticate with Face ID, Touch ID or your passcode to use the buttons.", systemImage: "lock.open")
                            } header: {
                                Text("Read from your Lock Screen")
                            } footer: {
                                Text("Your place stays in sync with the app and Apple Watch. Closing this deck ends its Live Activity.")
                            }
                            if session.lockScreenUnavailable && !session.isOnLockScreen {
                                Text("Check that Live Activities are enabled for CueCard in Settings, then return to this deck and try again.")
                                    .foregroundStyle(.secondary)
                                Button("Open Settings") {
                                    AnalyticsEvents.logButtonClick("cards_lock_screen_open_settings", screen: "cards")
                                    if let url = URL(string: UIApplication.openSettingsURLString) {
                                        openURL(url)
                                    }
                                }
                                Button("Try Again") {
                                    AnalyticsEvents.logButtonClick("cards_lock_screen_try_again", screen: "cards")
                                    session.showOnLockScreen()
                                    showingLockScreenHelp = false
                                }
                            }
                        }
                        .navigationTitle("Lock Screen")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") {
                                    AnalyticsEvents.logButtonClick("cards_lock_screen_help_done", screen: "cards")
                                    showingLockScreenHelp = false
                                }
                            }
                        }
                    }
                    .presentationDetents([.medium, .large])
                }
            }
        }
        .environment(\.colorScheme, colorScheme)
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: "cards",
                AnalyticsParameterScreenClass: "CueCardsView"
            ])
            guard !hasOpenedDeck else { return }
            hasOpenedDeck = true
            // A video recorded from now until the deck closes is a take of it,
            // counted once the deck below is open.
            defer { TakeStore.shared.begin(scriptID: scriptID) }
            guard let cards else { return }
            session.start(cards: cards, title: title, deckID: deckID,
                          showOnLockScreen: settings.cards.showOnLockScreen)
            Analytics.logEvent("cards_open", parameters: [
                "count": cards.count,
                "on_lock_screen": settings.cards.showOnLockScreen ? 1 : 0
            ])
        }
        .onChange(of: showingMic) { _, showing in
            if showing {
                Task { await audio.prepare(scriptID: scriptID, title: title) }
            } else {
                audio.close()
            }
        }
        .onDisappear {
            endOfCardTurn?.cancel()
            voice.stop()
            audio.close()
            if followsVoice { UIApplication.shared.isIdleTimerDisabled = false }
            TakeStore.shared.end()
        }
        .onChange(of: followsVoice) { _, follows in
            // The reader isn't touching the screen while their voice turns
            // the cards, which the idle timer would take for absence.
            UIApplication.shared.isIdleTimerDisabled = follows
            if follows {
                startFollowingVoice()
            } else {
                voice.stop()
            }
        }
        .onChange(of: session.sessionID) {
            // Another deck opened from the watch: listen for its words.
            voicePlace = nil
            if voice.isListening {
                voice.stop()
                listen()
            }
        }
    }

    // MARK: - Timer

    /// Time left on the cards timer, or time since the deck opened with no
    /// timer set, the way the teleprompter shows it.
    @ViewBuilder
    private func timerText(at date: Date) -> some View {
        if let state = session.timerState(at: date) {
            let elapsed = Int(date.timeIntervalSince(session.startedAt))
            let seconds = session.timerDuration > 0 ? session.timerDuration - elapsed : elapsed
            Text(" \(TeleprompterParser.formatTime(seconds)) ")
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(state.tint.color(for: colorScheme))
        }
    }

    // MARK: - Deck

    /// The card before the top one waits just off the left edge, ready to be
    /// swiped back in. The next two sit behind the top card, peeking out below.
    /// Every card keeps its identity as it moves between those places, so a
    /// swipe, a button and the Lock Screen all animate the deck the same way.
    ///
    /// Composite the surfaces separately so stacked cards have one consistent
    /// opacity over the camera, without dark bands where they overlap.
    private func deck(width: CGFloat) -> some View {
        let lower = max(session.index - 1, 0)
        let upper = min(session.index + 3, session.cards.count)

        return ZStack {
            ZStack {
                if session.isFinished {
                    finishedCard
                        .transition(.opacity)
                }

                // See-through over the full-screen camera, as one layer so
                // cards stacked behind don't darken where they overlap.
                ZStack {
                    ForEach(lower..<upper, id: \.self) { cardIndex in
                        let placement = placement(of: cardIndex - session.index, width: width)
                        place(CueCardBack(colorScheme: colorScheme, camera: showingCamera), at: placement)
                            .zIndex(placement.zIndex)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                }
                .compositingGroup()
                .opacity(showingCamera && !reduceTransparency ? 0.72 : 1)
                .animation(.easeInOut(duration: 0.2), value: showingCamera)
            }

            ZStack {
                ForEach(lower..<upper, id: \.self) { cardIndex in
                    let offset = cardIndex - session.index
                    let placement = placement(of: offset, width: width)
                    place(CueCardFace(
                        card: session.cards[cardIndex],
                        cueColor: settings.cards.cueColor,
                        fontSize: CGFloat(settings.cards.fontSize),
                        colorScheme: colorScheme
                    ), at: placement)
                    // The words are drawn over every card, so those of the
                    // cards behind the top one are left out, and the top
                    // card's are cleared where the card before it passes over.
                    .opacity(offset > 0 ? 0 : 1)
                    .mask { uncovered(by: offset - 1, width: width, isCovered: cardIndex > 0 && offset >= 0) }
                    .zIndex(placement.zIndex)
                    .accessibilityHidden(cardIndex != session.index)
                    .allowsHitTesting(cardIndex == session.index)
                }
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(swipe(width: width))
        .animation(animation, value: session.index)
    }

    private func place(_ card: some View, at placement: Placement) -> some View {
        card
            .scaleEffect(placement.scale, anchor: .bottom)
            .offset(x: placement.x, y: placement.y)
            .rotationEffect(.degrees(placement.rotation), anchor: .bottom)
            .opacity(placement.opacity)
    }

    /// A mask leaving out the card at `offset`. Always drawn, so the hole
    /// follows the card through every animation. Uncovered, it waits further
    /// off screen than any card: cards past the left edge share one place.
    ///
    /// The mask reaches well past the deck, which sits inset from the screen,
    /// so a card's words aren't cut off as it's swiped toward the edge.
    private func uncovered(by offset: Int, width: CGFloat, isCovered: Bool) -> some View {
        place(RoundedRectangle(cornerRadius: CueCardFace.cornerRadius, style: .continuous),
              at: isCovered ? placement(of: offset, width: width) : Placement(x: -2 * (width + 60)))
            .opacity(isCovered ? 1 : 0)
            .blendMode(.destinationOut)
            .background { Rectangle().padding(-2 * (width + 60)) }
            .compositingGroup()
    }

    private struct Placement {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var scale: CGFloat = 1
        var rotation: Double = 0
        var opacity: Double = 1
        var zIndex: Double = 0
    }

    /// Where a card sits, from how far it is from the top of the deck.
    private func placement(of offset: Int, width: CGFloat) -> Placement {
        let offscreen = -(width + 60)

        if offset < 0 {
            // Follows the finger in from the left edge, twice as fast so it is
            // well in view by the time the swipe counts.
            let x = min(0, offscreen + max(dragOffset, 0) * 2)
            return Placement(x: x, rotation: Double(x) / 40, zIndex: 2)
        }

        if offset == 0 {
            let x: CGFloat
            if dragOffset < 0 {
                x = dragOffset
            } else if session.index == 0 {
                // Nothing to bring back: the card gives a little and settles.
                x = dragOffset * 0.15
            } else {
                x = 0
            }
            return Placement(x: x, rotation: Double(x) / 25, zIndex: 1)
        }

        // Cards behind move up into place as the top one is swiped away.
        let leaving = dragOffset < 0 ? min(-dragOffset / width, 1) : 0
        let depth = CGFloat(offset) - leaving
        return Placement(
            y: Self.peek * depth,
            scale: 1 - 0.05 * depth,
            opacity: offset > 2 ? 0 : 1,
            zIndex: -Double(offset)
        )
    }

    private func swipe(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                dragOffset = value.translation.width
            }
            .onEnded { value in
                let distance = value.translation.width
                let predicted = value.predictedEndTranslation.width
                guard abs(distance) > abs(value.translation.height) else {
                    withAnimation(animation) { dragOffset = 0 }
                    return
                }
                withAnimation(animation) {
                    if (distance < -Self.swipeDistance || predicted < -width / 2), !session.isFinished {
                        session.next()
                        Analytics.logEvent("cards_next", parameters: ["source": "swipe"])
                    } else if (distance > Self.swipeDistance || predicted > width / 2), session.index > 0 {
                        session.previous()
                        Analytics.logEvent("cards_previous", parameters: ["source": "swipe"])
                    }
                    dragOffset = 0
                }
            }
    }

    private var finishedCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(AppColors.green(for: colorScheme))
            Text("All cards done")
                .font(.title3.weight(.semibold))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            Text("Swipe right to bring the last card back, or start over.")
                .font(.subheadline)
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CueCardBack(colorScheme: colorScheme, camera: showingCamera))
    }

    // MARK: - Hint

    /// Follow Me AI's switch, whether the deck is on the Lock Screen too, or
    /// else how to move through it. A deck meant for the Lock Screen says so
    /// from the start, not only once its Live Activity is up.
    @ViewBuilder
    private var hint: some View {
        let secondary = AppColors.textSecondary(for: colorScheme)

        if followsVoice {
            FollowVoiceButton(voice: voice, isOn: $followsVoice, isWaiting: !hasHeardReader, screen: "cards")
        } else if isFollowVoiceEnabled {
            // Follow Me AI's switch, with the Lock Screen's note beside it
            // or, without the room, below it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    FollowVoiceButton(voice: voice, isOn: $followsVoice, screen: "cards")
                    lockScreenHint
                }
                VStack(spacing: 4) {
                    FollowVoiceButton(voice: voice, isOn: $followsVoice, screen: "cards")
                    lockScreenHint
                }
            }
        } else if session.isOnLockScreen || settings.cards.showOnLockScreen {
            lockScreenHint
        } else if !session.isFinished {
            Text("Swipe to turn the card")
                .font(.footnote)
                .foregroundStyle(secondary)
                .frame(minHeight: 44)
        }
    }

    /// Whether the deck is on the Lock Screen too, opening how that works.
    @ViewBuilder
    private var lockScreenHint: some View {
        let secondary = AppColors.textSecondary(for: colorScheme)
        let unavailable = session.lockScreenUnavailable && !session.isOnLockScreen

        if session.isOnLockScreen || settings.cards.showOnLockScreen {
            Button {
                AnalyticsEvents.logButtonClick("cards_lock_screen_help", screen: "cards")
                showingLockScreenHelp = true
            } label: {
                Label(unavailable ? "Enable Lock Screen cards" : "Also on Lock Screen",
                      systemImage: unavailable ? "lock.slash" : "lock.fill")
                    .font(.footnote)
                    .foregroundStyle(secondary)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows Lock Screen instructions")
        }
    }

    // MARK: - Follow Me AI

    /// Where the voice reached in the deck's words, and the card it showed.
    private struct VoicePlace {
        var character: Double
        var card: Int
    }

    /// Pause and Play while Follow Me AI is on, between Back and Next,
    /// glowing to say so. They stop and start listening.
    private var voicePlayButton: some View {
        Button {
            AnalyticsEvents.logButtonClick(voice.isListening ? "cards_follow_voice_stop" : "cards_follow_voice_listen",
                                           screen: "cards")
            if voice.isListening { voice.stop() } else { listen() }
        } label: {
            Image(systemName: voice.isListening ? "pause.fill" : "play.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(AppColors.purple(for: colorScheme))
                .frame(width: 52, height: 52)
                .readerControlSurface(in: Circle(), camera: showingCamera)
                .aiGlow()
                .contentShape(Circle())
        }
        .accessibilityLabel(voice.isListening ? "Pause" : "Play")
    }

    /// Hand the turning of cards to the reader's voice, and start listening.
    private func startFollowingVoice() {
        hasHeardReader = false
        voicePlace = nil
        voice.readingCharacter = { readingCharacter }
        voice.onProgress = { character in voiceReached(character) }
        listen()
    }

    private func listen() {
        let deck = SpokenDeck(cards: session.cards)
        spokenDeck = deck
        Task { await voice.start(text: deck.text) }
    }

    /// Where the reader is in the deck's words: where the voice last was, on
    /// the card it turned to, or else the start of the card turned to by hand.
    private var readingCharacter: Double {
        guard let spokenDeck else { return 0 }
        if let voicePlace, voicePlace.card == session.index { return voicePlace.character }
        return spokenDeck.start(ofCard: session.index)
    }

    /// The voice moved on to `character` in the deck's words: show its card.
    private func voiceReached(_ character: Double) {
        guard let spokenDeck, spokenDeck.count == session.cards.count else { return }
        hasHeardReader = true
        endOfCardTurn?.cancel()
        endOfCardTurn = nil
        let card = spokenDeck.card(at: character)
        voicePlace = VoicePlace(character: character, card: card)
        guard card != session.index else {
            // The last word or two of a card are often missed or misheard,
            // most of all as the reader slows down at its end, and the next
            // card's words can't be heard until it's showing. A pause there
            // finishes the card.
            if spokenDeck.wordsLeft(onCard: card, from: character) <= Self.wordsLeftToTurn {
                turnAfterPause(from: card)
            }
            return
        }
        Analytics.logEvent(card > session.index ? "cards_next" : "cards_previous", parameters: ["source": "voice"])
        withAnimation(animation) { session.show(cardAt: card) }
    }

    /// Words a card can still have unheard when the reader pauses, and be done.
    private static let wordsLeftToTurn = 2
    private static let endOfCardPause = Duration.seconds(1)

    /// Shows the card after `card`, unless the voice moves on, listening
    /// stops, or the reader turns the card first.
    private func turnAfterPause(from card: Int) {
        endOfCardTurn = Task { @MainActor in
            try? await Task.sleep(for: Self.endOfCardPause)
            guard !Task.isCancelled, voice.isListening, session.index == card else { return }
            Analytics.logEvent("cards_next", parameters: ["source": "voice_pause"])
            withAnimation(animation) { session.show(cardAt: card + 1) }
        }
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

    // MARK: - Controls

    /// A stable back control and a wider primary action, within thumb reach.
    /// With Follow Me AI on, its Play and Pause sit between them, and the
    /// two share the rest of the row evenly, so it stays in the middle.
    private var controls: some View {
        HStack(spacing: 12) {
            Button(action: {
                AnalyticsEvents.logButtonClick("previous_card", screen: "cards")
                withAnimation(animation) { session.previous() }
            }) {
                Label("Back", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: followsVoice ? .infinity : nil)
                    .frame(height: 52)
                    .readerControlSurface(in: Capsule(), camera: showingCamera)
            }
            .disabled(session.index == 0)
            .opacity(session.index == 0 ? 0.4 : 1)
            .accessibilityLabel("Previous Card")

            if followsVoice {
                voicePlayButton
            }

            Button(action: {
                if session.isFinished {
                    AnalyticsEvents.logButtonClick("restart_cards", screen: "cards")
                    withAnimation(animation) { session.restart() }
                } else {
                    AnalyticsEvents.logButtonClick("next_card", screen: "cards")
                    withAnimation(animation) { session.next() }
                }
            }) {
                HStack(spacing: 8) {
                    Text(nextLabel)
                    Image(systemName: session.isFinished ? "arrow.counterclockwise" :
                            (session.index == session.cards.count - 1 ? "checkmark" : "arrow.right"))
                }
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Capsule().fill(AppColors.textPrimary(for: colorScheme)))
            }
            .accessibilityLabel(nextLabel)
        }
    }
}

/// Where the deck is, a dot a card. A long deck shows the dots around the
/// card on top, the ones at either edge shrunk to say there are more.
private struct PageDots: View {
    let count: Int
    let index: Int
    let colorScheme: ColorScheme

    private static let maxVisible = 9
    private static let size: CGFloat = 7

    var body: some View {
        let window = visibleRange
        HStack(spacing: 8) {
            ForEach(window, id: \.self) { dot in
                Capsule()
                    .fill(color(for: dot))
                    .frame(width: dot == index ? 20 : Self.size, height: Self.size)
                    .scaleEffect(scale(for: dot, in: window))
            }
        }
        .frame(height: Self.size)
        .animation(.easeInOut(duration: 0.2), value: index)
    }

    private var visibleRange: Range<Int> {
        guard count > Self.maxVisible else { return 0..<count }
        let start = min(max(index - Self.maxVisible / 2, 0), count - Self.maxVisible)
        return start..<(start + Self.maxVisible)
    }

    /// The active position has both a distinct shape and stronger contrast.
    private func color(for dot: Int) -> Color {
        dot == index || index >= count
            ? AppColors.textPrimary(for: colorScheme)
            : AppColors.textSecondary(for: colorScheme).opacity(0.35)
    }

    private func scale(for dot: Int, in window: Range<Int>) -> CGFloat {
        let moreBefore = window.lowerBound > 0 && dot == window.lowerBound
        let moreAfter = window.upperBound < count && dot == window.upperBound - 1
        return moreBefore || moreAfter ? 0.55 : 1
    }
}

/// One card of the deck, without its words.
private struct CueCardBack: View {
    let colorScheme: ColorScheme
    var camera = false

    static func color(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(white: 0.11) : Color.white
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CueCardFace.cornerRadius, style: .continuous)
        shape
            .fill(Self.color(for: colorScheme))
            .overlay(shape.stroke(AppColors.textPrimary(for: colorScheme).opacity(camera ? 0.18 : 0.08), lineWidth: 0.5))
            .shadow(color: .black.opacity(camera ? 0 : (colorScheme == .dark ? 0.16 : 0.04)), radius: 12, y: 4)
    }
}

/// The words on one card of the deck, cues drawn in their color, and its
/// images, drawn over its `CueCardBack`.
private struct CueCardFace: View {
    let card: String
    let cueColor: CueColor
    let fontSize: CGFloat
    let colorScheme: ColorScheme

    static let cornerRadius: CGFloat = 22
    private static let padding: CGFloat = 24

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(CardBlock.blocks(for: card).enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .text(let runs):
                            text(runs)
                        case .image(let name):
                            // An image on its own fills the card.
                            ScriptImageView(name: name)
                                .frame(maxHeight: max(geometry.size.height - Self.padding * 2, 0))
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Self.padding)
            }
            .scrollEdgeFade(length: Self.padding, insetContent: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
    }

    private func text(_ runs: [CueCardRun]) -> some View {
        runs.text(primary: AppColors.textPrimary(for: colorScheme), cue: cueColor.color(for: colorScheme),
                  cueFont: .system(size: fontSize * 0.82, weight: .semibold))
            .font(.system(size: fontSize, weight: .medium))
            .lineSpacing(runs.hasWideScript ? WideScript.lineSpacing(ofSize: fontSize) : 6)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One stretch of a card as the app draws it: words, or an image.
private enum CardBlock {
    case text([CueCardRun])
    /// The image's file name
    case image(String)

    /// A card's words broken around its images, each image a block of its
    /// own however it was written.
    static func blocks(for card: String) -> [CardBlock] {
        let nsCard = card as NSString
        var blocks: [CardBlock] = []
        var start = 0

        func appendText(upTo end: Int) {
            let text = nsCard.substring(with: NSRange(location: start, length: end - start))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.text(CueCards.runs(for: text))) }
        }

        for match in TeleprompterParser.imageMatches(in: card) {
            appendText(upTo: match.range.location)
            blocks.append(.image(match.name))
            start = NSMaxRange(match.range)
        }
        appendText(upTo: nsCard.length)
        return blocks
    }
}
