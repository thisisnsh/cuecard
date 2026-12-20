import SwiftUI
import StoreKit
import PhotosUI
import FirebaseAnalytics
import FirebaseCrashlytics

/// The editor, opened from the library on one script: written in its mode,
/// played from here, and saved back to the library.
struct HomeView: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) var colorScheme
    @State private var showingSettings = false
    @State private var walkthrough = Walkthrough()
    @State private var showingHelp = false
    @State private var showingTeleprompter = false
    @State private var showingCards = false
    /// The cards showing were opened from the watch, not from the editor.
    @State private var cardsOpenedOnWatch = false
    @State private var showingTimer = false
    @State private var showingVersions = false
    @State private var showingTakes = false
    @State private var showingSaveDialog = false
    @State private var saveNoteTitle = ""
    @State private var showingSaveAsNew = false
    @State private var saveAsNewTitle = ""
    @State private var showingRename = false
    @State private var renameTitle = ""
    @State private var showingImagePicker = false
    @State private var pickedImages: [PhotosPickerItem] = []
    /// Brief confirmation after the Save action, in the status at the bottom.
    @State private var showsSaved = false
    @State private var savedTask: Task<Void, Never>?
    @State private var errorMessage: String?
    @State private var isEditorFocused = false
    @StateObject private var editorController = CueEditorController()
    /// Suggestions from the on-device model, while they're open.
    @StateObject private var review = ScriptReview()
    /// Why Suggestions can't help yet, once its button has been tapped.
    @State private var suggestionsUnavailable: String?
    /// Measured so every line stays clear of the controls, including larger text.
    @State private var bottomControlsHeight: CGFloat = 128
    /// Cards are being picked to remove together.
    @State private var isSelectingCards = false
    @State private var selectedCards: Set<UUID> = []
    @State private var confirmingCardRemoval = false
    /// Cards moved, last at the end, to undo from the options.
    @State private var cardMoves: [CardMove] = []
    /// The strip at the bottom edge, home indicator and all, where the
    /// script's status sits below the controls.
    @State private var bottomEdgeHeight: CGFloat = 0
    /// A use of an AI feature to ask the reader about.
    @State private var aiExperience: AIExperience?
    /// What Suggestions AI is doing shows over the controls; how to take a
    /// suggestion only for a few seconds.
    @State private var showsSuggestionsStatus = true
    @ObservedObject private var watch = WatchSessionService.shared
    @ObservedObject private var cardsSession = CueCardsSession.shared
    @StateObject private var takes = TakesLibrary()
    @Namespace private var takesTransition
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.requestReview) private var requestReview

    /// How far the editor reaches up under the top bar: to its middle, so the
    /// script fades out from there down, as gently as it does at the bottom.
    private static let editorTopOverlap: CGFloat = 22
    /// The most characters of the title the status line shows.
    private static let footerTitleLimit = 20

    private var hasNotes: Bool {
        !settingsService.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isCardsMode: Bool { settingsService.settings.scriptMode == .cards }

    /// The walkthrough is on the buttons above the keyboard: they're shown
    /// without it, in place of the controls.
    private var isShowingCueBar: Bool { walkthrough.spot?.isOnCueBar == true }

    /// The open note has older versions to go back to.
    private var hasVersionHistory: Bool {
        guard let id = settingsService.currentNoteId else { return false }
        return (settingsService.versionCounts[id] ?? 1) > 1
    }

    /// The script's title, or what it is while it has none, at the start of
    /// the status at the bottom edge. A saved one opens to be renamed.
    @ViewBuilder
    private var titleControl: some View {
        let mode = settingsService.settings.scriptMode
        let note = settingsService.currentNote
        let title = note?.title
            ?? (mode == .cards ? String(localized: "New Deck") : String(localized: "New Script"))
        // Kept short, so the version beside it always has room.
        let shown = title.count > Self.footerTitleLimit
            ? title.prefix(Self.footerTitleLimit).trimmingCharacters(in: .whitespaces) + "…"
            : title
        let label = Text(verbatim: shown)
            .lineLimit(1)
            .truncationMode(.tail)

        if let note {
            Button {
                AnalyticsEvents.logButtonClick("rename_note", screen: "home")
                isEditorFocused = false
                renameTitle = note.title
                showingRename = true
            } label: {
                label
                    .frame(minHeight: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityHint(String(localized: "Renames the script"))
        } else {
            label
        }
    }

    private func showCardsOpenedOnWatch() {
        guard scenePhase == .active, !cardsSession.cards.isEmpty, !showingCards,
              !showingTeleprompter, !showingSettings, !showingHelp,
              !showingTimer, !showingTakes else { return }
        walkthrough.end()
        cardsOpenedOnWatch = true
        showingCards = true
    }

    /// Ask for a review once the teleprompter has closed and the user is back on a
    /// calm screen. The delay lets the full-screen dismissal finish first, so the
    /// system alert doesn't land on top of an animating view.
    private func requestReviewIfEarned() {
        guard ReviewPromptService.shared.shouldRequestReview else { return }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            ReviewPromptService.shared.logReviewRequested()
            requestReview()
        }
    }

    /// The timer's length, or that none is set, with its clock drawn in the
    /// color it starts in. Opens the timer sheet. Gone while the mode's timer
    /// is turned off in Settings.
    @ViewBuilder
    private var timerControl: some View {
        if hasNotes && settingsService.settings.activeShowsTimer {
            let settings = settingsService.settings
            let duration = settings.activeTimerMinutes * 60 + settings.activeTimerSeconds
            Button {
                AnalyticsEvents.logButtonClick("set_timer", screen: "home")
                isEditorFocused = false
                showingTimer = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "timer")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(duration > 0
                            ? settings.theme.shown(in: colorScheme).normal.color
                            : AppColors.textSecondary(for: colorScheme))
                    Text(duration > 0 ? TimerSheet.format(duration) : String(localized: "No Timer"))
                        .font(.theme(.subheadline).weight(.semibold).monospacedDigit())
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                }
                .padding(.horizontal, 16)
                .frame(height: 52)
                .fixedSize(horizontal: true, vertical: false)
                .glassedEffect(in: Capsule())
                .shadow(color: Color.black.opacity(0.1), radius: 10)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(duration > 0 ? "Timer, \(TimerSheet.format(duration))" : "Timer, not set")
            .walkthroughSpot(.timer, in: walkthrough)
        } else if !hasNotes {
            Button(action: {
                AnalyticsEvents.logButtonClick("add_sample_text", screen: "home")
                settingsService.addSampleText()
            }) {
                Text("Add Sample Text")
                    .font(.theme(.subheadline).weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .glassedEffect(in: Capsule())
            }
            .walkthroughSpot(.sampleText, in: walkthrough)
        }
    }

    /// Back from the teleprompter: anything recorded while it was open is a
    /// take now. After Voice Control, the reader is asked how it went —
    /// in place of the review prompt, so it's one question at a time.
    private func teleprompterDidClose() {
        takes.reload()
        if let metrics = VoiceFeedback.shared.pending {
            VoiceFeedback.shared.pending = nil
            aiExperience = .voice(metrics)
        } else {
            requestReviewIfEarned()
        }
    }

    /// Back from the cards: anything recorded is a take now. After Follow
    /// Me AI, the reader is asked how it went.
    private func cardsDidClose() {
        takes.reload()
        if let metrics = VoiceFeedback.shared.pending {
            VoiceFeedback.shared.pending = nil
            aiExperience = .voice(metrics)
        }
    }

    /// Suggestions from Apple's on-device model, for a script being written for
    /// the teleprompter. Not shown where this iPhone has no model to ask.
    private var showsSuggestions: Bool {
        hasNotes && OnDeviceModelAvailability.current != .unsupported
    }

    @ViewBuilder
    private var suggestionsControl: some View {
        let availability = OnDeviceModelAvailability.current
        if showsSuggestions {
            SuggestionsButton(colorScheme: colorScheme, isOn: review.isActive) {
                if review.isActive {
                    AnalyticsEvents.logButtonClick(review.isRunning ? "suggestions_stop" : "suggestions_done",
                                                   screen: "home", parameters: ["left": review.suggestions.count])
                    review.finish()
                    return
                }
                AnalyticsEvents.logButtonClick("suggestions", screen: "home")
                isEditorFocused = false
                if case .unavailable(let reason) = availability {
                    suggestionsUnavailable = reason
                } else if isCardsMode {
                    startDeckReview()
                } else {
                    review.start(script: settingsService.notes)
                }
            }
            .walkthroughSpot(.suggestions, in: walkthrough)
            .transition(.scale.combined(with: .opacity))
        }
    }

    /// Review the deck as the cards editor writes it, so where each card
    /// starts in the script is where the editor puts it. A deck written
    /// some other way — imported, say — is brought to that form first;
    /// its cards stay the same.
    private func startDeckReview() {
        let deck = CueCards.script(for: CueCards.editableCards(in: settingsService.notes))
        if deck != settingsService.notes { settingsService.notes = deck }
        review.start(script: deck, cardLimit: settingsService.settings.cards.characterLimit)
    }

    /// Put an accepted suggestion into the script. The editor makes the
    /// same change in place, so it stays where it's scrolled to.
    private func applySuggestion(_ edit: (range: NSRange, replacement: String)) {
        settingsService.notes = (settingsService.notes as NSString)
            .replacingCharacters(in: edit.range, with: edit.replacement)
    }

    /// The suggestions being reviewed, for the editor to show, and what a
    /// tap on one does.
    private var suggestionMarks: SuggestionMarks? {
        guard review.isActive else { return nil }
        return SuggestionMarks(
            suggestions: review.suggestions,
            focused: review.focusedID,
            onFocus: { review.focusedID = $0 },
            onUnfocus: { if review.focusedID == $0 { review.focusedID = nil } },
            onAccept: { id in
                if let edit = review.accept(id) { applySuggestion(edit) }
            },
            onReject: { review.reject($0) }
        )
    }

    /// The videos recorded while the teleprompter or cards were open on the script. Once
    /// it has been, and before Photos can be read, a button to go find them.
    @ViewBuilder
    private var takesControl: some View {
        if hasTakes {
            Button {
                AnalyticsEvents.logButtonClick("takes", screen: "home")
                isEditorFocused = false
                showingTakes = true
            } label: {
                TakesIcon(count: takes.takes.count, colorScheme: colorScheme, transition: takesTransition)
            }
            .buttonStyle(.plain)
            .walkthroughSpot(.takes, in: walkthrough)
            .transition(.scale.combined(with: .opacity))
        }
    }

    /// Save to the open note, or ask for a title if the script isn't one yet.
    /// `button` says which of the save buttons was used.
    private func save(from button: String) {
        AnalyticsEvents.logButtonClick(button, screen: "home")
        if settingsService.currentNoteId != nil {
            if settingsService.saveChangesToCurrentNote() {
                flashSaved()
            } else {
                errorMessage = String(localized: "Your note couldn't be saved. Try again.")
            }
        } else {
            saveNoteTitle = ""
            showingSaveDialog = true
        }
    }

    private func flashSaved() {
        showsSaved = true
        savedTask?.cancel()
        savedTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            showsSaved = false
        }
    }

    /// Keep what's written as a script of its own, named to start with after
    /// the one open, which stays as it was last saved.
    private func beginSaveAsNew() {
        AnalyticsEvents.logButtonClick("save_as_new_menu", screen: "home")
        isEditorFocused = false
        saveAsNewTitle = settingsService.currentNote.map {
            SavedNote.limitedTitle(String(localized: "\($0.title) Copy", comment: "Title of a duplicated script"))
        } ?? ""
        showingSaveAsNew = true
    }

    /// The script's title, whether it has changes to save, and the saved
    /// one's version, in small text on one line at the bottom edge, below the
    /// controls, so they don't move up for it. The title is cut short after
    /// 20 characters. "Saved" for a moment after saving. The
    /// title opens to be renamed, the version its history.
    private var statusFooter: some View {
        let isUnsaved = settingsService.hasUnsavedChanges
        let state: String? = isUnsaved ? String(localized: "Unsaved")
            : showsSaved ? String(localized: "Saved") : nil
        let version = settingsService.currentNoteId.map {
            String(localized: "Version \(settingsService.versionCounts[$0] ?? 1)")
        }
        let details = [state, version].compactMap { $0 }.joined(separator: " · ")

        return HStack(spacing: 0) {
            titleControl
            if !details.isEmpty {
                Button {
                    AnalyticsEvents.logButtonClick("version_history_footer", screen: "home")
                    isEditorFocused = false
                    showingVersions = true
                } label: {
                    Text(verbatim: " · \(details)")
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minHeight: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(version == nil)
                .accessibilityLabel(details)
                .accessibilityHint(version == nil ? "" : String(localized: "Opens Version History"))
            }
        }
        .font(.theme(.caption2))
        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        .walkthroughSpot(.status, in: walkthrough)
        .padding(.horizontal, 24)
        .frame(minHeight: 22)
        .animation(.easeInOut(duration: 0.2), value: details)
    }

    /// Save, at the top beside the settings, while there are changes to save.
    @ToolbarContentBuilder
    private var saveToolbarItem: some ToolbarContent {
        // Picking cards, the button to remove them takes its place.
        if settingsService.hasUnsavedChanges && !isSelectingCards {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isEditorFocused = false
                    save(from: "save_note_top")
                } label: {
                    Text("Save")
                        .font(.theme(.subheadline).weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .padding(.horizontal, 6)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Saves your changes")
                .walkthroughSpot(.save, in: walkthrough)
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }
    }

    /// Remove, on its own beside the options, while cards are being picked.
    @ToolbarContentBuilder
    private var removeCardsToolbarItem: some ToolbarContent {
        if isSelectingCards {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    AnalyticsEvents.logButtonClick("remove_selected_cards_top", screen: "home")
                    confirmingCardRemoval = true
                } label: {
                    Image(systemName: "trash")
                        .headerSymbol()
                        .foregroundStyle(AppColors.red(for: colorScheme))
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .disabled(selectedCards.isEmpty)
                .opacity(selectedCards.isEmpty ? 0.4 : 1)
                .accessibilityLabel("Remove Cards")
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
        }
    }

    /// Drop a `[cue]` in at the caret with its text selected, so the user can
    /// type the cue over it without hunting for their place.
    private func insertCue() {
        AnalyticsEvents.logButtonClick("insert_cue", screen: "home")
        editorController.insertCue()
    }

    /// Start a new card at the caret, with whatever was after it.
    private func splitCard() {
        AnalyticsEvents.logButtonClick("split_card", screen: "home")
        editorController.splitCard()
    }

    /// Put the last card moved back, while nothing has been written since.
    @ViewBuilder
    private var undoMoveButton: some View {
        if isCardsMode, suggestionMarks == nil, !isSelectingCards,
           let move = cardMoves.last, move.after == settingsService.notes {
            Button {
                AnalyticsEvents.logButtonClick("undo_move_card", screen: "home")
                isEditorFocused = false
                cardMoves.removeLast()
                settingsService.notes = move.before
            } label: {
                Label("Undo Move", systemImage: "arrow.uturn.backward")
            }
        }
    }

    /// Mark the caret's spot as an anchor the teleprompter can jump to.
    private func insertAnchor() {
        AnalyticsEvents.logButtonClick("insert_anchor", screen: "home")
        editorController.insertAnchor()
    }

    /// Bold or italicize the selection, or the word at the caret.
    private func format(_ style: EmphasisStyle) {
        AnalyticsEvents.logButtonClick(style == .bold ? "format_bold" : "format_italic", screen: "home")
        editorController.toggle(style)
    }

    /// Keep the images picked from the library and place them at the caret.
    private func addPickedImages() {
        let items = pickedImages
        guard !items.isEmpty else { return }
        pickedImages = []
        editorController.beginAddingImages()
        Task {
            var names: [String] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let name = await Task.detached(operation: { ScriptImages.add(data) }).value else { continue }
                names.append(name)
            }
            if names.count < items.count {
                errorMessage = String(localized: "An image couldn't be added. Try again.")
            }
            editorController.insertImages(names)
        }
    }

    /// What floats over the bottom of the script: the cue bar while writing,
    /// the timer and Play otherwise, with what Suggestions AI is doing above
    /// them while it's on.
    @ViewBuilder
    private var bottomControls: some View {
        if isEditorFocused || isShowingCueBar {
            CueBar(
                colorScheme: colorScheme,
                onAddCue: insertCue,
                // Anchors are for jumping through the teleprompter;
                // cards are turned one at a time.
                onAddAnchor: isCardsMode ? nil : insertAnchor,
                onAddCard: isCardsMode ? splitCard : nil,
                onAddImage: {
                    AnalyticsEvents.logButtonClick("insert_image", screen: "home")
                    showingImagePicker = true
                },
                onFormat: format,
                onDismissKeyboard: {
                    AnalyticsEvents.logButtonClick("hide_keyboard", screen: "home")
                    isEditorFocused = false
                },
                walkthrough: walkthrough
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            VStack(spacing: 10) {
                if review.isActive && showsSuggestionsStatus {
                    SuggestionsStatus(review: review, colorScheme: colorScheme)
                        // Clear of the buttons' glass below.
                        .padding(.bottom, 6)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
                if hasNotes && !showsSuggestions {
                    // Without Suggestions AI, the timer has the left to itself,
                    // and Takes and Play are on the right.
                    HStack(spacing: 12) {
                        timerControl
                        Spacer(minLength: 0)
                        takesControl
                        startButton
                    }
                } else if hasNotes {
                    // Suggestions AI on the left; Takes, the timer and Play on
                    // the right, the timer beside Play. With no room for them
                    // on one line, Takes stacks over the timer.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            suggestionsControl
                            Spacer(minLength: 0)
                            takesControl
                            timerControl
                            startButton
                        }
                        HStack(alignment: .bottom, spacing: 12) {
                            suggestionsControl
                            Spacer(minLength: 0)
                            VStack(alignment: .trailing, spacing: 12) {
                                takesControl
                                timerControl
                            }
                            startButton
                        }
                    }
                } else {
                    timerControl
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            // Where there's no strip at the bottom edge for the status, room
            // is left for it here.
            .padding(.bottom, bottomEdgeHeight < 20 ? 30 : 12)
        }
    }

    private var hasTakes: Bool {
        !takes.takes.isEmpty || (takes.hasSessions && (takes.status == .notDetermined || takes.status == .limited))
    }

    private var startButton: some View {
        Button {
            isEditorFocused = false
            if isCardsMode {
                AnalyticsEvents.logButtonClick("start_cards", screen: "home")
                cardsOpenedOnWatch = false
                showingCards = true
            } else {
                AnalyticsEvents.logButtonClick("start_teleprompter", screen: "home")
                showingTeleprompter = true
            }
        } label: {
            Image(systemName: "play.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(colorScheme == .dark ? .black : .white)
                .frame(width: 52, height: 52)
                .background(Circle().fill(AppColors.green(for: colorScheme)))
                .glassedEffect(in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(isCardsMode ? CueCards.cards(in: settingsService.notes).isEmpty : !hasNotes)
        .opacity(hasNotes ? 1 : 0.4)
        .accessibilityLabel(isCardsMode ? "Open Cards" : "Start Teleprompter")
        .walkthroughSpot(.play, in: walkthrough)
    }

    var body: some View {
        handlingSuggestions(home)
            .sheet(isPresented: Binding(
                get: { aiExperience != nil },
                set: { if !$0 { aiExperience = nil } }
            )) {
                if let aiExperience {
                    AIFeedbackSheet(experience: aiExperience)
                }
            }
    }

    /// What the suggestions need from the screen around them, kept apart from
    /// the rest of it, which is already as much as the compiler takes at once.
    private func handlingSuggestions(_ content: some View) -> some View {
        content
            .animation(.easeInOut(duration: 0.25), value: review.isActive)
            // Anything but an accepted suggestion changing the script — another
            // note opened — leaves the suggestions pointing at the wrong words.
            .onChange(of: settingsService.notes) {
                review.scriptDidChange(to: settingsService.notes)
            }
            .onChange(of: isCardsMode) {
                review.end()
            }
            // Once the script's read, how to take a suggestion shows for a
            // few seconds, then goes, so it isn't mistaken for something to
            // tap. "No suggestions" stays until they're turned off.
            .task(id: review.isActive && !review.isRunning) {
                showsSuggestionsStatus = true
                guard review.isActive, !review.isRunning, !review.suggestions.isEmpty else { return }
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.25)) { showsSuggestionsStatus = false }
            }
            // A review seen through: ask how it went.
            .onChange(of: review.finished) {
                guard let finished = review.finished else { return }
                review.finished = nil
                aiExperience = .suggestions(finished)
            }
            .alert("Suggestions AI", isPresented: Binding(
                get: { suggestionsUnavailable != nil || review.errorMessage != nil },
                set: { if !$0 { suggestionsUnavailable = nil; review.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {
                    AnalyticsEvents.logButtonClick("suggestions_alert_ok", screen: "home")
                }
            } message: {
                Text(suggestionsUnavailable ?? review.errorMessage ?? "")
            }
    }

    private var home: some View {
        ZStack {
            // Background - matches TeleprompterView
            AppColors.background(for: colorScheme)
                .ignoresSafeArea()

            Group {
                if isCardsMode {
                    CardsEditorView(
                        text: $settingsService.notes,
                        isFocused: $isEditorFocused,
                        controller: editorController,
                        theme: settingsService.settings.theme,
                        colorScheme: colorScheme,
                        fontSize: CGFloat(settingsService.settings.cards.editorFontSize),
                        cardLimit: settingsService.settings.cards.characterLimit,
                        bottomInset: isEditorFocused ? CueBar.height
                            : bottomControlsHeight,
                        topOverlap: Self.editorTopOverlap,
                        suggestionMarks: suggestionMarks,
                        split: settingsService.settings.cards.split,
                        moves: $cardMoves,
                        isSelecting: $isSelectingCards,
                        selection: $selectedCards,
                        confirmingRemoval: $confirmingCardRemoval,
                        walkthrough: walkthrough
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // Notes editor
                    NotesEditorView(
                        text: $settingsService.notes,
                        isFocused: $isEditorFocused,
                        controller: editorController,
                        theme: settingsService.settings.theme,
                        colorScheme: colorScheme,
                        fontSize: CGFloat(settingsService.settings.editorFontSize),
                        keyboardOverlayHeight: CueBar.height,
                        restingOverlayHeight: bottomControlsHeight,
                        topOverlap: Self.editorTopOverlap,
                        suggestionMarks: suggestionMarks
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // The editor makes its own room for the keyboard, as scroll
                    // inset. SwiftUI's avoidance would resize it instead, and the
                    // gap it leaves behind on dismissal cuts the script off.
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    // Its first lines, as the whole of it fills the screen.
                    .overlay(alignment: .top) {
                        Color.clear
                            .frame(height: 150)
                            .walkthroughSpot(.script, in: walkthrough)
                            .padding(.horizontal, 14)
                            .padding(.top, 10)
                            .allowsHitTesting(false)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            // Picking cards, the editor's own buttons take their place.
            if !isSelectingCards {
                bottomControls
                    .frame(maxWidth: 680)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if !isEditorFocused && !isShowingCueBar { bottomControlsHeight = height }
                    }
            }
        }
        .overlay(alignment: .bottom) {
            if !isEditorFocused && !isSelectingCards && !isShowingCueBar {
                statusFooter
                    .frame(height: max(bottomEdgeHeight, 24), alignment: .top)
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(.opacity)
            }
        }
        .background {
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { height in
                    bottomEdgeHeight = height
                }
        }
        .animation(.easeInOut(duration: 0.2), value: settingsService.hasUnsavedChanges)
        .animation(.easeInOut(duration: 0.2), value: isEditorFocused)
        .animation(.easeInOut(duration: 0.2), value: isShowingCueBar)
        .animation(.easeInOut(duration: 0.2), value: isSelectingCards)
        .onChange(of: isCardsMode) { isSelectingCards = false }
        .navigationBarTitleDisplayMode(.inline)
        // No bar background: the script's fade shows through its lower half.
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar { toolbar }
        .helpSheet(for: .writing(settingsService.settings.scriptMode), isPresented: $showingHelp)
        .sheet(isPresented: $showingSettings, onDismiss: walkthrough.resume) {
            SettingsView(page: .editor(settingsService.settings.scriptMode), focus: walkthrough.settingsToShow)
                // Passed on by hand here and below: opened from a menu, a sheet
                // can come up without the editor's environment objects.
                .environmentObject(settingsService)
        }
        .sheet(isPresented: $showingVersions) {
            if let id = settingsService.currentNoteId {
                NoteVersionsView(noteID: id)
                    .environmentObject(settingsService)
            }
        }
        .sheet(isPresented: $showingTimer) {
            TimerSheet()
                .environmentObject(settingsService)
        }
        .sheet(isPresented: $showingTakes) {
            TakesView(library: takes)
                .zoomsFromTakes(in: takesTransition)
        }
        .photosPicker(isPresented: $showingImagePicker, selection: $pickedImages,
                      maxSelectionCount: 10, matching: .images)
        .onChange(of: pickedImages) {
            addPickedImages()
        }
        .modifier(EditorAlerts(editor: self))
        .fullScreenCover(isPresented: $showingTeleprompter, onDismiss: teleprompterDidClose) {
            TeleprompterView(content: TeleprompterParser.parseNotes(settingsService.notes))
                // Passed on by hand: as an iPad app on a Mac, a full screen
                // cover doesn't inherit environment objects.
                .environmentObject(settingsService)
        }
        .fullScreenCover(isPresented: $showingCards, onDismiss: cardsDidClose) {
            CueCardsView(cards: cardsOpenedOnWatch ? nil : CueCards.cards(in: settingsService.notes),
                         title: cardsOpenedOnWatch ? cardsSession.title
                            : settingsService.currentNote?.title ?? String(localized: "Cards"),
                         deckID: cardsOpenedOnWatch ? cardsSession.deckID : settingsService.currentNoteId)
                .environmentObject(settingsService)
        }
        // A deck opened from the watch comes up here too, if nothing else is.
        .onChange(of: cardsSession.sessionID) {
            showCardsOpenedOnWatch()
        }
        .onChange(of: scenePhase) {
            showCardsOpenedOnWatch()
            if scenePhase == .active { takes.reload() }
        }
        .onChange(of: settingsService.currentScriptID) {
            isSelectingCards = false
            cardMoves = []
            takes.load(scriptID: settingsService.currentScriptID)
        }
        .onAppear {
            takes.load(scriptID: settingsService.currentScriptID)
            showCardsOpenedOnWatch()
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: "home",
                AnalyticsParameterScreenClass: "HomeView"
            ])
        }
        .onDisappear { walkthrough.end() }
    }

    /// Save, when there are changes, or Remove, while picking cards, then the
    /// options, settings and help.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        saveToolbarItem
        removeCardsToolbarItem

        // One item, so the ••• and gear sit closer than separate items'
        // buttons do.
        ToolbarItem(placement: .topBarTrailing) {
            HStack(spacing: 0) {
                Menu {
                    Button {
                        save(from: "save_note_menu")
                    } label: {
                        Label("Save", systemImage: "square.and.arrow.down")
                    }
                    .disabled(!settingsService.hasUnsavedChanges)
                    // With no saved script open, Save asks for a title already.
                    if settingsService.currentNoteId != nil {
                        Button(action: beginSaveAsNew) {
                            Label("Save as New", systemImage: "plus.square.on.square")
                        }
                        .disabled(!hasNotes)
                    }
                    if isCardsMode, hasNotes, suggestionMarks == nil {
                        Button {
                            AnalyticsEvents.logButtonClick("select_cards", screen: "home")
                            isEditorFocused = false
                            isSelectingCards = true
                        } label: {
                            Label("Select Cards", systemImage: "checkmark.circle")
                        }
                    }
                    undoMoveButton
                    if hasVersionHistory {
                        Button {
                            AnalyticsEvents.logButtonClick("version_history_menu", screen: "home")
                            isEditorFocused = false
                            showingVersions = true
                        } label: {
                            Label("Version History", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    if watch.isWatchAppInstalled, let note = settingsService.currentNote {
                        let isOnWatch = settingsService.watchNoteIDs.contains(note.id)
                        Divider()
                        Button {
                            AnalyticsEvents.logButtonClick(isOnWatch ? "watch_remove_note" : "watch_add_note",
                                                           screen: "home")
                            settingsService.setOnWatch(!isOnWatch, noteID: note.id)
                        } label: {
                            Label(isOnWatch ? "Remove from Apple Watch" : "Keep on Apple Watch",
                                  systemImage: isOnWatch ? "applewatch.slash" : "applewatch")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .headerSymbol()
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Script Options")
                .simultaneousGesture(TapGesture().onEnded {
                    AnalyticsEvents.logButtonClick("editor_menu", screen: "home")
                })
                .walkthroughSpot(.options, in: walkthrough)

                Button(action: {
                    AnalyticsEvents.logButtonClick("settings", screen: "home")
                    isEditorFocused = false
                    showingSettings = true
                }) {
                    Image(systemName: "gearshape")
                        .headerSymbol()
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Settings")
                .walkthroughSpot(.settings, in: walkthrough)
            }
        }

        WalkthroughToolbarItem(button: walkthroughButton)
    }

    private var walkthroughButton: WalkthroughButton {
        WalkthroughButton(walkthrough: walkthrough, page: HelpPage.writing(settingsService.settings.scriptMode).rawValue,
                          steps: { walkthroughSteps }, onStart: {
            isEditorFocused = false
            isSelectingCards = false
        }) { link in
            switch link {
            case .settings: showingSettings = true
            case .help: showingHelp = true
            }
        }
    }

    /// What the ? walks through: only what the editor is showing now.
    private var walkthroughSteps: [WalkthroughStep] {
        WalkthroughGuide.editor(WalkthroughGuide.Editor(
            mode: settingsService.settings.scriptMode,
            hasText: hasNotes,
            hasCardHandle: CueCards.editableCards(in: settingsService.notes).count > 1 && !review.isActive,
            showsSuggestions: showsSuggestions,
            hasTakes: hasNotes && hasTakes,
            showsTimer: settingsService.settings.activeShowsTimer,
            isUnsaved: settingsService.hasUnsavedChanges
        ))
    }

    /// The editor's alerts, kept apart from the rest of it, which is already
    /// as much as the compiler takes at once.
    private struct EditorAlerts: ViewModifier {
        let editor: HomeView

        private var settingsService: SettingsService { editor.settingsService }

        func body(content: Content) -> some View {
            content
                .alert("Something Went Wrong", isPresented: Binding(
                    get: { editor.errorMessage != nil },
                    set: { if !$0 { editor.errorMessage = nil } }
                )) {
                    Button("OK", role: .cancel) {
                        AnalyticsEvents.logButtonClick("editor_error_ok", screen: "home")
                        editor.errorMessage = nil
                    }
                } message: {
                    Text(editor.errorMessage ?? "")
                }
                .alert("Save Note", isPresented: editor.$showingSaveDialog) {
                    TextField("Note title", text: editor.$saveNoteTitle.limitedToTitle())
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("save_dialog_cancel", screen: "home")
                    }
                    Button("Save") {
                        AnalyticsEvents.logButtonClick("save_dialog_save", screen: "home")
                        let title = editor.saveNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !title.isEmpty {
                            if settingsService.saveCurrentNote(title: title) {
                                editor.flashSaved()
                            } else {
                                editor.errorMessage = String(localized: "Your note couldn't be saved. Try again.")
                            }
                        }
                    }
                } message: {
                    Text("Enter a title for your note")
                }
                .alert("Save as New", isPresented: editor.$showingSaveAsNew) {
                    TextField("Note title", text: editor.$saveAsNewTitle.limitedToTitle())
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("save_as_new_cancel", screen: "home")
                    }
                    Button("Save") {
                        AnalyticsEvents.logButtonClick("save_as_new_save", screen: "home")
                        let title = editor.saveAsNewTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !title.isEmpty {
                            if settingsService.saveCurrentNoteAsNew(title: title) {
                                editor.flashSaved()
                            } else {
                                editor.errorMessage = String(localized: "Your note couldn't be saved. Try again.")
                            }
                        }
                    }
                } message: {
                    Text("Your changes go in a new script. “\(settingsService.currentNote?.title ?? "")” stays as it was last saved.")
                }
                .alert("Rename Script", isPresented: editor.$showingRename) {
                    TextField("Title", text: editor.$renameTitle.limitedToTitle())
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("rename_dialog_cancel", screen: "home")
                    }
                    Button("Rename") {
                        AnalyticsEvents.logButtonClick("rename_dialog_save", screen: "home")
                        let title = editor.renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let id = settingsService.currentNoteId, !title.isEmpty,
                           !settingsService.updateNote(id: id, title: title) {
                            editor.errorMessage = String(localized: "The note couldn't be renamed. Try again.")
                        }
                    }
                }
        }
    }
}

/// Notes editor with live syntax highlighting for [cue] tags
struct NotesEditorView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let controller: CueEditorController
    let theme: AppTheme
    let colorScheme: ColorScheme
    let fontSize: CGFloat
    /// Room the cue bar takes at the bottom while the keyboard is up.
    var keyboardOverlayHeight: CGFloat = 0
    /// Room the home controls take at the bottom once the keyboard has gone.
    var restingOverlayHeight: CGFloat = 0
    /// How far the editor reaches up under the top bar, for the fade to start there.
    var topOverlap: CGFloat = 0
    /// Suggestions being reviewed, shown in the script.
    var suggestionMarks: SuggestionMarks?

    private var topFade: CGFloat { CueTextEditor.edgeFade + topOverlap }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Placeholder
            if text.isEmpty {
                // Set on the editor's own font and insets, so the first line sits
                // exactly where the caret waiting in front of it does.
                Text("Type or paste your script here.\n\nPut reminders in brackets, like [smile] or [pause]. They show in color, so you know not to read them out.",
                     comment: "Shown in an empty script. Keep the brackets around [smile] and [pause]; translate the words inside them.")
                    .font(theme.font.font(ofSize: fontSize))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme).opacity(0.6))
                    .padding(.horizontal, 20)
                    .padding(.top, topFade)
                    .allowsHitTesting(false)
            }

            CueTextEditor(
                text: $text,
                isFocused: $isFocused,
                controller: controller,
                theme: theme,
                colorScheme: colorScheme,
                fontSize: fontSize,
                keyboardOverlayHeight: keyboardOverlayHeight,
                restingOverlayHeight: restingOverlayHeight,
                topInset: topFade,
                suggestionMarks: suggestionMarks
            )
            .padding(.horizontal, 4)
        }
        // Lines arrive and leave through a fade instead of being cut off against
        // the toolbar above and the controls below.
        .scriptEdgeFade(for: colorScheme, top: topFade,
                        bottom: isFocused ? Self.bottomFade : max(Self.bottomFade, restingOverlayHeight))
        .padding(.top, -topOverlap)
    }

    /// The bottom fade reaches up past the floating controls, so a line is gone
    /// before it can pass behind them.
    private static let bottomFade: CGFloat = 72
}

/// A card moved to another place, with the script before and after.
struct CardMove {
    let before: String
    let after: String
}

/// Cards mode's editor: every card its own page, written on separately, with
/// a button below the last one to start another. A swipe removes a card.
///
/// The deck is stored as one script with a separator between cards; the
/// separators are only ever written here, never shown.
struct CardsEditorView: View {
    @Binding var text: String
    @Binding var isFocused: Bool
    let controller: CueEditorController
    let theme: AppTheme
    let colorScheme: ColorScheme
    let fontSize: CGFloat
    /// The characters a card holds before the rest is marked.
    let cardLimit: Int
    /// Room kept clear below the last card for what floats over the list.
    let bottomInset: CGFloat
    /// How far the list reaches up under the top bar, for the fade to start there.
    var topOverlap: CGFloat = 0
    /// Suggestions being reviewed, shown in the cards they're on. The deck
    /// can't be changed meanwhile, other than by taking one.
    var suggestionMarks: SuggestionMarks?
    /// What starts a new card, typed or pasted.
    var split: CardSplit = .manual
    /// Where cards moved are kept, to be put back.
    @Binding var moves: [CardMove]
    /// Cards are being picked, to remove them together. A tap picks a card
    /// instead of writing in it. A long press on a card starts it too.
    @Binding var isSelecting: Bool
    @Binding var selection: Set<UUID>
    /// Set by the Remove button in the top bar, to ask first.
    @Binding var confirmingRemoval: Bool
    /// The editor's, to light the cards up.
    var walkthrough: Walkthrough?

    private var isReviewing: Bool { suggestionMarks != nil }

    /// There is something to pick, and nothing else going on.
    private var canSelect: Bool {
        !isReviewing && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private struct EditableCard: Identifiable {
        let id = UUID()
        var text: String
    }

    @State private var cards: [EditableCard] = []
    /// The script last written from `cards`, so an edit made here isn't read
    /// back in as a whole new deck.
    @State private var writtenText: String?
    @State private var focusedCard: UUID?
    /// Where the caret goes in a card about to be written in, once it's cut
    /// off another.
    @State private var caret: (card: UUID, location: Int)?
    /// A card to bring into view. One out of view has no editor to focus yet.
    @State private var revealedCard: UUID?
    /// Follows a card being moved by its handle.
    @State private var reorder = CardReorder()
    @State private var orderBeforeMove: [UUID] = []

    static let cornerRadius: CGFloat = 22
    private static let newCardButtonID = "new-card"
    /// The first card starts below the top fade, never inside it.
    private static let topFade: CGFloat = 20

    var body: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    cardRow(card, number: index + 1, marks: marks(forCardAt: index))
                        .id(card.id)
                        .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            if !isReviewing && !isSelecting {
                                Button(role: .destructive) {
                                    AnalyticsEvents.logButtonClick("remove_card", screen: "home")
                                    remove(card.id)
                                } label: {
                                    Label("Remove", systemImage: "trash")
                                }
                            }
                        }
                }

                Button {
                    AnalyticsEvents.logButtonClick("insert_card", screen: "home")
                    addCard(scrollingWith: proxy)
                } label: {
                    Label("Create New Card", systemImage: "plus")
                        .font(.theme(.subheadline).weight(.semibold))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                                .stroke(AppColors.textSecondary(for: colorScheme).opacity(0.35),
                                        style: StrokeStyle(lineWidth: 1, dash: [6, 6]))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isReviewing || isSelecting)
                .opacity(isReviewing || isSelecting ? 0.4 : 1)
                .walkthroughSpot(.newCard, in: walkthrough)
                .id(Self.newCardButtonID)
                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .topScrollEdgeEffectHidden()
            .contentMargins(.top, topOverlap + Self.topFade - 8, for: .scrollContent)
            .contentMargins(.bottom, (isSelecting ? max(bottomInset, Self.selectionBarRoom) : bottomInset) + 16,
                            for: .scrollContent)
            .onChange(of: revealedCard) {
                guard let revealedCard else { return }
                self.revealedCard = nil
                // After the new row is laid out, so there is somewhere to scroll to.
                DispatchQueue.main.async {
                    withAnimation { proxy.scrollTo(revealedCard) }
                }
            }
        }
        // A list draws on past its frame into the home indicator's strip, below
        // where the fade ends. Kept inside it, the cards fade out before the
        // edge like the script does.
        .clipped()
        // The bottom fade reaches up past what floats over the list, so a card
        // is gone before it passes behind the controls or the cue bar.
        .scriptEdgeFade(for: colorScheme, top: topOverlap + Self.topFade,
                        bottom: isSelecting ? max(bottomInset, Self.selectionBarRoom) : bottomInset)
        .padding(.top, -topOverlap)
        .overlay {
            DraggedCard(reorder: reorder) { id in
                if let index = cards.firstIndex(where: { $0.id == id }) {
                    draggedCard(cards[index], number: index + 1)
                        .padding(.horizontal, 20)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if isSelecting {
                selectionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .confirmationDialog("Remove Selected Cards?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Remove Cards", role: .destructive) {
                AnalyticsEvents.logButtonClick("remove_selected_cards", screen: "home",
                                               parameters: ["count": "\(selection.count)"])
                removeSelected()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: isSelecting) {
            // A long press has picked its card by now, so the picks are only
            // cleared at the end.
            if isSelecting { focusedCard = nil } else { selection = [] }
        }
        .onAppear {
            loadCards()
            setUpReordering()
        }
        .onDisappear { reorder.cancel() }
        .onChange(of: bottomInset) { setUpReordering() }
        .onChange(of: text) {
            guard text != writtenText else { return }
            loadCards()
        }
        .onChange(of: focusedCard) {
            if caret?.card != focusedCard { caret = nil }
            let hasFocus = focusedCard != nil
            if isFocused != hasFocus { isFocused = hasFocus }
        }
        .onChange(of: isFocused) {
            if !isFocused {
                focusedCard = nil
            } else if focusedCard == nil {
                focusedCard = cards.last?.id
            }
        }
    }

    /// Room the buttons for picking cards take at the bottom.
    private static let selectionBarRoom: CGFloat = 52 + 12 + 30

    private var allSelected: Bool {
        !cards.isEmpty && cards.allSatisfy { selection.contains($0.id) }
    }

    /// Done and Select All, in place of the editor's own controls. Remove is
    /// in the top bar.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Button {
                AnalyticsEvents.logButtonClick("select_cards_done", screen: "home")
                isSelecting = false
            } label: {
                selectionBarLabel(Text("Done"), color: AppColors.textPrimary(for: colorScheme))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 0)

            Button {
                AnalyticsEvents.logButtonClick(allSelected ? "deselect_all_cards" : "select_all_cards", screen: "home")
                selection = allSelected ? [] : Set(cards.map(\.id))
            } label: {
                selectionBarLabel(allSelected ? Text("Deselect All") : Text("Select All"),
                                  color: AppColors.textPrimary(for: colorScheme))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 30)
        .frame(maxWidth: 680)
    }

    private func selectionBarLabel(_ text: Text, color: Color) -> some View {
        text
            .font(.theme(.subheadline).weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .fixedSize(horizontal: true, vertical: false)
            .glassedEffect(in: Capsule())
            .shadow(color: Color.black.opacity(0.1), radius: 10)
            .contentShape(Capsule())
    }

    private func toggleSelection(of id: UUID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    /// A long press picks the card, and starts picking if it hasn't yet. It
    /// only ever adds, as the card and its text can both notice one press.
    private func select(_ id: UUID) {
        guard canSelect, reorder.draggedID == nil, !selection.contains(id) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if !isSelecting {
            AnalyticsEvents.logButtonClick("select_cards_long_press", screen: "home")
        }
        selection.insert(id)
        isSelecting = true
    }

    /// Takes the picked cards out of the deck. With none left, an empty one
    /// stays, so there is always a card to write in.
    private func removeSelected() {
        let removing = selection
        cards.removeAll { removing.contains($0.id) }
        if cards.isEmpty { cards = [EditableCard(text: "")] }
        writeScript()
        isSelecting = false
    }

    /// Where each card starts in the script the editor writes.
    private var cardStarts: [Int] {
        let separator = ("\n\(CueCards.separatorTag)\n" as NSString).length
        var starts: [Int] = []
        var location = 0
        for card in cards {
            starts.append(location)
            location += (card.text as NSString).length + separator
        }
        return starts
    }

    /// The suggestions on one card, moved from where they are in the script
    /// to where they are in the card. Every card gets marks while reviewing,
    /// none or some, so none can be typed in.
    private func marks(forCardAt index: Int) -> SuggestionMarks? {
        guard let suggestionMarks else { return nil }
        let start = cardStarts[index]
        let end = start + (cards[index].text as NSString).length
        var marks = suggestionMarks
        marks.suggestions = suggestionMarks.suggestions.compactMap { suggestion in
            guard suggestion.range.location >= start, NSMaxRange(suggestion.range) <= end else { return nil }
            var local = suggestion
            local.range.location -= start
            return local
        }
        return marks
    }

    private func cardRow(_ card: EditableCard, number: Int, marks: SuggestionMarks?) -> some View {
        let isSelected = isSelecting && selection.contains(card.id)
        let measure = CueCards.measure(card: card.text, limit: cardLimit)
        let isOver = measure.overflow != nil
        // The count only shows once a card is getting close to full.
        let showsCount = measure.length * 5 >= cardLimit * 4
        let secondary = AppColors.textSecondary(for: colorScheme)
        let isDragged = reorder.draggedID == card.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? AppColors.green(for: colorScheme) : secondary)
                        .accessibilityHidden(true)
                }
                Text("Card \(number)")
                    .foregroundStyle(secondary)
                Spacer()
                if showsCount {
                    Text("\(measure.length)/\(cardLimit)")
                        .foregroundStyle(isOver ? AppColors.red(for: colorScheme) : secondary)
                        // Clear of the handle.
                        .padding(.trailing, canReorder ? 26 : 0)
                }
            }
            .font(.theme(.caption).weight(.semibold).monospacedDigit())
            .accessibilityElement(children: .combine)

            // Short while it's moved, however long it is.
            if isDragged {
                summary(of: card)
            } else {
                editor(for: card, number: number, marks: marks)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .fill(AppColors.card(for: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .stroke(isSelected ? AppColors.green(for: colorScheme)
                        : isOver ? AppColors.red(for: colorScheme).opacity(0.6)
                        : AppColors.textSecondary(for: colorScheme).opacity(0.2),
                        lineWidth: isSelected ? 2 : isOver ? 1 : 0.7)
        )
        .contentShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        // A tap on the card around the text still starts writing in it,
        // unless suggestions are open.
        .onTapGesture {
            if isSelecting {
                toggleSelection(of: card.id)
            } else if !isReviewing {
                focusedCard = card.id
            }
        }
        // In the card being written in, a long press is for its text.
        .onLongPressGesture {
            if focusedCard != card.id { select(card.id) }
        }
        // Over the card and its gestures, so a touch on it is only for moving.
        .overlay(alignment: .topTrailing) {
            if canReorder {
                CardHandle(cardID: card.id, reorder: reorder, color: secondary)
                    .walkthroughSpot(.cardHandle, in: walkthrough)
                    .padding(.trailing, 6)
                    .padding(.top, 2)
            }
        }
        .walkthroughSpot(.card, in: walkthrough)
        // Where the card will go, under the one following the finger.
        .opacity(isDragged ? 0.3 : 1)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityActions {
            if isSelecting || canSelect {
                Button {
                    if isSelecting { toggleSelection(of: card.id) } else { select(card.id) }
                } label: {
                    isSelected ? Text("Deselect") : Text("Select")
                }
            }
            if canReorder {
                if number > 1 {
                    Button("Move Up") { moveCard(card.id, by: -1) }
                }
                if number < cards.count {
                    Button("Move Down") { moveCard(card.id, by: 1) }
                }
            }
        }
    }

    /// Where a card is written.
    private func editor(for card: EditableCard, number: Int, marks: SuggestionMarks?) -> some View {
        ZStack(alignment: .topLeading) {
            if card.text.isEmpty {
                Text(placeholder(forCardNumber: number))
                    .font(theme.font.font(ofSize: fontSize))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme).opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                    .allowsHitTesting(false)
            }

            CueTextEditor(
                text: binding(for: card.id),
                isFocused: focusBinding(for: card.id),
                controller: controller,
                theme: theme,
                colorScheme: colorScheme,
                fontSize: fontSize,
                cardLimit: cardLimit,
                growsWithText: true,
                keyboardOverlayHeight: CueBar.height,
                suggestionMarks: marks,
                onLongPress: canSelect ? { select(card.id) } : nil,
                caretOnFocus: caret?.card == card.id ? caret?.location : nil,
                handsOverKeyboard: focusedCard != nil && focusedCard != card.id,
                onSplit: { splitCard(card.id, at: $0) }
            )
        }
        .frame(minHeight: fontSize * 3, alignment: .topLeading)
        // While picking, a tap anywhere on the card picks it.
        .allowsHitTesting(!isSelecting)
    }

    /// The first card explains the deck. Later ones only ask for the next
    /// thought, since by then it's clear what a card is.
    private func placeholder(forCardNumber number: Int) -> String {
        number == 1
            ? String(localized: "Your first thought, short enough to read at a glance.\n\nPut reminders in brackets, like [pause].",
                     comment: "Keep the brackets around [pause]; translate the word inside them.")
            : String(localized: "Your next thought…")
    }

    private func binding(for id: UUID) -> Binding<String> {
        Binding(
            get: { cards.first { $0.id == id }?.text ?? "" },
            set: { newText in
                guard let index = cards.firstIndex(where: { $0.id == id }),
                      cards[index].text != newText else { return }
                // A [separator] pasted or typed in starts a new card there
                // and then, not only once the script is opened again. So
                // does whatever was chosen to start one.
                let old = CueCards.normalizingLineBreaks(in: cards[index].text)
                let new = CueCards.normalizingLineBreaks(in: newText)
                var pieces = CueCards.pieces(of: new, cutAt: CueCards.breaks(in: new, editedFrom: old, by: split))
                if split != .manual, pieces.count > 1 {
                    // No empty cards from blank lines at the start; one at
                    // the end is the next card, which return begins.
                    let last = pieces.removeLast()
                    pieces = pieces.filter { !$0.isBlank } + [last]
                }
                guard pieces.count > 1 else {
                    cards[index].text = newText
                    writeScript()
                    return
                }
                cards[index].text = pieces[0].text
                let added = pieces.dropFirst().map { EditableCard(text: $0.text) }
                cards.insert(contentsOf: added, at: index + 1)
                writeScript()
                // Writing goes on where the caret was: after what was added.
                let end = NSMaxRange(CueCards.editedRange(from: old, to: new))
                let written = pieces.lastIndex { $0.range.location <= end } ?? pieces.count - 1
                if written > 0 {
                    focus(added[written - 1].id, at: min(end - pieces[written].range.location,
                                                         pieces[written].range.length))
                }
            }
        )
    }

    /// Write in a card, from a place in its text.
    private func focus(_ id: UUID, at location: Int) {
        caret = (id, max(location, 0))
        focusedCard = id
        revealedCard = id
    }

    /// Cut a card in two at `location`, and go on in the second. With nothing
    /// after the caret that's an empty card, and with nothing before it, the
    /// empty one goes ahead of this one.
    private func splitCard(_ id: UUID, at location: Int) {
        guard let index = cards.firstIndex(where: { $0.id == id }) else { return }
        func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let halves = CueCards.splitting(cards[index].text, at: location)

        switch (isBlank(halves.before), isBlank(halves.after)) {
        case (true, true):
            // It's an empty card already.
            return
        case (false, true):
            if index + 1 < cards.count, isBlank(cards[index + 1].text) {
                focus(cards[index + 1].id, at: 0)
                return
            }
            cards.insert(EditableCard(text: ""), at: index + 1)
            writeScript()
            focus(cards[index + 1].id, at: 0)
        case (true, false):
            cards.insert(EditableCard(text: ""), at: index)
            writeScript()
            focus(cards[index].id, at: 0)
        case (false, false):
            cards[index].text = halves.before
            cards.insert(EditableCard(text: halves.after), at: index + 1)
            writeScript()
            focus(cards[index + 1].id, at: 0)
        }
    }

    // MARK: Moving cards

    /// There's somewhere to move a card to, and nothing else going on.
    private var canReorder: Bool { cards.count > 1 && !isSelecting && !isReviewing }

    private func setUpReordering() {
        reorder.index = { id in cards.firstIndex { $0.id == id } }
        reorder.count = { cards.count }
        reorder.onBegan = {
            AnalyticsEvents.logButtonClick("move_card", screen: "home")
            focusedCard = nil
            orderBeforeMove = cards.map(\.id)
        }
        reorder.onMove = { from, to in
            withAnimation(.easeInOut(duration: 0.2)) {
                let card = cards.remove(at: from)
                cards.insert(card, at: to)
            }
        }
        reorder.onEnded = {
            if cards.map(\.id) != orderBeforeMove { writeMove() }
        }
        reorder.covered = (topOverlap, bottomInset)
    }

    /// Keep the order the cards are in now, to be undone.
    private func writeMove() {
        let before = text
        writeScript()
        if text != before { moves.append(CardMove(before: before, after: text)) }
    }

    /// One place up or down, for VoiceOver.
    private func moveCard(_ id: UUID, by offset: Int) {
        guard let index = cards.firstIndex(where: { $0.id == id }),
              cards.indices.contains(index + offset) else { return }
        AnalyticsEvents.logButtonClick("move_card_accessibility", screen: "home")
        withAnimation { cards.swapAt(index, index + offset) }
        writeMove()
        UIAccessibility.post(notification: .announcement,
                             argument: String(localized: "Card \(index + offset + 1)"))
    }

    /// The first lines of a card, as it looks while it's being moved.
    private func summary(of card: EditableCard) -> some View {
        CueCards.runs(for: card.text.trimmingCharacters(in: .whitespacesAndNewlines))
            .text(primary: AppColors.textPrimary(for: colorScheme), cue: theme.shown(in: colorScheme).cue.color,
                  cueFont: .system(size: fontSize, weight: .semibold).width(.condensed),
                  scriptFont: { Font(theme.font.script(ofSize: fontSize, style: $0)) })
            .lineLimit(2)
            .frame(maxWidth: .infinity, minHeight: fontSize * 2.6, alignment: .topLeading)
    }

    /// The card following the finger.
    private func draggedCard(_ card: EditableCard, number: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        let secondary = AppColors.textSecondary(for: colorScheme)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Card \(number)")
                .font(.theme(.caption).weight(.semibold).monospacedDigit())
                .foregroundStyle(secondary)
            summary(of: card)
        }
        .padding(18)
        .background(shape.fill(AppColors.card(for: colorScheme))
            // Lifted off the cards it passes over.
            .overlay(shape.fill(.white.opacity(colorScheme == .dark ? 0.06 : 0))))
        .overlay(shape.stroke(secondary.opacity(0.35), lineWidth: 0.7))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(secondary)
                .frame(width: CardHandle.size, height: CardHandle.size)
                .padding(.trailing, 6)
                .padding(.top, 2)
        }
    }

    private func focusBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { focusedCard == id },
            set: { isFocused in
                if isFocused {
                    focusedCard = id
                } else if focusedCard == id {
                    focusedCard = nil
                }
            }
        )
    }

    /// Start writing in a new card after the last, or in the last one if it
    /// hasn't been written in yet.
    private func addCard(scrollingWith proxy: ScrollViewProxy) {
        if let last = cards.last, last.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            focusedCard = last.id
            withAnimation { proxy.scrollTo(Self.newCardButtonID, anchor: .bottom) }
            return
        }

        let card = EditableCard(text: "")
        cards.append(card)
        writeScript()
        focusedCard = card.id
        // After the new row is laid out, so there is somewhere to scroll to.
        DispatchQueue.main.async {
            withAnimation { proxy.scrollTo(Self.newCardButtonID, anchor: .bottom) }
        }
    }

    /// Take a card out of the deck. The last one left is emptied instead, so
    /// there is always a card to write in.
    private func remove(_ id: UUID) {
        if focusedCard == id { focusedCard = nil }
        if cards.count == 1 {
            cards = [EditableCard(text: "")]
        } else {
            cards.removeAll { $0.id == id }
        }
        writeScript()
    }

    private func loadCards() {
        // The cards are new, and none of them picked.
        selection = []
        cards = CueCards.editableCards(in: text).map { EditableCard(text: $0) }
        writtenText = text
    }

    private func writeScript() {
        let script = CueCards.script(for: cards.map(\.text))
        writtenText = script
        if text != script { text = script }
    }
}

#Preview {
    NavigationStack {
        HomeView()
    }
    .environmentObject(SettingsService.shared)
}
