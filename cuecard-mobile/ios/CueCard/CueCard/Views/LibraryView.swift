import SwiftUI
import StoreKit
import Photos
import UniformTypeIdentifiers
import FirebaseAnalytics

/// Where a library screen leads.
enum LibraryRoute: Hashable, Codable {
    case editor
}

/// Where the app opens: every saved script and deck, in collections, with
/// the takes recorded with each. A script opens into the editor from here.
/// It opens again on the collection or the editor it was left on, even after
/// the app was quit; left reading, it opens on the editor.
struct LibraryView: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [LibraryRoute] = Self.restoredPath()
    @StateObject private var takeCounts = TakeCounts()
    @ObservedObject private var cardsSession = CueCardsSession.shared
    /// A deck opened from the watch, while the editor isn't open to show it.
    @State private var showingWatchCards = false
    /// Counts the times something shared from another app was found waiting.
    @State private var sharedArrivals = 0
    /// The app went to the background since it was last opened.
    @State private var wasInBackground = false
    @AppStorage(LibraryStorageWarning.shrunkKey) private var warningShrunk = false
    @AppStorage(LibraryStorageWarning.opensKey) private var opensSinceShrunk = 0

    /// The launch's open is counted once, however often this appears.
    private static var hasCountedLaunch = false

    /// The screens open over the top of the library, kept as they change.
    /// Not scene storage, which is let go of when the app is quit.
    private static let pathKey = "library_path"

    /// The screens the library was left on.
    private static func restoredPath() -> [LibraryRoute] {
        guard let data = UserDefaults.standard.data(forKey: pathKey),
              let saved = try? JSONDecoder().decode([LibraryRoute].self, from: data) else { return [] }
        return saved
    }

    var body: some View {
        NavigationStack(path: $path) {
            LibraryList(path: $path, takeCounts: takeCounts, showingWatchCards: showingWatchCards,
                        sharedArrivals: sharedArrivals)
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .editor:
                        HomeView()
                    }
                }
        }
        .fullScreenCover(isPresented: $showingWatchCards, onDismiss: watchCardsDidClose) {
            CueCardsView(cards: nil, title: cardsSession.title, deckID: cardsSession.deckID)
                // Passed on by hand: as an iPad app on a Mac, a full screen
                // cover doesn't inherit environment objects.
                .environmentObject(settingsService)
        }
        .onAppear {
            takeCounts.reload()
            showCardsOpenedOnWatch()
            lookForShared()
            if !Self.hasCountedLaunch {
                Self.hasCountedLaunch = true
                countOpen()
            }
        }
        .onChange(of: cardsSession.sessionID) {
            showCardsOpenedOnWatch()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background { wasInBackground = true }
            guard scenePhase == .active else { return }
            takeCounts.reload()
            showCardsOpenedOnWatch()
            lookForShared()
            if wasInBackground {
                wasInBackground = false
                countOpen()
            }
        }
        // Back from the editor, there may be new takes or a new note.
        .onChange(of: path) {
            if !path.contains(.editor) {
                takeCounts.reload()
                lookForShared()
            }
            UserDefaults.standard.set(try? JSONEncoder().encode(path), forKey: Self.pathKey)
        }
    }

    /// Go to the list to take in anything shared from another app. Not from
    /// under a reader or a sheet: it waits until the app is next opened, or
    /// the editor is next left.
    private func lookForShared() {
        guard !SharedInbox.isEmpty, !showingWatchCards, !isPresenting else { return }
        path = []
        sharedArrivals += 1
    }

    private var isPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }

    private func watchCardsDidClose() {
        takeCounts.reload()
        // There's nowhere here to ask how Voice Control went, and it shouldn't
        // be asked after some later read instead.
        VoiceFeedback.shared.pending = nil
    }

    /// The editor shows a deck opened from the watch itself, while it's open.
    private func showCardsOpenedOnWatch() {
        guard scenePhase == .active, !path.contains(.editor), !cardsSession.cards.isEmpty,
              !showingWatchCards else { return }
        showingWatchCards = true
    }

    /// A warning about having no storage folder that was shrunk is shown in
    /// full again the fifth time the app is opened.
    private func countOpen() {
        guard warningShrunk, !settingsService.hasNotesFolder else { return }
        opensSinceShrunk += 1
        if opensSinceShrunk >= LibraryStorageWarning.opensBeforeExpanding {
            warningShrunk = false
            opensSinceShrunk = 0
        }
    }

}

/// When the warning that scripts aren't backed up, shrunk to a line by Not
/// Now, is shown in full again.
enum LibraryStorageWarning {
    // Named from when Not Now put it away altogether.
    static let shrunkKey = "library_collection_tip_dismissed"
    static let opensKey = "library_opens_since_folder_tip_dismissed"
    static let opensBeforeExpanding = 5
}

// MARK: - Sorting

private enum LibrarySort: String, CaseIterable, Identifiable {
    case edited, created, title

    var id: String { rawValue }

    var displayName: LocalizedStringKey {
        switch self {
        case .edited: return "Date Edited"
        case .created: return "Date Created"
        case .title: return "Title"
        }
    }
}

/// A script about to replace what's being written in its mode's editor.
/// What the library's file picker is choosing: a script to import, or the
/// folder to keep scripts in.
private enum FilePick {
    case script, folder

    var contentTypes: [UTType] {
        switch self {
        case .script: return ScriptFile.importableContentTypes
        case .folder: return [.folder]
        }
    }
}

private enum PendingOpen: Identifiable {
    case note(SavedNote)
    case new(ScriptMode)

    var mode: ScriptMode {
        switch self {
        case .note(let note): return note.mode
        case .new(let mode): return mode
        }
    }

    var id: String {
        switch self {
        case .note(let note): return note.id.uuidString
        case .new(let mode): return "new-\(mode.rawValue)"
        }
    }
}

/// The script whose takes are open.
private struct TakesTarget: Identifiable {
    let id: UUID
}

// MARK: - List

/// The library's scripts or decks, with the collections as chips at the top that
/// narrow the list to one collection's, in place. All shows every one, filed or
/// not. The chosen collection is remembered.
private struct LibraryList: View {
    @Binding var path: [LibraryRoute]
    @ObservedObject var takeCounts: TakeCounts
    let showingWatchCards: Bool
    let sharedArrivals: Int

    @EnvironmentObject var settingsService: SettingsService
    @EnvironmentObject var notifications: RemoteNotificationService
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var watch = WatchSessionService.shared

    @AppStorage("library_sort") private var sort: LibrarySort = .edited
    @AppStorage("library_mode") private var mode: ScriptMode = .teleprompter
    /// The collection chosen, or empty for All.
    @AppStorage("library_collection") private var chosenCollection = ""
    @AppStorage(LibraryStorageWarning.shrunkKey) private var warningShrunk = false
    @AppStorage(LibraryStorageWarning.opensKey) private var opensSinceShrunk = 0

    @State private var query = ""
    @State private var searchIndex = LibrarySearchIndex()
    @FocusState private var isSearching: Bool
    @State private var walkthrough = Walkthrough()
    @State private var showingSettings = false
    /// What the file picker is choosing. One picker serves both, as a view
    /// with two `.fileImporter`s can leave one of them never showing.
    @State private var filePick: FilePick = .script
    @State private var showingFilePicker = false
    /// A file is being read.
    @State private var isImporting = false
    @State private var isTakingShared = false
    @State private var showingDeleteAll = false
    @State private var pendingOpen: PendingOpen?
    @State private var draftToDiscard: ScriptMode?
    @State private var noteToRename: SavedNote?
    @State private var renameTitle = ""
    @State private var showingNewCollection = false
    @State private var newCollectionName = ""
    @State private var collectionToRename: String?
    @State private var collectionToDelete: String?
    @State private var collectionTitle = ""
    /// The collections row's height, for the list to fade out halfway up it.
    @State private var chipsHeight: CGFloat = 0
    @State private var takesTarget: TakesTarget?
    /// The camera or microphone, open without a script.
    @State private var recorder: RecorderKind?
    /// The note being added to a collection.
    @State private var noteToCollect: SavedNote?
    @State private var errorMessage: String?

