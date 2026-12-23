import SwiftUI
import PhotosUI
import FirebaseAnalytics
import FirebaseCrashlytics

/// The editor, opened from the library on one script: written in its mode and
/// saved as it's written, then read, floated or recorded from here.
struct HomeView: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var launcher = ReaderLauncher()
    /// The title as it's typed. It becomes the script's once typing ends.
    @State private var title = ""
    @FocusState private var isTitleFocused: Bool
    @State private var showingTimer = false
    @State private var showingVersions = false
    @State private var showingTakes = false
    @State private var noteToCollect: SavedNote?
    @State private var showingImagePicker = false
    @State private var pickedImages: [PhotosPickerItem] = []
    @State private var errorMessage: String?
    @State private var isEditorFocused = false
    @StateObject private var editorController = CueEditorController()
    /// Suggestions from the on-device model, while they're open.
    @StateObject private var review = ScriptReview()
    /// Why Suggestions can't help yet, once its button has been tapped.
    @State private var suggestionsUnavailable: String?
    /// A review of suggestions to ask the writer about.
    @State private var finishedReview: SuggestionsMetrics?
    /// Measured so every line stays clear of the controls, including larger text.
    @State private var bottomControlsHeight: CGFloat = 80
    /// Cards are being picked to duplicate or remove together.
    @State private var isSelectingCards = false
    @State private var selectedCards: Set<UUID> = []
    /// Cards moved, last at the end, to undo from the options.
    @State private var cardMoves: [CardMove] = []
    @ObservedObject private var watch = WatchSessionService.shared
    @StateObject private var takes = TakesLibrary()
    @Environment(\.scenePhase) private var scenePhase

    private static let screen = "home"

    private var mode: ScriptMode { settingsService.settings.scriptMode }
    private var isCardsMode: Bool { mode == .cards }

    private var hasNotes: Bool {
        !settingsService.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isWriting: Bool { isEditorFocused || isTitleFocused }

    private var hasTakes: Bool {
        !takes.takes.isEmpty || (takes.hasSessions && (takes.status == .notDetermined || takes.status == .limited))
    }

    /// Suggestions from Apple's on-device model. Not shown where this iPhone
    /// has no model to ask.
    private var showsSuggestions: Bool {
        hasNotes && OnDeviceModelAvailability.current != .unsupported
    }

    var body: some View {
        handlingSuggestions(home)
            .sheet(isPresented: Binding(
                get: { finishedReview != nil },
                set: { if !$0 { finishedReview = nil } }
            )) {
                if let finishedReview {
                    AIFeedbackSheet(experience: .suggestions(finishedReview))
                }
            }
            // Anything recorded while a reader was open is a take now.
            .readers(launcher, onClose: takes.reload)
    }

    // MARK: - Page

    private var home: some View {
        VStack(spacing: 0) {
            pageHeader
            editor
        }
        .background(AppColors.background(for: colorScheme).ignoresSafeArea())
        .overlay(alignment: .bottom) {
            // Picking cards, the editor's own buttons take their place.
            if !isSelectingCards {
                bottomControls
                    .frame(maxWidth: 680)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        if !isWriting { bottomControlsHeight = height }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isWriting)
        .animation(.easeInOut(duration: 0.2), value: isSelectingCards)
        .onChange(of: isCardsMode) { isSelectingCards = false }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        // No bar background: the page runs up under it.
        .toolbarBackground(.hidden, for: .navigationBar)
        // Reading and recording take the tabs' place.
        .toolbar(.hidden, for: .tabBar)
        .toolbar { toolbar }
        .modifier(EditorSheets(editor: self))
        .onChange(of: pickedImages) {
            addPickedImages()
        }
        .onChange(of: isEditorFocused) {
            // The writing has stopped: a version of its own.
            if !isEditorFocused { save() }
        }
        .onChange(of: isTitleFocused) {
            if !isTitleFocused { rename() }
        }
        .onChange(of: settingsService.currentNote?.title, initial: true) { showTitle() }
        .onChange(of: scenePhase) {
            if scenePhase == .active { takes.reload() }
        }
        .onChange(of: settingsService.currentScriptID) {
            isSelectingCards = false
            cardMoves = []
            showTitle()
            takes.load(scriptID: settingsService.currentScriptID)
        }
        .onAppear {
            takes.load(scriptID: settingsService.currentScriptID)
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "HomeView"
            ])
        }
        .task {
            // A new script opens ready to write, once it has slid in.
            guard !hasNotes, settingsService.currentNoteId == nil else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !hasNotes, launcher.isIdle else { return }
            isEditorFocused = true
        }
        .onDisappear { settingsService.commitEditing() }
    }

    /// The title, written right on the page, and where the script is kept.
    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(isCardsMode ? "New Cards" : "New Script", text: $title.limitedToTitle())
                .font(.theme(.title).bold())
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .focused($isTitleFocused)
                .submitLabel(.done)
                .disabled(isSelectingCards || review.isActive)
                .accessibilityLabel("Title")
            if !isWriting {
                details
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// How many cards there are, the collection, whether it's saved, and
    /// whether it's on the watch.
    private var details: some View {
        HStack(spacing: 10) {
            if isCardsMode {
                Text("\(CueCards.cards(in: settingsService.notes).count) cards", comment: "How many cards a deck has")
            }
            if let note = settingsService.currentNote {
                if let collection = note.collection {
                    Button {
                        AnalyticsEvents.logButtonClick("collection_header", screen: Self.screen)
                        noteToCollect = note
                    } label: {
                        Label(collection, systemImage: "folder")
                            .labelStyle(.titleAndIcon)
                            .lineLimit(1)
                    }
                }
                Text(settingsService.hasUnsavedChanges ? "Saving…" : "Saved")
                if watch.isWatchAppInstalled, settingsService.watchNoteIDs.contains(note.id) {
                    Label("On Apple Watch", systemImage: "applewatch")
                        .lineLimit(1)
                }
            }
        }
        .imageScale(.small)
        .font(.theme(.footnote))
        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
    }

    @ViewBuilder
    private var editor: some View {
        if isCardsMode {
            CardsEditorView(
                text: $settingsService.notes,
                isFocused: $isEditorFocused,
                controller: editorController,
                theme: settingsService.settings.theme,
                colorScheme: colorScheme,
                fontSize: CGFloat(settingsService.settings.cards.editorFontSize),
                cardLimit: settingsService.settings.cards.characterLimit,
                bottomInset: isEditorFocused ? CueBar.height : bottomControlsHeight,
                suggestionMarks: suggestionMarks,
                split: settingsService.settings.cards.split,
                moves: $cardMoves,
                isSelecting: $isSelectingCards,
                selection: $selectedCards
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            NotesEditorView(
                text: $settingsService.notes,
                isFocused: $isEditorFocused,
                controller: editorController,
                theme: settingsService.settings.theme,
                colorScheme: colorScheme,
                fontSize: CGFloat(settingsService.settings.editorFontSize),
                keyboardOverlayHeight: CueBar.height,
                restingOverlayHeight: bottomControlsHeight,
                suggestionMarks: suggestionMarks
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The editor makes its own room for the keyboard, as scroll
            // inset. SwiftUI's avoidance would resize it instead, and the
            // gap it leaves behind on dismissal cuts the script off.
            .ignoresSafeArea(.keyboard, edges: .bottom)
        }
    }

    // MARK: - Bottom

    /// What floats over the bottom of the script: the cue bar while writing,
    /// a suggestion while they're open, or the ways to read it.
    @ViewBuilder
    private var bottomControls: some View {
        if isEditorFocused {
            CueBar(
                colorScheme: colorScheme,
                onAddCue: insertCue,
                onAddReadyCue: { text in
                    AnalyticsEvents.logButtonClick("insert_ready_cue", screen: Self.screen)
                    editorController.insertCue(text)
                },
                // Anchors are for jumping through the teleprompter;
                // cards are turned one at a time.
                onAddAnchor: isCardsMode ? nil : insertAnchor,
                onAddCard: isCardsMode ? splitCard : nil,
                onAddImage: {
                    AnalyticsEvents.logButtonClick("insert_image", screen: Self.screen)
                    showingImagePicker = true
                },
                onFormat: format
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if review.isActive {
            SuggestionsPanel(review: review, onAccept: accept, onClose: closeSuggestions)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if !isTitleFocused {
            readingControls
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .transition(.opacity)
        }
    }

    /// Read and Float side by side, and Record on its own. Cards don't float,
    /// so Read is the one that stands out there.
    private var readingControls: some View {
        HStack(spacing: 12) {
            if isCardsMode {
                Button { open(.read) } label: {
                    Label("Read", systemImage: "play.fill")
                        .foregroundStyle(AppColors.onAccent(for: colorScheme))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(AppColors.accent(for: colorScheme), in: Capsule())
                        .contentShape(Capsule())
                }
                Button { open(.record) } label: {
                    recordLabel
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .glassedEffect(in: Capsule(), interactive: true)
                        .contentShape(Capsule())
                }
            } else {
                HStack(spacing: 0) {
                    Button { open(.read) } label: {
                        Label("Read", systemImage: "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .contentShape(Rectangle())
                    }
                    if ReaderLauncher.canFloat {
                        Divider()
                            .frame(height: 22)
                        Button { open(.float) } label: {
                            Label("Float", systemImage: "pip.enter")
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .contentShape(Rectangle())
                        }
                    }
                }
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .glassedEffect(in: Capsule(), interactive: true)
                Button { open(.record) } label: {
                    recordLabel
                        .foregroundStyle(AppColors.background(for: colorScheme))
                        .padding(.horizontal, 22)
                        .frame(minHeight: 52)
                        .background(AppColors.textPrimary(for: colorScheme), in: Capsule())
                        .contentShape(Capsule())
                }
            }
        }
        .buttonStyle(.plain)
        .font(.theme(.headline))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .disabled(!canRead)
        .opacity(canRead ? 1 : 0.4)
    }

    private var recordLabel: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(.red)
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text("Record")
        }
    }

    private var canRead: Bool {
        isCardsMode ? !CueCards.cards(in: settingsService.notes).isEmpty : hasNotes
    }

    /// Read what's written now, saved first.
    private func open(_ start: ReaderLaunch.Start) {
        let button = switch start {
        case .read: isCardsMode ? "start_cards" : "start_teleprompter"
        case .record: "start_recording"
        case .float: "start_float"
        }
        AnalyticsEvents.logButtonClick(button, screen: Self.screen)
        isEditorFocused = false
        guard save(), let note = settingsService.currentNote else { return }
        launcher.open(note, start)
    }

    // MARK: - Saving

    @discardableResult
    private func save() -> Bool {
        let saved = settingsService.commitEditing()
        if !saved { errorMessage = String(localized: "Your script couldn't be saved. Try again.") }
        return saved
    }

    private func showTitle() {
        guard !isTitleFocused else { return }
        title = settingsService.currentNote?.title ?? ""
    }

    private func rename() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != settingsService.currentNote?.title {
            AnalyticsEvents.logButtonClick("rename_note", screen: Self.screen)
            if !settingsService.titleCurrentNote(trimmed) {
                errorMessage = String(localized: "The note couldn't be renamed. Try again.")
            }
        }
        showTitle()
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // While cards are picked, the cards have their own.
        if !isSelectingCards {
            if isWriting {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if isEditorFocused {
                        Button {
                            AnalyticsEvents.logButtonClick("undo_typing", screen: Self.screen)
                            editorController.undo()
                        } label: {
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                    }
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("hide_keyboard", screen: Self.screen)
                        isEditorFocused = false
                        isTitleFocused = false
                    }
                    .fontWeight(.semibold)
                }
            } else {
                restingToolbar
            }
        }
    }

    @ToolbarContentBuilder
    private var restingToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if hasTakes {
                Button {
                    AnalyticsEvents.logButtonClick("takes", screen: Self.screen)
                    showingTakes = true
                } label: {
                    if takes.takes.isEmpty {
                        Label("Takes", systemImage: "film.stack")
                    } else {
                        Text("\(takes.takes.count) Takes", comment: "How many videos were recorded with a script")
                            .font(.theme(.subheadline).weight(.semibold))
                    }
                }
            }
            if showsSuggestions {
                Button(action: toggleSuggestions) {
                    Label(review.isActive ? "Turn Off Suggestions AI" : "Suggestions AI", systemImage: "sparkles")
                }
            }
            Menu {
                menuItems
            } label: {
                Label("Script Options", systemImage: "ellipsis")
            }
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if isCardsMode, hasNotes, !review.isActive {
            Button {
                AnalyticsEvents.logButtonClick("select_cards", screen: Self.screen)
                isSelectingCards = true
            } label: {
                Label("Choose Cards", systemImage: "checkmark.circle")
            }
        }
        undoMoveButton
        Button {
            AnalyticsEvents.logButtonClick("set_timer", screen: Self.screen)
            showingTimer = true
        } label: {
            Text("Timer")
            Text(timerValue)
            Image(systemName: "timer")
        }
        if let note = settingsService.currentNote {
            Button {
                AnalyticsEvents.logButtonClick("add_to_collection_menu", screen: Self.screen)
                noteToCollect = note
            } label: {
                Text("Collection")
                if let collection = note.collection { Text(verbatim: collection) }
                Image(systemName: "folder")
            }
            if watch.isWatchAppInstalled {
                WatchNoteButton(note: note, screen: Self.screen)
            }

            Divider()

            if let count = settingsService.versionCounts[note.id], count > 1 {
                Button {
                    AnalyticsEvents.logButtonClick("version_history_menu", screen: Self.screen)
                    save()
                    showingVersions = true
                } label: {
                    Text("Earlier Versions")
                    Text(verbatim: "\(count - 1)")
                    Image(systemName: "clock.arrow.circlepath")
                }
            }
            Button {
                AnalyticsEvents.logButtonClick("duplicate_note", screen: Self.screen)
                show(settingsService.duplicateNote(id: note.id))
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                AnalyticsEvents.logButtonClick(isCardsMode ? "copy_as_script" : "copy_as_cards", screen: Self.screen)
                show(settingsService.copyNoteToOtherMode(id: note.id))
            } label: {
                Label(isCardsMode ? "Copy as a Script" : "Copy as Cards",
                      systemImage: isCardsMode ? ScriptMode.teleprompter.systemImage : ScriptMode.cards.systemImage)
            }
            .disabled(!canRead)
            ScriptShareLink(title: note.title, content: settingsService.notes)

            Divider()

            Button(role: .destructive) {
                AnalyticsEvents.logButtonClick("delete_note", screen: Self.screen)
                // The list it goes back to offers to undo it.
                dismiss()
                settingsService.deleteNote(id: note.id)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private var timerValue: String {
        let settings = settingsService.settings
        let duration = settings.activeTimerMinutes * 60 + settings.activeTimerSeconds
        return duration > 0 ? TimerSheet.format(duration) : String(localized: "No Limit")
    }

    /// Open a copy just made, in place of what it was made from.
    private func show(_ copy: SavedNote?) {
        if let copy {
            settingsService.loadNote(copy)
        } else {
            errorMessage = String(localized: "The script couldn't be duplicated. Try again.")
        }
    }

    /// Put the last card moved back, while nothing has been written since.
    @ViewBuilder
    private var undoMoveButton: some View {
        if isCardsMode, !review.isActive, let move = cardMoves.last, move.after == settingsService.notes {
            Button {
                AnalyticsEvents.logButtonClick("undo_move_card", screen: Self.screen)
                cardMoves.removeLast()
                settingsService.notes = move.before
            } label: {
                Label("Undo Move", systemImage: "arrow.uturn.backward")
            }
        }
    }

    // MARK: - Writing

    /// Drop a `[cue]` in at the caret with its text selected, so the user can
    /// type the cue over it without hunting for their place.
    private func insertCue() {
        AnalyticsEvents.logButtonClick("insert_cue", screen: Self.screen)
        editorController.insertCue()
    }

    /// Start a new card at the caret, with whatever was after it.
    private func splitCard() {
        AnalyticsEvents.logButtonClick("split_card", screen: Self.screen)
        editorController.splitCard()
    }

    /// Mark the caret's spot as an anchor the teleprompter can jump to.
    private func insertAnchor() {
        AnalyticsEvents.logButtonClick("insert_anchor", screen: Self.screen)
        editorController.insertAnchor()
    }

    /// Bold or italicize the selection, or the word at the caret.
    private func format(_ style: EmphasisStyle) {
        AnalyticsEvents.logButtonClick(style == .bold ? "format_bold" : "format_italic", screen: Self.screen)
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

    // MARK: - Suggestions

    private func toggleSuggestions() {
        if review.isActive {
            closeSuggestions()
            return
        }
        AnalyticsEvents.logButtonClick("suggestions", screen: Self.screen)
        if case .unavailable(let reason) = OnDeviceModelAvailability.current {
            suggestionsUnavailable = reason
        } else if isCardsMode {
            startDeckReview()
        } else {
            review.start(script: settingsService.notes)
        }
    }

    private func closeSuggestions() {
        AnalyticsEvents.logButtonClick(review.isRunning ? "suggestions_stop" : "suggestions_done",
                                       screen: Self.screen, parameters: ["left": review.suggestions.count])
        review.finish()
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
    private func accept(_ id: ScriptSuggestion.ID) {
        guard let edit = review.accept(id) else { return }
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
            onAccept: accept,
            onReject: { review.reject($0) }
        )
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
            // A review seen through: ask how it went.
            .onChange(of: review.finished) {
                guard let finished = review.finished else { return }
                review.finished = nil
                save()
                finishedReview = finished
            }
            .alert("Suggestions AI", isPresented: Binding(
                get: { suggestionsUnavailable != nil || review.errorMessage != nil },
                set: { if !$0 { suggestionsUnavailable = nil; review.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {
                    AnalyticsEvents.logButtonClick("suggestions_alert_ok", screen: Self.screen)
                }
            } message: {
                Text(suggestionsUnavailable ?? review.errorMessage ?? "")
            }
    }

    // MARK: - Sheets

    /// What opens over the editor, kept apart from the rest of it, which is
    /// already as much as the compiler takes at once.
    private struct EditorSheets: ViewModifier {
        let editor: HomeView

        private var settingsService: SettingsService { editor.settingsService }

        func body(content: Content) -> some View {
            content
                // Passed the settings by hand: opened from a menu, a sheet
                // can come up without the editor's environment objects.
                .sheet(isPresented: editor.$showingVersions) {
                    if let id = settingsService.currentNoteId {
                        NoteVersionsView(noteID: id)
                            .environmentObject(settingsService)
                    }
                }
                .sheet(isPresented: editor.$showingTimer) {
                    TimerSheet()
                        .environmentObject(settingsService)
                }
                .sheet(isPresented: editor.$showingTakes) {
                    TakesView(library: editor.takes)
                }
                .sheet(item: editor.$noteToCollect) { note in
                    CollectionPicker(noteID: note.id, screen: HomeView.screen)
                        .environmentObject(settingsService)
                }
                .photosPicker(isPresented: editor.$showingImagePicker, selection: editor.$pickedImages,
                              maxSelectionCount: 10, matching: .images)
                .alert("Something Went Wrong", isPresented: Binding(
                    get: { editor.errorMessage != nil },
                    set: { if !$0 { editor.errorMessage = nil } }
                )) {
                    Button("OK", role: .cancel) {
                        AnalyticsEvents.logButtonClick("editor_error_ok", screen: HomeView.screen)
                        editor.errorMessage = nil
                    }
                } message: {
                    Text(editor.errorMessage ?? "")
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
    /// Suggestions being reviewed, shown in the script.
    var suggestionMarks: SuggestionMarks?

    private static let topFade = CueTextEditor.edgeFade / 2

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
                    .padding(.top, Self.topFade)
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
                topInset: Self.topFade,
                suggestionMarks: suggestionMarks
            )
            .padding(.horizontal, 4)
        }
        // Lines arrive and leave through a fade instead of being cut off against
        // the title above and the controls below.
        .scriptEdgeFade(for: colorScheme, top: Self.topFade,
                        bottom: isFocused ? Self.bottomFade : max(Self.bottomFade, restingOverlayHeight))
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
    /// Suggestions being reviewed, shown in the cards they're on. The deck
    /// can't be changed meanwhile, other than by taking one.
    var suggestionMarks: SuggestionMarks?
    /// What starts a new card, typed or pasted.
    var split: CardSplit = .manual
    /// Where cards moved are kept, to be put back.
    @Binding var moves: [CardMove]
    /// Cards are being picked, to duplicate or remove them together. A tap
    /// picks a card instead of writing in it. A long press on a card starts
    /// it too.
    @Binding var isSelecting: Bool
    @Binding var selection: Set<UUID>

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
    @State private var confirmingRemoval = false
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
    private static let topFade: CGFloat = 14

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
                    Label("New Card", systemImage: "plus")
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
                .id(Self.newCardButtonID)
                .listRowInsets(EdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20))
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .topScrollEdgeEffectHidden()
            .contentMargins(.top, Self.topFade - 8, for: .scrollContent)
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
        .scriptEdgeFade(for: colorScheme, top: Self.topFade,
                        bottom: isSelecting ? max(bottomInset, Self.selectionBarRoom) : bottomInset)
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
        .toolbar { selectionToolbar }
        .navigationBarBackButtonHidden(isSelecting)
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
        // The card a suggestion is on comes into view with it.
        .onChange(of: suggestionMarks?.focused) { _, id in
            guard let id, let index = cards.indices.first(where: { index in
                marks(forCardAt: index)?.suggestions.contains { $0.id == id } == true
            }) else { return }
            revealedCard = cards[index].id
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
    private static let selectionBarRoom: CGFloat = 52 + 12 + 12

    private var allSelected: Bool {
        !cards.isEmpty && cards.allSatisfy { selection.contains($0.id) }
    }

    /// While picking: Select All, how many are picked, and Done.
    @ToolbarContentBuilder
    private var selectionToolbar: some ToolbarContent {
        if isSelecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(allSelected ? "Deselect All" : "Select All") {
                    AnalyticsEvents.logButtonClick(allSelected ? "deselect_all_cards" : "select_all_cards", screen: "home")
                    selection = allSelected ? [] : Set(cards.map(\.id))
                }
            }
            ToolbarItem(placement: .principal) {
                Text("\(selection.count) selected")
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            }
            .sharedBackgroundHidden()
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    AnalyticsEvents.logButtonClick("select_cards_done", screen: "home")
                    isSelecting = false
                }
                .fontWeight(.semibold)
            }
        }
    }

    /// What to do with the picked cards, in place of the editor's own controls.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            selectionButton("Duplicate", systemImage: "plus.square.on.square",
                            color: AppColors.textPrimary(for: colorScheme)) {
                AnalyticsEvents.logButtonClick("duplicate_selected_cards", screen: "home",
                                               parameters: ["count": "\(selection.count)"])
                duplicateSelected()
            }
            selectionButton("Remove", systemImage: "trash", color: AppColors.red(for: colorScheme)) {
                AnalyticsEvents.logButtonClick("remove_selected_cards_bar", screen: "home")
                confirmingRemoval = true
            }
        }
        .disabled(selection.isEmpty)
        .opacity(selection.isEmpty ? 0.5 : 1)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 680)
    }

    private func selectionButton(_ title: LocalizedStringKey, systemImage: String, color: Color,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.theme(.headline))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 52)
                .glassedEffect(in: Capsule(), interactive: true)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Puts a copy of each picked card right after it.
    private func duplicateSelected() {
        withAnimation {
            cards = cards.flatMap { card in
                selection.contains(card.id) ? [card, EditableCard(text: card.text)] : [card]
            }
        }
        writeScript()
        isSelecting = false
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
        let isActive = focusedCard == card.id
        // The count shows on the card being written, and once one is getting
        // close to full.
        let showsCount = isActive || measure.length * 5 >= cardLimit * 4
        let secondary = AppColors.textSecondary(for: colorScheme)
        let isDragged = reorder.draggedID == card.id

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(isSelected ? AppColors.accent(for: colorScheme) : secondary)
                        .accessibilityHidden(true)
                }
                Text("Card \(number)")
                    .foregroundStyle(secondary)
                Spacer()
                if showsCount {
                    Text("\(measure.length) of \(cardLimit)", comment: "Characters on a card, out of how many fit")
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
                .stroke(isSelected || isActive && !isOver ? AppColors.accent(for: colorScheme)
                        : isOver ? AppColors.red(for: colorScheme).opacity(0.6)
                        : AppColors.textSecondary(for: colorScheme).opacity(0.2),
                        lineWidth: isSelected || isActive ? 2 : isOver ? 1 : 0.7)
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
                    .padding(.trailing, 6)
                    .padding(.top, 2)
            }
        }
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
        reorder.covered = (0, bottomInset)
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
        .background(shape.fill(AppColors.card(for: colorScheme)))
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