    private static let screen = "library"
    /// The list's own margins keep rows off the screen's edges, so the rows
    /// themselves have none at the sides: a swipe's buttons then sit right
    /// beside the card rather than out past the margin.
    private static let sideMargin: CGFloat = 20
    private static let rowInsets = EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)
    /// Scripts have no card around them: their own padding and the line
    /// under each keep them apart.
    private static let scriptInsets = EdgeInsets()
    private static let heroInsets = EdgeInsets(top: 4, leading: 0, bottom: 0, trailing: 0)
    private static let headerInsets = EdgeInsets()

    /// The collection shown, or nil for All. One deleted since it was chosen is All.
    private var collection: String? {
        settingsService.collections.contains(chosenCollection) ? chosenCollection : nil
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private var search: LibrarySearch { LibrarySearch(trimmedQuery) }

    /// The saved notes shown: the chosen collection's, or every one under All,
    /// of the chosen mode, in the chosen order. While searching, the ones that
    /// match, the best first.
    private var notes: [SavedNote] {
        let shown = sorted(settingsService.savedNotes.filter { note in
            (collection == nil || note.collection == collection) && note.mode == mode
        })
        guard !search.isEmpty else { return shown }
        // Just as good a match, they stay in the chosen order.
        var found: [(place: Int, note: SavedNote, rank: LibrarySearch.Rank)] = []
        for (place, note) in shown.enumerated() {
            if let rank = rank(of: note) { found.append((place, note, rank)) }
        }
        found.sort { a, b in
            if a.rank == b.rank { return a.place < b.place }
            return a.rank > b.rank
        }
        return found.map(\.note)
    }

    private func sorted(_ shown: [SavedNote]) -> [SavedNote] {
        switch sort {
        case .edited: return shown.sorted { $0.updatedAt > $1.updatedAt }
        case .created: return shown.sorted { $0.createdAt > $1.createdAt }
        case .title: return shown.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    /// A new script of the chosen mode that isn't saved yet, if it was
    /// started here.
    private var hasDraft: Bool {
        let text = settingsService.notes(for: mode)
        return settingsService.noteId(for: mode) == nil
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (collection == nil || settingsService.draftCollection(for: mode) == collection)
            && (search.isEmpty || draftRank != nil)
    }

    private var collections: [String] {
        settingsService.collections.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The saved note open in the editor in the chosen mode, if it's listed.
    private var openNote: SavedNote? {
        guard let id = settingsService.noteId(for: mode) else { return nil }
        return notes.first { $0.id == id }
    }

    /// The script open in the editor is shown on its own at the top, to play
    /// or go back to, unless the list is being searched.
    private var showsHero: Bool {
        trimmedQuery.isEmpty && (hasDraft || openNote != nil)
    }

    /// The notes listed below the open script, in sections by when they were
    /// edited or made while sorted by date. Sorted by title, they're one list.
    private var groups: [LibraryGroup] {
        let heroID = showsHero ? openNote?.id : nil
        let listed = notes.filter { $0.id != heroID }
        guard sort != .title else {
            return listed.isEmpty ? [] : [LibraryGroup(kind: nil, notes: listed)]
        }
        let now = Date()
        var groups: [LibraryGroup] = []
        for note in listed {
            let kind = LibraryDateGroup(sort == .created ? note.createdAt : note.updatedAt, now: now)
            if groups.last?.kind == kind {
                groups[groups.count - 1].notes.append(note)
            } else {
                groups.append(LibraryGroup(kind: kind, notes: [note]))
            }
        }
        return groups
    }

    /// How well a saved script matches the search, or nil if it doesn't.
    private func rank(of note: SavedNote) -> LibrarySearch.Rank? {
        searchIndex.rank(note.id.uuidString, title: note.title, content: note.content,
                         plain: LibraryText.plain, for: search)
    }

    /// How well the script being written matches the search.
    private var draftRank: LibrarySearch.Rank? {
        searchIndex.rank("draft-\(mode.rawValue)", title: "", content: settingsService.notes(for: mode),
                         plain: LibraryText.plain, for: search)
    }

    /// What's found, on both sides of a draft that's found too, by how well
    /// each matches.
    private var results: (aboveDraft: [SavedNote], belowDraft: [SavedNote]) {
        let notes = notes
        guard hasDraft, let draftRank else { return ([], notes) }
        let above = notes.prefix { rank(of: $0).map { $0 > draftRank } ?? false }
        return (Array(above), Array(notes.dropFirst(above.count)))
    }

    /// What the chosen mode's scripts are called.
    private var kindName: String {
        mode == .cards ? String(localized: "Decks") : String(localized: "Scripts")
    }

    var body: some View {
        List {
            if let notification = notifications.notification(for: .homeBanner) {
                NotificationBanner(notification: notification)
                    .plainRow(insets: Self.rowInsets)
            }

            if showsStorageWarning {
                LibraryStorageBanner(
                    isUnreachable: settingsService.hasNotesFolder,
                    isShrunk: warningShrunk && !settingsService.hasNotesFolder,
                    colorScheme: colorScheme,
                    onChoose: {
                        AnalyticsEvents.logButtonClick("choose_notes_folder_banner", screen: Self.screen)
                        pick(.folder)
                    },
                    onNotNow: {
                        AnalyticsEvents.logButtonClick("dismiss_folder_tip", screen: Self.screen)
                        opensSinceShrunk = 0
                        withAnimation { warningShrunk = true }
                    }
                )
                .walkthroughSpot(.storageTip, in: walkthrough)
                .plainRow(insets: Self.scriptInsets)
            }

            if hasDraft || !notes.isEmpty {
                if search.isEmpty {
                    if showsHero { heroRow }
                    ForEach(groups) { group in
                        if let title = group.kind?.title {
                            groupHeader(title)
                        }
                        ForEach(group.notes) { note in
                            noteRow(note, in: group.kind)
                        }
                    }
                } else {
                    let results = results
                    ForEach(results.aboveDraft) { noteRow($0, in: nil) }
                    if hasDraft { draftRow(mode) }
                    ForEach(results.belowDraft) { noteRow($0, in: nil) }
                }
            } else {
                emptyState
                    .padding(.vertical, 32)
                    .frame(maxWidth: .infinity)
                    .plainRow(insets: Self.rowInsets)
            }

            if trimmedQuery.isEmpty {
                footer
                    .plainRow(insets: EdgeInsets(top: 10, leading: 4, bottom: 16, trailing: 4))
            }
        }
        .listStyle(.plain)
        .contentMargins(.horizontal, Self.sideMargin, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.immediately)
        // Faded at the top only, into the lower half of the collections: at
        // the bottom the list runs on under the search, which floats over it.
        // Behind the collections it's over by the first row, which then needs
        // no room of its own to be clear of it.
        .scrollEdgeFade(insetContent: collections.isEmpty, fadesEnd: false,
                        startOverlap: collections.isEmpty ? 0 : chipsHeight / 2)
        .background(AppColors.background(for: colorScheme).ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: mode)
        .animation(.easeInOut(duration: 0.2), value: collection)
        .animation(.easeInOut(duration: 0.2), value: showsStorageWarning)
        // Unlinked later, it starts out in full.
        .onChange(of: settingsService.hasNotesFolder) { _, hasFolder in
            if hasFolder { warningShrunk = false }
        }
        .animation(.easeInOut(duration: 0.25), value: settingsService.recentlyDeleted)
        .safeAreaInset(edge: .top, spacing: 0) {
            // Out of the list, so they stay in reach and run edge to edge.
            if !collections.isEmpty {
                collectionChips
                    .walkthroughSpot(.collections, in: walkthrough)
                    .padding(.top, 2)
                    .padding(.bottom, 6)
                    // No background: the list's fade hides it behind the row.
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { chipsHeight = $0 }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { libraryControls }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showingSettings) {
            SettingsView(page: .library, walkthrough: walkthrough)
                .environmentObject(settingsService)
        }
        .sheet(item: $takesTarget, onDismiss: takeCounts.reload) { target in
            ScriptTakesSheet(scriptID: target.id)
        }
        .fullScreenCover(item: $recorder) { kind in
            RecorderView(kind: kind)
                // Passed on by hand: as an iPad app on a Mac, a full screen
                // cover doesn't inherit environment objects.
                .environmentObject(settingsService)
        }
        .sheet(item: $noteToCollect) { note in
            CollectionPicker(noteID: note.id, screen: Self.screen)
                // Passed on by hand: opened from a script's menu, the sheet
                // can come up without the library's environment objects.
                .environmentObject(settingsService)
        }
        .fileImporter(isPresented: $showingFilePicker, allowedContentTypes: filePick.contentTypes) { result in
            switch filePick {
            case .script: handleImport(result)
            case .folder: handleFolderPick(result)
            }
        }
        .modifier(LibraryAlerts(list: self))
        .onAppear {
            settingsService.syncNotesFolder()
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "LibraryView"
            ])
        }
        .task(id: sharedArrivals) {
            guard sharedArrivals > 0 else { return }
            // Once the list is back, if the editor was open over it.
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            await importShared()
        }
        .walkthroughTips(tips, in: walkthrough, available: canShowTips)
    }

    // MARK: Pieces

    /// Always shown while there's no storage folder, or it can't be reached,
    /// if only as a line.
    private var showsStorageWarning: Bool {
        !settingsService.hasNotesFolder || settingsService.notesFolderName == nil
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            modeMenu
        }

        ToolbarItem(placement: .topBarTrailing) {
            HeaderActions(colorScheme: colorScheme, menuLabel: "Library Options", walkthrough: walkthrough,
                          onMenuTap: {
                AnalyticsEvents.logButtonClick("library_menu", screen: Self.screen)
            }, onSettings: {
                AnalyticsEvents.logButtonClick("settings", screen: Self.screen)
                isSearching = false
                showingSettings = true
            }) {
                libraryMenuItems
            }
        }
    }

    private var canShowTips: Bool {
        path.isEmpty && !showingWatchCards && !showingSettings && !isSearching
            && !showingFilePicker && takesTarget == nil && recorder == nil && noteToCollect == nil
            && pendingOpen == nil && draftToDiscard == nil && noteToRename == nil
            && settingsService.recentlyDeleted == nil && !isImporting && !showingDeleteAll && !showingNewCollection
            && collectionToRename == nil && collectionToDelete == nil && errorMessage == nil
    }

    private var tips: WalkthroughCatalog {
        WalkthroughCatalog(page: .library, steps: WalkthroughGuide.library(
            showsStorageTip: showsStorageWarning,
            hasCollections: !collections.isEmpty,
            hasScripts: hasDraft || !notes.isEmpty
        ))
    }

    /// Teleprompter or cards: whose scripts the library shows. The bar shows
    /// the chosen mode's name.
    private var modeMenu: some View {
        // Plain buttons rather than a picker, so the menu shows no checkmark:
        // the bar already says which mode is on.
        Menu {
            ForEach(ScriptMode.allCases) { choice in
                Button {
                    AnalyticsEvents.logButtonClick("library_mode_\(choice.rawValue)", screen: Self.screen)
                    mode = choice
                } label: {
                    Label(choice.displayName, systemImage: choice.systemImage)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(mode.displayName)
                    .font(.theme(.headline))
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .fixedSize()
            .walkthroughSpot(.modeMenu, in: walkthrough)
        }
        .accessibilityLabel("Mode: \(mode.displayName)")
        .simultaneousGesture(TapGesture().onEnded {
            AnalyticsEvents.logButtonClick("library_mode_menu", screen: Self.screen)
        })
    }

    @ViewBuilder
    private var emptyState: some View {
        let secondary = AppColors.textSecondary(for: colorScheme)
        VStack(spacing: 6) {
            if !trimmedQuery.isEmpty {
                Text("No Results")
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Text("Nothing in your \(kindName.lowercased()) matches “\(trimmedQuery)”.")
                    .font(.theme(.subheadline))
                    .foregroundStyle(secondary)
            } else {
                Text(mode == .cards ? "No Decks Yet" : "No Scripts Yet")
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Text(mode == .cards
                     ? "Tap + below to start a deck of cards."
                     : "Tap + below to write a script for the teleprompter.")
                    .font(.theme(.subheadline))
                    .foregroundStyle(secondary)
            }
        }
        .multilineTextAlignment(.center)
    }

    private var footer: some View {
        LibraryFooter(colorScheme: colorScheme)
            .frame(maxWidth: .infinity)
    }

    /// Searching, recording and starting a script, together at the bottom,
    /// floating over the list. The search ends with the keyboard's Done key, or a
    /// scroll of the list.
    private var libraryControls: some View {
        VStack(spacing: 10) {
            undoBar
            HStack(spacing: 10) {
                searchRow
                    .glassedEffect(in: Capsule(), interactive: true)
                    .walkthroughSpot(.search, in: walkthrough)
                recordButton
                    .walkthroughSpot(.record, in: walkthrough)
                newButton
                    .walkthroughSpot(.newScript, in: walkthrough)
            }
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
    }

    /// The script just deleted, for as long as it can be brought back.
    @ViewBuilder
    private var undoBar: some View {
        if let deleted = settingsService.recentlyDeleted {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("“\(deleted.note.title)” deleted")
                        .font(.theme(.subheadline).weight(.semibold))
                        .lineLimit(1)
                    if takeCounts.count(for: deleted.note.id) > 0 {
                        Text("Its takes stay in Photos.")
                            .font(.theme(.caption))
                            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    }
                }
                Spacer(minLength: 8)
                Button {
                    AnalyticsEvents.logButtonClick("undo_delete", screen: Self.screen)
                    withAnimation { settingsService.undoDelete() }
                } label: {
                    Text("Undo")
                        .font(.theme(.subheadline).weight(.semibold))
                        .foregroundStyle(AppColors.blue(for: colorScheme))
                        .padding(.horizontal, 8)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.leading, 20)
            .padding(.trailing, 12)
            .frame(minHeight: 48)
            .glassedEffect(in: Capsule())
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    /// Opens the camera or the microphone, with no script to write first.
    private var recordButton: some View {
        Menu {
            Button {
                record(.video)
            } label: {
                Label("Record Video", systemImage: "camera")
            }
            Button {
                record(.audio)
            } label: {
                Label("Record Audio", systemImage: "mic")
            }
        } label: {
            Image(systemName: "camera")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Record Without a Script")
        .simultaneousGesture(TapGesture().onEnded {
            AnalyticsEvents.logButtonClick("library_record_menu", screen: Self.screen)
        })
        .glassedEffect(in: Circle(), interactive: true)
    }

    private func record(_ kind: RecorderKind) {
        AnalyticsEvents.logButtonClick("library_record_\(kind.rawValue)", screen: Self.screen)
        isSearching = false
        recorder = kind
    }

    /// Starts a script, from nothing or from a file.
    @ViewBuilder
    private var newButton: some View {
        let button = Menu {
            Button { startNew(mode) } label: {
                Label(mode == .cards ? "New Deck" : "New Script", systemImage: "square.and.pencil")
            }
            Button {
                AnalyticsEvents.logButtonClick("import_file_plus", screen: Self.screen)
                pick(.script)
            } label: {
                Label("Import File", systemImage: "arrow.down.doc")
            }
        } label: {
            Group {
                if isImporting {
                    ProgressView()
                        .tint(colorScheme == .dark ? .black : .white)
                } else {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .semibold))
                }
            }
                .foregroundStyle(colorScheme == .dark ? .black : .white)
                .frame(width: 48, height: 48)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add")
        .disabled(isImporting)
        .simultaneousGesture(TapGesture().onEnded {
            AnalyticsEvents.logButtonClick("library_new_menu", screen: Self.screen)
        })

        if #available(iOS 26.0, *) {
            button.glassEffect(.regular.tint(AppColors.green(for: colorScheme)).interactive(), in: Circle())
        } else {
            button.background(AppColors.green(for: colorScheme), in: Circle())
        }
    }

    private var searchRow: some View {
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
            TextField(searchPrompt, text: $query)
                .focused($isSearching)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .onSubmit {
                    AnalyticsEvents.logButtonClick("library_search_done", screen: Self.screen)
                    isSearching = false
                }
                .accessibilityLabel(searchPrompt)
            if !query.isEmpty {
                Button {
                    AnalyticsEvents.logButtonClick("library_search_clear", screen: Self.screen)
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .frame(width: 44, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear Search")
            }
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .frame(minHeight: 48)
    }

    private var searchPrompt: String {
        collection.map { String(localized: "Search \($0)", comment: "Search a library collection") }
            ?? String(localized: "Search")
    }

    @ViewBuilder
    private var libraryMenuItems: some View {
        Menu {
            Picker("Sort By", selection: $sort.loggingClicks("library_sort", screen: Self.screen)) {
                ForEach(LibrarySort.allCases) { Text($0.displayName).tag($0) }
            }
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
        Button {
            AnalyticsEvents.logButtonClick("import_file", screen: Self.screen)
            pick(.script)
        } label: {
            Label("Import File", systemImage: "arrow.down.doc")
        }
        Button {
            AnalyticsEvents.logButtonClick("new_collection", screen: Self.screen)
            beginNewCollection()
        } label: {
            Label("New Collection", systemImage: "rectangle.stack.badge.plus")
        }
        if let collection {
            Button {
                AnalyticsEvents.logButtonClick("rename_collection", screen: Self.screen)
                collectionTitle = collection
                collectionToRename = collection
            } label: {
                Label("Rename “\(collection)”", systemImage: "pencil")
            }
            Button(role: .destructive) {
                AnalyticsEvents.logButtonClick("delete_collection", screen: Self.screen)
                collectionToDelete = collection
            } label: {
                Label("Delete “\(collection)”", systemImage: "trash")
            }
        }

        Divider()

        Button(role: .destructive) {
            AnalyticsEvents.logButtonClick("delete_all_notes", screen: Self.screen)
            showingDeleteAll = true
        } label: {
            Label("Delete All Scripts", systemImage: "trash")
        }
        .disabled(settingsService.savedNotes.isEmpty)
    }

    private func pick(_ kind: FilePick) {
        filePick = kind
        showingFilePicker = true
    }

    private func beginNewCollection() {
        newCollectionName = ""
        showingNewCollection = true
    }

    // MARK: Rows

    /// All, then each collection, side by side and scrolling sideways, with one
    /// to make another. The chosen one is filled in, and the list below
    /// shows only what's in it.
    private var collectionChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(String(localized: "All", comment: "Library chip showing every script, in every collection"),
                         count: settingsService.savedNotes.filter { $0.mode == mode }.count,
                         isSelected: collection == nil) {
                        AnalyticsEvents.logButtonClick("library_collection_all", screen: Self.screen)
                        chosenCollection = ""
                    }
                    .id("")

                    ForEach(collections, id: \.self) { name in
                        collectionChip(name)
                            .id(name)
                    }

                    Button {
                        AnalyticsEvents.logButtonClick("new_collection_chip", screen: Self.screen)
                        beginNewCollection()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                            .frame(width: 36, height: 36)
                            .overlay(
                                Circle().stroke(AppColors.textSecondary(for: colorScheme).opacity(0.4),
                                                style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("New Collection")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 4)
            }
            .scrollEdgeFade(axis: .horizontal, length: 20, insetContent: false)
            // Back on a collection chosen further along, it's scrolled into view.
            .onAppear { proxy.scrollTo(collection ?? "", anchor: .center) }
        }
    }

    private func collectionChip(_ name: String) -> some View {
        let count = settingsService.savedNotes.filter { $0.collection == name && $0.mode == mode }.count
        return chip(name, count: count, isSelected: collection == name) {
            AnalyticsEvents.logButtonClick("library_collection_choose", screen: Self.screen)
            chosenCollection = name
        }
        .contextMenu {
            Button {
                AnalyticsEvents.logButtonClick("rename_collection_chip", screen: Self.screen)
                collectionTitle = name
                collectionToRename = name
            } label: {
                Label("Rename", systemImage: "pencil")
            }
            Button(role: .destructive) {
                AnalyticsEvents.logButtonClick("delete_collection_chip", screen: Self.screen)
                collectionToDelete = name
            } label: {
                Label("Delete Collection", systemImage: "trash")
            }
        }
    }

    /// A name and how many scripts it holds, filled in while it's the one chosen.
    private func chip(_ title: String, count: Int, isSelected: Bool,
                      action: @escaping () -> Void) -> some View {
        let background = AppColors.background(for: colorScheme)
        let primary = AppColors.textPrimary(for: colorScheme)
        return Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.theme(.subheadline).weight(.semibold))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.theme(.subheadline).monospacedDigit())
                    .opacity(0.6)
            }
            .foregroundStyle(isSelected ? background : primary)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background {
                if isSelected {
                    Capsule().fill(primary)
                } else {
                    Capsule().stroke(AppColors.textSecondary(for: colorScheme).opacity(0.3), lineWidth: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The script open in the editor, at the top: its draft if it isn't
    /// saved yet, or the saved note, showing what's written in it now.
    @ViewBuilder
    private var heroRow: some View {
        let text = settingsService.notes(for: mode)
        let plain = LibraryText.plain(text)
        if let note = openNote {
            let isUnsaved = settingsService.hasUnsavedChanges(in: mode)
            LibraryHero(
                title: note.title,
                preview: LibraryText.preview(ofPlain: plain),
                detail: [cardCount(of: text), LibraryText.date(note.updatedAt)].compactMap { $0 }.joined(separator: " · "),
                badge: isUnsaved ? String(localized: "Unsaved") : nil,
                isOnWatch: settingsService.watchNoteIDs.contains(note.id),
                collection: tag(for: note.collection),
                takes: takeCounts.count(for: note.id),
                recentTakes: takeCounts.recentTakes(for: note.id),
                colorScheme: colorScheme,
                onTakes: {
                    AnalyticsEvents.logButtonClick("library_takes_note", screen: Self.screen)
                    takesTarget = TakesTarget(id: note.id)
                }
            )
            .onTapGesture { open(note) }
            .walkthroughSpot(.scripts, in: walkthrough)
            .plainRow(insets: Self.heroInsets)
            .contextMenu { noteMenu(note) }
            .swipeActions(edge: .trailing) { noteTrailingActions(note) }
            .swipeActions(edge: .leading) { noteLeadingActions(note) }
        } else {
            let scriptID = mode == .cards ? settingsService.cardsScriptID : settingsService.teleprompterScriptID
            let title = mode == .cards ? String(localized: "New Deck") : String(localized: "New Script")
            LibraryHero(
                title: title,
                preview: LibraryText.preview(ofPlain: plain),
                detail: cardCount(of: text) ?? "",
                badge: String(localized: "Draft"),
                isOnWatch: false,
                collection: tag(for: settingsService.draftCollection(for: mode)),
                takes: takeCounts.count(for: scriptID),
                recentTakes: takeCounts.recentTakes(for: scriptID),
                colorScheme: colorScheme,
                onTakes: {
                    AnalyticsEvents.logButtonClick("library_takes_draft", screen: Self.screen)
                    takesTarget = TakesTarget(id: scriptID)
                }
            )
            .onTapGesture {
                AnalyticsEvents.logButtonClick("open_draft", screen: Self.screen)
                openDraft(mode)
            }
            .walkthroughSpot(.scripts, in: walkthrough)
            .plainRow(insets: Self.heroInsets)
            .contextMenu { draftMenu(mode) }
            .swipeActions(edge: .trailing) { draftTrailingActions(mode) }
        }
    }

    /// The draft as a row of its own, while the list is searched.
    private func draftRow(_ mode: ScriptMode) -> some View {
        let scriptID = mode == .cards ? settingsService.cardsScriptID : settingsService.teleprompterScriptID
        let title = mode == .cards ? String(localized: "New Deck") : String(localized: "New Script")
        let text = settingsService.notes(for: mode)
        let plain = LibraryText.plain(text)
        return LibraryScriptRow(
            title: title,
            preview: preview(ofPlain: plain),
            detail: [cardCount(of: text), String(localized: "Not saved yet")].compactMap { $0 }.joined(separator: " · "),
            badge: String(localized: "Draft"),
            isOnWatch: false,
            collection: tag(for: settingsService.draftCollection(for: mode)),
            takes: takeCounts.count(for: scriptID),
            recentTakes: takeCounts.recentTakes(for: scriptID),
            colorScheme: colorScheme,
            onTakes: {
                AnalyticsEvents.logButtonClick("library_takes_draft", screen: Self.screen)
                takesTarget = TakesTarget(id: scriptID)
            }
        )
        .onTapGesture {
            AnalyticsEvents.logButtonClick("open_draft", screen: Self.screen)
            openDraft(mode)
        }
        .walkthroughSpot(.scripts, in: walkthrough)
        .plainRow(insets: Self.scriptInsets)
        .contextMenu { draftMenu(mode) }
        .swipeActions(edge: .trailing) { draftTrailingActions(mode) }
    }

    @ViewBuilder
    private func draftMenu(_ mode: ScriptMode) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("open_draft_menu", screen: Self.screen)
            openDraft(mode)
        } label: {
            Label("Keep Writing", systemImage: "square.and.pencil")
        }
        Button(role: .destructive) {
            AnalyticsEvents.logButtonClick("discard_draft_menu", screen: Self.screen)
            draftToDiscard = mode
        } label: {
            Label("Discard", systemImage: "trash")
        }
    }

    @ViewBuilder
    private func draftTrailingActions(_ mode: ScriptMode) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("discard_draft_swipe", screen: Self.screen)
            draftToDiscard = mode
        } label: {
            Label("Discard", systemImage: "trash")
        }
        .tint(AppColors.red(for: colorScheme))
    }

    /// A date section's name, above its notes.
    private func groupHeader(_ title: String) -> some View {
        Text(title)
            .font(.theme(.footnote).weight(.semibold))
            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 22)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
            .plainRow(insets: Self.headerInsets)
    }

    private func noteRow(_ note: SavedNote, in group: LibraryDateGroup?) -> some View {
        let isOpen = settingsService.noteId(for: note.mode) == note.id
        let plain = LibraryText.plain(note.content)
        let date = sort == .created ? note.createdAt : note.updatedAt
        let when = group.map { LibraryText.date(date, in: $0) } ?? LibraryText.date(date)
        return LibraryScriptRow(
            title: note.title,
            preview: preview(ofPlain: plain),
            detail: [cardCount(of: note.content), when].compactMap { $0 }.joined(separator: " · "),
            badge: isOpen && settingsService.hasUnsavedChanges(in: note.mode) ? String(localized: "Unsaved") : nil,
            isOnWatch: settingsService.watchNoteIDs.contains(note.id),
            collection: tag(for: note.collection),
            takes: takeCounts.count(for: note.id),
            recentTakes: takeCounts.recentTakes(for: note.id),
            colorScheme: colorScheme,
            onTakes: {
                AnalyticsEvents.logButtonClick("library_takes_note", screen: Self.screen)
                takesTarget = TakesTarget(id: note.id)
            }
        )
        .onTapGesture { open(note) }
        .walkthroughSpot(.scripts, in: walkthrough)
        .plainRow(insets: Self.scriptInsets)
        .contextMenu { noteMenu(note) }
        .swipeActions(edge: .trailing) { noteTrailingActions(note) }
        .swipeActions(edge: .leading) { noteLeadingActions(note) }
    }

    @ViewBuilder
    private func noteTrailingActions(_ note: SavedNote) -> some View {
        Button {
            delete(note, from: "delete_note_swipe")
        } label: {
            Label("Delete", systemImage: "trash")
        }
        .tint(AppColors.red(for: colorScheme))
    }

    @ViewBuilder
    private func noteLeadingActions(_ note: SavedNote) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("add_to_collection_swipe", screen: Self.screen)
            noteToCollect = note
        } label: {
            Label("Add to Collection", systemImage: "rectangle.stack.badge.plus")
        }
        .tint(AppColors.purple(for: colorScheme))
        Button {
            AnalyticsEvents.logButtonClick("rename_note_swipe", screen: Self.screen)
            renameTitle = note.title
            noteToRename = note
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        .tint(.orange)
        Button {
            duplicate(note, from: "duplicate_note")
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }
        .tint(AppColors.blue(for: colorScheme))
    }
    @ViewBuilder
    private func noteMenu(_ note: SavedNote) -> some View {
        Button {
            open(note, from: "load_note_menu")
        } label: {
            Label("Open", systemImage: "square.and.pencil")
        }

        Button {
            AnalyticsEvents.logButtonClick("rename_note_menu", screen: Self.screen)
            renameTitle = note.title
            noteToRename = note
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            duplicate(note, from: "duplicate_note_menu")
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        Button {
            AnalyticsEvents.logButtonClick("add_to_collection_menu", screen: Self.screen)
            noteToCollect = note
        } label: {
            Label("Add to Collection", systemImage: "rectangle.stack.badge.plus")
        }

        ScriptShareLink(title: note.title, content: note.content)

        if watch.isWatchAppInstalled {
            let isOnWatch = settingsService.watchNoteIDs.contains(note.id)
            Button {
                AnalyticsEvents.logButtonClick(isOnWatch ? "watch_remove_note" : "watch_add_note", screen: Self.screen)
                settingsService.setOnWatch(!isOnWatch, noteID: note.id)
            } label: {
                Label(isOnWatch ? "Remove from Apple Watch" : "Keep on Apple Watch",
                      systemImage: isOnWatch ? "applewatch.slash" : "applewatch")
            }
        }

        Divider()

        Button(role: .destructive) {
            delete(note, from: "delete_note_menu")
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    /// How a script starts, or while searching, the words around the best
    /// match, with what was searched for standing out.
    private func preview(ofPlain plain: String) -> AttributedString {
        LibraryText.highlighting(search, in: LibraryText.snippet(ofPlain: plain, around: search),
                                 color: AppColors.textPrimary(for: colorScheme))
    }

    /// How many cards a deck has. Scripts aren't given a length.
    private func cardCount(of content: String) -> String? {
        guard mode == .cards else { return nil }
        let count = CueCards.cards(in: content).count
        return String(localized: "\(count) cards", comment: "How many cards a deck has")
    }

    /// A collection's name and its color, shown under All only: a
    /// collection chosen already says where everything listed is.
    private func tag(for name: String?) -> LibraryCollectionTag? {
        guard collection == nil, let name else { return nil }
        return LibraryCollectionTag(name: name,
                                    color: LibraryCollectionTag.color(of: name, in: settingsService.collections,
                                                                      colorScheme: colorScheme))
    }

    // MARK: Actions

    /// Open a saved note in the editor. One already open there keeps what's
    /// being written in it; any other replaces its mode's script, once the
    /// user agrees to lose what isn't saved.
    private func open(_ note: SavedNote, from button: String = "load_note") {
        AnalyticsEvents.logButtonClick(button, screen: Self.screen)
        openInEditor(note)
    }

    /// Open `note` in the editor, asking first if that loses unsaved changes.
    private func openInEditor(_ note: SavedNote) {
        if settingsService.noteId(for: note.mode) == note.id {
            openDraft(note.mode)
        } else if losesWork(in: note.mode) {
            pendingOpen = .note(note)
        } else {
            proceed(with: .note(note))
        }
    }

    /// Opening another script in `mode` would lose something: changes that
    /// aren't saved, or the takes of a draft. A sample nothing was done with
    /// isn't worth asking about.
    private func losesWork(in mode: ScriptMode) -> Bool {
        guard settingsService.hasUnsavedChanges(in: mode) else { return false }
        let scriptID = mode == .cards ? settingsService.cardsScriptID : settingsService.teleprompterScriptID
        return !settingsService.isDraftUntouchedSample(in: mode) || takeCounts.count(for: scriptID) > 0
    }

    /// Back to what's being written in `mode`, as it was left.
    private func openDraft(_ mode: ScriptMode) {
        settingsService.settings.scriptMode = mode
        path.append(.editor)
    }

    private func startNew(_ mode: ScriptMode) {
        AnalyticsEvents.logButtonClick(mode == .cards ? "new_deck" : "new_script", screen: Self.screen)
        if losesWork(in: mode) {
            pendingOpen = .new(mode)
        } else {
            proceed(with: .new(mode))
        }
    }

    fileprivate func proceed(with pending: PendingOpen) {
        switch pending {
        case .note(let note):
            settingsService.loadNote(note)
        case .new(let mode):
            settingsService.createNewNote(mode: mode, in: collection)
        }
        path.append(.editor)
    }

    /// Delete a script at once, with a few seconds to undo it.
    private func delete(_ note: SavedNote, from button: String) {
        AnalyticsEvents.logButtonClick(button, screen: Self.screen)
        withAnimation { settingsService.deleteNote(id: note.id) }
        UIAccessibility.post(notification: .announcement, argument: String(localized: "“\(note.title)” deleted"))
    }

    private func duplicate(_ note: SavedNote, from button: String) {
        AnalyticsEvents.logButtonClick(button, screen: Self.screen)
        if settingsService.duplicateNote(id: note.id) == nil {
            errorMessage = String(localized: "The script couldn't be duplicated. Try again.")
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            Task {
                if let note = await importFile(url) { openInEditor(note) }
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    /// Keep a file's words as a script, saying so if they can't be had.
    /// Read off the main thread, as a long PDF takes a while.
    private func importFile(_ url: URL) async -> SavedNote? {
        isImporting = true
        defer { isImporting = false }
        do {
            let text = try await Task.detached(priority: .userInitiated) { try ScriptFile.readText(from: url) }.value
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = String(localized: "That file is empty.")
                return nil
            }
            return importText(text, title: ScriptFile.title(for: url))
        } catch let error as ScriptFile.FileTooLarge {
            errorMessage = ScriptFile.sizeLimit(for: url) > ScriptFile.maxFileSize
                ? String(localized: "That file is larger than 100 MB, so it can't be imported.")
                : String(localized: "That file is larger than 10 MB, so it can't be imported.")
            Analytics.logEvent("file_too_large", parameters: [
                "source": "import",
                "size_mb": error.size / (1024 * 1024)
            ])
        } catch is DocumentText.NoText {
            errorMessage = String(localized: "There are no words to import in that file. It may be a scan or a picture.")
        } catch is DocumentText.Locked {
            errorMessage = String(localized: "That file has a password. Save a copy without one, then import that.")
        } catch {
            SupportDetails.recordProblem("Importing a .\(url.pathExtension.lowercased()) file", error)
            errorMessage = String(localized: "This file couldn't be read as text.")
        }
        return nil
    }

    private func importText(_ text: String, title: String?) -> SavedNote? {
        let content = TeleprompterParser.normalizingTags(in: text)
        let note = settingsService.importNote(title: title ?? SettingsService.title(from: content, mode: .teleprompter),
                                              content: content, collection: collection)
        if note == nil {
            errorMessage = String(localized: "The file couldn't be saved as a script. Try again.")
        }
        return note
    }

    /// Take in what was sent from the share sheet of other apps. One script
    /// is opened, so it's plain it came in; more are left in the list.
    private func importShared() async {
        // A long PDF can still be coming in when the app is opened again.
        guard !isTakingShared else { return }
        isTakingShared = true
        defer { isTakingShared = false }
        var notes: [SavedNote] = []
        for (item, entry) in SharedInbox.items() {
            let note: SavedNote?
            switch item {
            case .text(let text):
                note = importText(text, title: nil)
                // Kept to try again if it couldn't be saved.
                if note == nil { continue }
            case .file(let url):
                note = await importFile(url)
            }
            SharedInbox.remove(entry)
            AnalyticsEvents.logButtonClick("import_shared", screen: Self.screen)
            if let note { notes.append(note) }
        }
        guard let first = notes.first else { return }
        if notes.count == 1, errorMessage == nil {
            openInEditor(first)
        } else {
            mode = first.mode
        }
    }

    private func handleFolderPick(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            do {
                try settingsService.chooseNotesFolder(url)
            } catch {
                SupportDetails.recordProblem("Storage folder", error)
                errorMessage = String(localized: "This folder can't be used for your scripts.")
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    /// Why deleting scripts left files behind in the storage folder.
    fileprivate func undeletedFilesMessage(count: Int) -> String {
        if let folder = settingsService.notesFolderName {
            return count == 1
                ? String(localized: "Its file in “\(folder)” folder couldn't be deleted. CueCard will try again, and won't bring it back as notes.")
                : String(localized: "Their files in “\(folder)” folder couldn't be deleted. CueCard will try again, and won't bring them back as notes.")
        }
        return count == 1
            ? String(localized: "Its file will be deleted from the notes folder once it can be reached.")
            : String(localized: "Their files will be deleted from the notes folder once it can be reached.")
    }

    // MARK: Alerts

    /// Every alert the library asks with, kept apart from the list, which is
    /// already as much as the compiler takes at once.
    private struct LibraryAlerts: ViewModifier {
        let list: LibraryList

        func body(content: Content) -> some View {
            content
                .modifier(NoteAlerts(list: list))
                .modifier(CollectionAlerts(list: list))
                .modifier(StorageAlerts(list: list))
        }
    }

    private struct NoteAlerts: ViewModifier {
        let list: LibraryList

        private var settingsService: SettingsService { list.settingsService }

        func body(content: Content) -> some View {
            content
                .alert("Unsaved Changes", isPresented: Binding(
                    get: { list.pendingOpen != nil },
                    set: { if !$0 { list.pendingOpen = nil } }
                ), presenting: list.pendingOpen) { pending in
                    Button("Save and Continue") {
                        AnalyticsEvents.logButtonClick("unsaved_save_continue", screen: LibraryList.screen)
                        if settingsService.saveChanges(in: pending.mode) {
                            list.proceed(with: pending)
                        } else {
                            list.errorMessage = String(localized: "Your note couldn't be saved. Try again.")
                        }
                    }
                    Button("Keep Editing") {
                        AnalyticsEvents.logButtonClick("unsaved_keep_editing", screen: LibraryList.screen)
                        list.openDraft(pending.mode)
                    }
                    Button("Discard Changes", role: .destructive) {
                        AnalyticsEvents.logButtonClick("unsaved_discard", screen: LibraryList.screen)
                        list.proceed(with: pending)
                    }
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("unsaved_cancel", screen: LibraryList.screen)
                    }
                } message: { pending in
                    Text(unsavedMessage(for: pending.mode))
                }
                .alert("Discard Draft?", isPresented: Binding(
                    get: { list.draftToDiscard != nil },
                    set: { if !$0 { list.draftToDiscard = nil } }
                ), presenting: list.draftToDiscard) { mode in
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("discard_draft_cancel", screen: LibraryList.screen)
                    }
                    Button("Discard", role: .destructive) {
                        AnalyticsEvents.logButtonClick("discard_draft", screen: LibraryList.screen)
                        let current = settingsService.settings.scriptMode
                        settingsService.createNewNote(mode: mode)
                        settingsService.settings.scriptMode = current
                    }
                } message: { _ in
                    Text("It was never saved, so it can't be brought back.")
                }
                .alert("Rename Script", isPresented: Binding(
                    get: { list.noteToRename != nil },
                    set: { if !$0 { list.noteToRename = nil } }
                )) {
                    TextField("Title", text: list.$renameTitle.limitedToTitle())
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("rename_note_cancel", screen: LibraryList.screen)
                    }
                    Button("Rename") {
                        AnalyticsEvents.logButtonClick("rename_note_confirm", screen: LibraryList.screen)
                        guard let note = list.noteToRename else { return }
                        let title = list.renameTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !title.isEmpty, !settingsService.updateNote(id: note.id, title: title) {
                            list.errorMessage = String(localized: "The note couldn't be renamed. Try again.")
                        }
                    }
                }
                .alert("Something Went Wrong", isPresented: Binding(
                    get: { list.errorMessage != nil },
                    set: { if !$0 { list.errorMessage = nil } }
                )) {
                    Button("OK", role: .cancel) {
                        AnalyticsEvents.logButtonClick("library_error_ok", screen: LibraryList.screen)
                    }
                } message: {
                    Text(list.errorMessage ?? "")
                }
        }

        private func unsavedMessage(for mode: ScriptMode) -> String {
            if let id = settingsService.noteId(for: mode),
               let title = settingsService.savedNotes.first(where: { $0.id == id })?.title {
                return String(localized: "“\(title)” has changes that aren't saved. Opening another script in its place loses them.")
            }
            return mode == .cards
                ? String(localized: "The new deck you started isn't saved. Opening another in its place loses it.")
                : String(localized: "The new script you started isn't saved. Opening another in its place loses it.")
        }
    }

    private struct CollectionAlerts: ViewModifier {
        let list: LibraryList

        private var settingsService: SettingsService { list.settingsService }

        func body(content: Content) -> some View {
            content
                .alert("New Collection", isPresented: list.$showingNewCollection) {
                    TextField("Name", text: list.$newCollectionName)
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("new_collection_cancel", screen: LibraryList.screen)
                    }
                    Button("Create") {
                        AnalyticsEvents.logButtonClick("new_collection_create", screen: LibraryList.screen)
                        guard let name = settingsService.createCollection(named: list.newCollectionName) else {
                            list.errorMessage = String(localized: "There's already a collection with that name, or the name can't be used.")
                            return
                        }
                        // Opened on the new collection, so what's made next goes in it.
                        list.chosenCollection = name
                    }
                }
                .alert("Rename Collection", isPresented: Binding(
                    get: { list.collectionToRename != nil },
                    set: { if !$0 { list.collectionToRename = nil } }
                )) {
                    TextField("Name", text: list.$collectionTitle)
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("rename_collection_cancel", screen: LibraryList.screen)
                    }
                    Button("Rename") {
                        AnalyticsEvents.logButtonClick("rename_collection_confirm", screen: LibraryList.screen)
                        guard let name = list.collectionToRename else { return }
                        guard settingsService.renameCollection(name, to: list.collectionTitle) else {
                            list.errorMessage = String(localized: "There's already a collection with that name, or the name can't be used.")
                            return
                        }
                        // The chosen collection stays chosen under its new name.
                        if list.collection == name, let renamed = settingsService.collections.first(where: {
                            $0 == ScriptFile.collectionName(from: list.collectionTitle)
                        }) {
                            list.chosenCollection = renamed
                        }
                    }
                }
                .alert("Delete “\(list.collectionToDelete ?? "")” Collection?", isPresented: Binding(
                    get: { list.collectionToDelete != nil },
                    set: { if !$0 { list.collectionToDelete = nil } }
                ), presenting: list.collectionToDelete) { name in
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("delete_collection_cancel", screen: LibraryList.screen)
                    }
                    Button("Delete Collection", role: .destructive) {
                        AnalyticsEvents.logButtonClick("delete_collection_confirm", screen: LibraryList.screen)
                        settingsService.deleteCollection(name)
                        if list.collection == name { list.chosenCollection = "" }
                    }
                } message: { _ in
                    Text("The scripts in it aren't deleted. They stay in All.")
                }
        }
    }

    private struct StorageAlerts: ViewModifier {
        let list: LibraryList

        private var settingsService: SettingsService { list.settingsService }

        func body(content: Content) -> some View {
            content
                // An alert rather than a confirmation dialog, which leaves
                // Cancel out where it opens as a popover.
                .alert("Delete All Scripts?", isPresented: list.$showingDeleteAll) {
                    Button("Cancel", role: .cancel) {
                        AnalyticsEvents.logButtonClick("delete_all_notes_cancel", screen: LibraryList.screen)
                    }
                    Button("Delete All", role: .destructive) {
                        AnalyticsEvents.logButtonClick("delete_all_notes_confirm", screen: LibraryList.screen)
                        let count = settingsService.savedNotes.count
                        if !settingsService.deleteAllNotes() {
                            list.errorMessage = String(localized: "Your notes were deleted. \(list.undeletedFilesMessage(count: count))")
                        }
                    }
                } message: {
                    if let folder = settingsService.notesFolderName {
                        Text("Every saved script and its file in “\(folder)” folder will be deleted. This can't be undone.")
                    } else {
                        Text("Every saved script will be deleted. This can't be undone.")
                    }
                }
        }
    }
}

// MARK: - Rows

private extension View {
    /// A row of the library's list drawn on its own, with no background or
    /// separator from the list.
    func plainRow(insets: EdgeInsets) -> some View {
        listRowInsets(insets)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// A script or deck in the list, with nothing around it but a line below:
/// its title, how it starts, a deck's card count and when it was edited, and
/// the takes recorded with it, which open from here.
private struct LibraryScriptRow: View {
    let title: String
    /// How it starts, or while searching, the words around what was found.
    let preview: AttributedString
    let detail: String
    /// Draft or Unsaved, marked with a dot before the title.
    let badge: String?
    let isOnWatch: Bool
    let collection: LibraryCollectionTag?
    let takes: Int
    let recentTakes: [PHAsset]
    let colorScheme: ColorScheme
    let onTakes: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if badge != nil {
                    Circle()
                        .fill(AppColors.yellow(for: colorScheme))
                        .frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .lineLimit(1)
            }

            if !preview.characters.isEmpty {
                Text(preview)
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .lineLimit(2)
            }

            LibraryMetaLine(detail: detail, isOnWatch: isOnWatch, collection: collection,
                            colorScheme: colorScheme)
                .padding(.top, 2)

            if takes > 0 {
                LibraryTakeStrip(takes: takes, recentTakes: recentTakes,
                                 frameSize: CGSize(width: 24, height: 32), cornerRadius: 6,
                                 colorScheme: colorScheme, onTakes: onTakes)
                    .padding(.top, 4)
            }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { LibraryHairline(colorScheme: colorScheme) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(badge ?? "")
        .accessibilityAddTraits(.isButton)
        .accessibilityActions {
            if takes > 0 {
                Button(String(localized: "Show Takes"), action: onTakes)
            }
        }
    }
}

/// The script open in the editor, larger, at the top of the list, opened
/// to keep writing.
private struct LibraryHero: View {
    let title: String
    let preview: String
    let detail: String
    /// Draft or Unsaved, marked with a dot at the start of the details.
    let badge: String?
    let isOnWatch: Bool
    let collection: LibraryCollectionTag?
    let takes: Int
    let recentTakes: [PHAsset]
    let colorScheme: ColorScheme
    let onTakes: () -> Void

    var body: some View {
        let primary = AppColors.textPrimary(for: colorScheme)
        let secondary = AppColors.textSecondary(for: colorScheme)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let badge {
                    Circle()
                        .fill(AppColors.yellow(for: colorScheme))
                        .frame(width: 7, height: 7)
                    Text(badge)
                        .fontWeight(.semibold)
                        .foregroundStyle(AppColors.yellow(for: colorScheme))
                    Text(verbatim: "·")
                }
                LibraryMetaLine(detail: detail, isOnWatch: isOnWatch, collection: collection,
                                colorScheme: colorScheme)
            }
            .font(.theme(.caption))
            .foregroundStyle(secondary)

            Text(title)
                .font(.theme(.title2).bold())
                .foregroundStyle(primary)
                .lineLimit(2)

            if !preview.isEmpty {
                Text(preview)
                    .font(.theme(.subheadline))
                    .foregroundStyle(secondary)
                    .lineLimit(3)
            }

            if takes > 0 {
                LibraryTakeStrip(takes: takes, recentTakes: recentTakes,
                                 frameSize: CGSize(width: 30, height: 40), cornerRadius: 7,
                                 colorScheme: colorScheme, onTakes: onTakes)
                    .padding(.top, 10)
            }
        }
        .padding(.top, 6)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { LibraryHairline(colorScheme: colorScheme) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
    }
}

/// A deck's card count and when it was edited, whether it's on the watch,
/// and its collection.
private struct LibraryMetaLine: View {
    let detail: String
    let isOnWatch: Bool
    let collection: LibraryCollectionTag?
    let colorScheme: ColorScheme

    var body: some View {
        HStack(spacing: 8) {
            if !detail.isEmpty {
                Text(detail)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if isOnWatch {
                Image(systemName: "applewatch")
                    .imageScale(.small)
                    .accessibilityLabel(String(localized: "On Apple Watch"))
            }
            if let collection {
                HStack(spacing: 5) {
                    Circle()
                        .fill(collection.color)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(collection.name)
                        .lineLimit(1)
                }
            }
        }
        .font(.theme(.caption))
        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
    }
}

/// Pictures of a script's newest takes, side by side, with how many more
/// there are. Opens its takes.
private struct LibraryTakeStrip: View {
    let takes: Int
    /// Newest first.
    let recentTakes: [PHAsset]
    let frameSize: CGSize
    let cornerRadius: CGFloat
    let colorScheme: ColorScheme
    let onTakes: () -> Void

    var body: some View {
        Button(action: onTakes) {
            HStack(spacing: 3) {
                if recentTakes.isEmpty {
                    Image(systemName: "film.stack")
                    Text(verbatim: "\(takes)")
                } else {
                    ForEach(recentTakes, id: \.localIdentifier) { asset in
                        TakeThumbnail(asset: asset, size: frameSize, cornerRadius: cornerRadius)
                    }
                    if takes > recentTakes.count {
                        Text(verbatim: "+\(takes - recentTakes.count)")
                            .padding(.leading, 4)
                    }
                }
            }
            .font(.theme(.caption).weight(.semibold))
            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(String(localized: "\(takes) Takes", comment: "How many videos were recorded with a script"))
    }
}

/// The thin line under each script in the list.
private struct LibraryHairline: View {
    let colorScheme: ColorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(AppColors.textPrimary(for: colorScheme).opacity(colorScheme == .dark ? 0.14 : 0.12))
            .frame(height: 1 / displayScale)
    }
}

/// A collection named beside a script, with a dot of its color.
private struct LibraryCollectionTag {
    let name: String
    let color: Color

    /// Each collection's color, by the order the collections were made in,
    /// so it stays the same as more are made.
    static func color(of name: String, in collections: [String], colorScheme: ColorScheme) -> Color {
        let palette: [Color] = [
            AppColors.blue(for: colorScheme),
            AppColors.purple(for: colorScheme),
            AppColors.pink(for: colorScheme),
            AppColors.red(for: colorScheme),
            AppColors.green(for: colorScheme),
            .orange
        ]
        let index = collections.firstIndex { $0.caseInsensitiveCompare(name) == .orderedSame } ?? 0
        return palette[index % palette.count]
    }
}

/// When a script was edited or made, as the sections of the library.
private enum LibraryDateGroup: Equatable {
    case today, yesterday, week, month, earlier

    init(_ date: Date, now: Date, calendar: Calendar = .current) {
        if calendar.isDateInToday(date) {
            self = .today
        } else if calendar.isDateInYesterday(date) {
            self = .yesterday
        } else {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                               to: calendar.startOfDay(for: now)).day ?? 0
            self = days < 7 ? .week : days < 30 ? .month : .earlier
        }
    }

    var title: String {
        switch self {
        case .today: return String(localized: "Today", comment: "Library section of scripts edited today")
        case .yesterday: return String(localized: "Yesterday")
        case .week: return String(localized: "Previous 7 Days", comment: "Library section of scripts edited this past week")
        case .month: return String(localized: "Previous 30 Days", comment: "Library section of scripts edited this past month")
        case .earlier: return String(localized: "Earlier", comment: "Library section of scripts edited over a month ago")
        }
    }
}

/// Notes listed together, under a date section's name or none.
private struct LibraryGroup: Identifiable {
    let kind: LibraryDateGroup?
    var notes: [SavedNote]

    var id: String { notes.first?.id.uuidString ?? "" }
}

// MARK: - Collections

/// Puts a note in one of the collections, or a new one named here, or takes
/// it out of the one it's in.
private struct CollectionPicker: View {
    let noteID: UUID
    let screen: String

    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var newName = ""
    @State private var errorMessage: String?

    private var current: String? {
        settingsService.savedNotes.first { $0.id == noteID }?.collection
    }

    private var collections: [String] {
        settingsService.collections.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    ForEach(collections, id: \.self) { name in
                        Button {
                            AnalyticsEvents.logButtonClick("add_to_collection_choose", screen: screen)
                            put(in: name)
                        } label: {
                            HStack {
                                Label(name, systemImage: "rectangle.stack")
                                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                                Spacer()
                                if current == name {
                                    Image(systemName: "checkmark")
                                        .font(.theme(.body).weight(.semibold))
                                        .foregroundStyle(AppColors.green(for: colorScheme))
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(current == name ? .isSelected : [])
                    }

                    HStack(spacing: 12) {
                        Image(systemName: "plus")
                            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        TextField("New Collection", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(create)
                    }
                }

                if let current {
                    Section {
                        Button(role: .destructive) {
                            AnalyticsEvents.logButtonClick("remove_from_collection", screen: screen)
                            put(in: nil)
                        } label: {
                            Text("Remove from “\(current)”")
                        }
                        .foregroundStyle(AppColors.red(for: colorScheme))
                    }
                }
            }
            .themedNavigationTitle("Add to Collection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        AnalyticsEvents.logButtonClick("add_to_collection_cancel", screen: screen)
                        dismiss()
                    }
                }
            }
            .alert("Something Went Wrong", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {
                    AnalyticsEvents.logButtonClick("add_to_collection_error_ok", screen: screen)
                }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .themedSheet()
        .presentationDetents([.medium, .large])
    }

    private func put(in collection: String?) {
        if settingsService.moveNote(id: noteID, toCollection: collection) {
            dismiss()
        } else {
            errorMessage = String(localized: "The script couldn't be added to the collection. Try again.")
        }
    }

    private func create() {
        guard !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        AnalyticsEvents.logButtonClick("add_to_collection_new", screen: screen)
        guard let name = settingsService.createCollection(named: newName) else {
            errorMessage = String(localized: "There's already a collection with that name, or the name can't be used.")
            return
        }
        put(in: name)
    }
}

// MARK: - Storage

/// Says plainly that scripts are lost with the app until there's a storage
/// folder, and offers to choose one. Not Now shrinks it to a line, but it
/// can't be put away. With a folder that can't be reached, says that.
/// Drawn like a row of the list: no card, the yellow dot of what isn't
/// kept safe yet, and a line below.
private struct LibraryStorageBanner: View {
    /// There's a folder, but it can't be reached.
    let isUnreachable: Bool
    /// On one line, after Not Now.
    let isShrunk: Bool
    let colorScheme: ColorScheme
    let onChoose: () -> Void
    let onNotNow: () -> Void

    var body: some View {
        Group {
            if isShrunk {
                line
            } else {
                full
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { LibraryHairline(colorScheme: colorScheme) }
    }

    private var line: some View {
        Button(action: onChoose) {
            HStack(spacing: 6) {
                Circle()
                    .fill(AppColors.yellow(for: colorScheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text("Not Backed Up")
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                Spacer(minLength: 8)
                Text("Choose Folder")
                    .fontWeight(.semibold)
                    .foregroundStyle(AppColors.yellow(for: colorScheme))
            }
            .font(.theme(.subheadline))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }

    private var full: some View {
        let yellow = AppColors.yellow(for: colorScheme)
        let secondary = AppColors.textSecondary(for: colorScheme)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(yellow)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(isUnreachable ? "Storage Folder Can't Be Reached" : "Your Scripts Aren't Backed Up")
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Text(isUnreachable
                 ? "Your scripts are only kept in CueCard until it's back. Choose it again if it moved."
                 : "If CueCard is deleted, your scripts go with it. Choose a folder on this iPhone or in iCloud Drive to keep each one as a file.")
                .font(.theme(.subheadline))
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 20) {
                Button(action: onChoose) {
                    Text(isUnreachable ? "Choose Folder Again" : "Choose Folder")
                        .foregroundStyle(yellow)
                }
                if !isUnreachable {
                    Button(action: onNotNow) {
                        Text("Not Now")
                            .foregroundStyle(secondary)
                    }
                }
            }
            .font(.theme(.subheadline).weight(.semibold))
            .buttonStyle(.borderless)
            .padding(.top, 4)
        }
        .padding(.vertical, 14)
    }
}

/// Where scripts are kept, at the end of the library, with anything the
/// storage folder couldn't take. Its controls are in Settings.
private struct LibraryFooter: View {
    @EnvironmentObject var settingsService: SettingsService
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 10) {
            if let warning = oversizedFilesWarning {
                line(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppColors.yellow(for: colorScheme))
            }
            if let warning = undeletedFilesWarning {
                line(warning, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppColors.yellow(for: colorScheme))
            }
            line(storageText, systemImage: "lock.fill")
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        }
        .font(.theme(.caption))
        .multilineTextAlignment(.center)
    }

    /// An icon beside its text, close and centered on each other.
    private func line(_ text: Text, systemImage: String) -> some View {
        HStack(alignment: .center, spacing: 4) {
            Image(systemName: systemImage)
                .imageScale(.small)
            text
        }
    }

    private func line(_ text: String, systemImage: String) -> some View {
        line(Text(text), systemImage: systemImage)
    }

    private var storageText: Text {
        if settingsService.notesFolderIsInICloud {
            Text("Your scripts stay in your iCloud Drive.")
        } else if settingsService.hasNotesFolder && settingsService.notesFolderName == nil {
            Text("The storage folder can't be reached, so your scripts stay only on your device until it's back.")
        } else {
            Text("Your scripts stay on your device.")
        }
    }

    /// Files in the storage folder that were too large to bring in, if any.
    private var oversizedFilesWarning: String? {
        let files = settingsService.notesFolderOversizedFiles
        guard let first = files.first else { return nil }
        if files.count == 1 {
            return String(localized: "“\(first)” is larger than 10 MB, so it wasn't added to your notes.")
        }
        return String(localized: "\(files.count) files in the notes folder are larger than 10 MB, so they weren't added to your notes.")
    }

    /// Files of deleted scripts still in the storage folder, if any.
    private var undeletedFilesWarning: String? {
        let files = settingsService.notesFolderUndeletedFiles
        guard let first = files.first else { return nil }
        if files.count == 1 {
            return String(localized: "“\(first)” couldn't be deleted from the notes folder. Its note stays deleted.")
        }
        return String(localized: "\(files.count) files couldn't be deleted from the notes folder. Their notes stay deleted.")
    }
}

// MARK: - Takes

/// The takes of a script opened from the library or the camera, rather than
/// the editor.
struct ScriptTakesSheet: View {
    @StateObject private var library: TakesLibrary
    /// The take to play right away.
    private let playing: String?

    init(scriptID: UUID, playing: String? = nil) {
        self.playing = playing
        _library = StateObject(wrappedValue: {
            let library = TakesLibrary()
            library.load(scriptID: scriptID)
            return library
        }())
    }

    var body: some View {
        TakesView(library: library, playsFirst: playing)
    }
}

// MARK: - Text

enum LibraryText {
    /// A script's words, without card breaks, images, anchors or emphasis
    /// markers, for searching and previews.
    static func plain(_ content: String) -> String {
        RichText.plain(TeleprompterParser.removingAnchors(from: TeleprompterParser.removingImages(
            from: CueCards.removingSeparators(from: content))))
    }

    /// The start of a script, on one line.
    static func preview(of content: String) -> String {
        preview(ofPlain: plain(content))
    }

    /// The start of a script's words, already `plain`, on one line.
    static func preview(ofPlain plain: String) -> String {
        String(plain.trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// The words around the best match, on one line, or how the script starts.
    static func snippet(ofPlain plain: String, around search: LibrarySearch) -> String {
        guard !search.isEmpty, let match = search.bestMatch(in: .init(plain)) else { return preview(ofPlain: plain) }
        var start = plain.index(match, offsetBy: -30, limitedBy: plain.startIndex) ?? plain.startIndex
        // From a whole word, if there's one before the match.
        if start > plain.startIndex, let space = plain[start..<match].firstIndex(where: \.isWhitespace) {
            start = plain.index(after: space)
        }
        let end = plain.index(match, offsetBy: 130, limitedBy: plain.endIndex) ?? plain.endIndex
        let words = plain[start..<end].replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return start == plain.startIndex ? words : "…" + words
    }

    /// `text` with the words searched for bold and in `color`.
    static func highlighting(_ search: LibrarySearch, in text: String, color: Color) -> AttributedString {
        var result = AttributedString(text)
        guard !search.isEmpty else { return result }
        for match in search.matches(in: .init(text)) {
            guard let match = Range(match, in: result) else { continue }
            result[match].foregroundColor = color
            result[match].inlinePresentationIntent = .stronglyEmphasized
        }
        return result
    }

    /// When a script was edited, as told under its date section: the time
    /// today, nothing yesterday, the weekday this past week, or the date.
    fileprivate static func date(_ date: Date, in group: LibraryDateGroup) -> String? {
        switch group {
        case .today: return date.formatted(date: .omitted, time: .shortened)
        case .yesterday: return nil
        case .week: return date.formatted(.dateTime.weekday(.wide))
        case .month, .earlier: return date.formatted(date: .abbreviated, time: .omitted)
        }
    }

    /// The time today, Yesterday, or the date.
    static func date(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Sharing

/// Share a script as text, or — with images in it — as a TextPack, so they
/// go with it.
struct ScriptShareLink: View {
    let title: String?
    let content: String

    var body: some View {
        let subject = title ?? String(localized: "Speech")
        if content.contains("[image"), !TeleprompterParser.imageMatches(in: content).isEmpty {
            ShareLink(item: ScriptPackage(title: title, content: content),
                      subject: Text(subject), preview: SharePreview(subject)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        } else {
            ShareLink(item: TeleprompterParser.normalizingTags(in: content), subject: Text(subject)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .disabled(content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

#Preview {
    LibraryView()
        .environmentObject(SettingsService.shared)
        .environmentObject(RemoteNotificationService.shared)
}
