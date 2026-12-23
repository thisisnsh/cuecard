import SwiftUI
import Photos
import UniformTypeIdentifiers
import FirebaseAnalytics

/// Where a library screen leads.
enum LibraryRoute: Hashable, Codable {
    case editor
}

/// The Scripts tab: every saved script and deck in one list, with the takes
/// recorded with each. A script opens into the editor from here. It opens
/// again on the editor if it was left there, even after the app was quit.
struct LibraryView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [LibraryRoute] = Self.restoredPath()
    @StateObject private var takeCounts = TakeCounts()

    /// The screens open over the top of the library, kept as they change.
    /// Not scene storage, which is let go of when the app is quit.
    private static let pathKey = "library_path"

    /// The screens the library was left on.
    private static func restoredPath() -> [LibraryRoute] {
        guard let data = UserDefaults.standard.data(forKey: pathKey),
              let saved = try? JSONDecoder().decode([LibraryRoute].self, from: data) else { return [] }
        return saved
    }

    /// Open the app on the editor, whatever it was left on.
    static func opensOnEditor() {
        UserDefaults.standard.set(try? JSONEncoder().encode([LibraryRoute.editor]), forKey: pathKey)
    }

    var body: some View {
        NavigationStack(path: $path) {
            LibraryList(path: $path, takeCounts: takeCounts)
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .editor:
                        HomeView()
                    }
                }
        }
        .onAppear { takeCounts.reload() }
        .onChange(of: scenePhase) {
            if scenePhase == .active { takeCounts.reload() }
        }
        // Back from the editor, there may be new takes or a new note.
        .onChange(of: path) {
            if !path.contains(.editor) { takeCounts.reload() }
            UserDefaults.standard.set(try? JSONEncoder().encode(path), forKey: Self.pathKey)
        }
    }
}

// MARK: - Sorting and filtering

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

/// What the list is narrowed to, with the chips at its top.
private enum LibraryFilter: Hashable {
    case all
    case mode(ScriptMode)
    case collection(String)
}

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

/// The script whose takes are open.
private struct TakesTarget: Identifiable {
    let id: UUID
}

/// Something written about a take, for the search to find.
private struct TakeNote: Identifiable {
    let scriptID: UUID
    let takeID: String
    let scriptTitle: String
    /// Its note and its tags.
    let text: String

    var id: String { scriptID.uuidString + takeID }
}

// MARK: - List

private struct LibraryList: View {
    @Binding var path: [LibraryRoute]
    @ObservedObject var takeCounts: TakeCounts

    @EnvironmentObject var settingsService: SettingsService
    @EnvironmentObject var notifications: RemoteNotificationService
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var watch = WatchSessionService.shared

    @AppStorage("library_sort") private var sort: LibrarySort = .edited
    /// The mode chosen, or empty for both.
    @AppStorage("library_kind") private var chosenKind = ""
    /// The collection chosen, or empty for none.
    @AppStorage("library_collection") private var chosenCollection = ""
    /// Keeping a copy of the scripts in a folder has been offered.
    @AppStorage("library_folder_offered") private var folderOffered = false

    @State private var launcher = ReaderLauncher()
    @State private var query = ""
    @State private var takeNotes: [TakeNote] = []
    /// What the file picker is choosing. One picker serves both, as a view
    /// with two `.fileImporter`s can leave one of them never showing.
    @State private var filePick: FilePick = .script
    @State private var showingFilePicker = false
    @State private var showingFolderOffer = false
    /// Choose a Folder was tapped: the picker opens once the offer has gone.
    @State private var picksFolderNext = false
    @State private var showingDeleteAll = false
    @State private var noteToRename: SavedNote?
    @State private var renameTitle = ""
    @State private var showingNewCollection = false
    @State private var newCollectionName = ""
    @State private var collectionToRename: String?
    @State private var collectionToDelete: String?
    @State private var collectionTitle = ""
    @State private var takesTarget: TakesTarget?
    /// The note being put in a collection.
    @State private var noteToCollect: SavedNote?
    @State private var errorMessage: String?

    private static let screen = "library"
    /// Scripts of the user's own before keeping a copy of them is offered.
    private static let notesBeforeFolderOffer = 3

    // MARK: What's shown

    /// A collection deleted since it was chosen is All.
    private var filter: LibraryFilter {
        if settingsService.collections.contains(chosenCollection) { return .collection(chosenCollection) }
        return ScriptMode(rawValue: chosenKind).map(LibraryFilter.mode) ?? .all
    }

    private var collection: String? {
        if case .collection(let name) = filter { return name }
        return nil
    }

    private func choose(_ filter: LibraryFilter) {
        withAnimation {
            switch filter {
            case .all:
                chosenKind = ""
                chosenCollection = ""
            case .mode(let mode):
                chosenKind = mode.rawValue
                chosenCollection = ""
            case .collection(let name):
                chosenKind = ""
                chosenCollection = name
            }
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    private func notes(in filter: LibraryFilter) -> [SavedNote] {
        switch filter {
        case .all: settingsService.savedNotes
        case .mode(let mode): settingsService.savedNotes.filter { $0.mode == mode }
        case .collection(let name): settingsService.savedNotes.filter { $0.collection == name }
        }
    }

    /// The notes shown, matching the search, in the chosen order.
    private var notes: [SavedNote] {
        let shown = notes(in: filter).filter { matches($0) }
        switch sort {
        case .edited: return shown.sorted { $0.updatedAt > $1.updatedAt }
        case .created: return shown.sorted { $0.createdAt > $1.createdAt }
        case .title: return shown.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }

    private func matches(_ note: SavedNote) -> Bool {
        guard !trimmedQuery.isEmpty else { return true }
        return note.title.localizedStandardContains(trimmedQuery)
            || LibraryText.plain(note.content).localizedStandardContains(trimmedQuery)
    }

    private var collections: [String] {
        settingsService.collections.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The script last open in the editor, at the top of the whole list.
    private var openNote: SavedNote? {
        guard filter == .all, settingsService.savedNotes.count > 1 else { return nil }
        return settingsService.currentNote
    }

    /// The notes listed below the open script, in sections by when they were
    /// edited or made while sorted by date. Sorted by title, they're one list.
    private func groups(of notes: [SavedNote]) -> [LibraryGroup] {
        let openID = openNote?.id
        let listed = notes.filter { $0.id != openID }
        guard sort != .title else { return listed.isEmpty ? [] : [LibraryGroup(kind: nil, notes: listed)] }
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

    // MARK: Body

    var body: some View {
        list
            .themedLargeTitle("Scripts")
            .toolbar { toolbar }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: searchPrompt)
            .autocorrectionDisabled()
            .task(id: trimmedQuery.isEmpty) { loadTakeNotes() }
            .safeAreaInset(edge: .bottom, spacing: 0) { undoBar }
            .animation(.default, value: settingsService.recentlyDeleted)
            .modifier(LibrarySheets(list: self))
            .modifier(LibraryAlerts(list: self))
            .readers(launcher, onClose: takeCounts.reload)
            .onAppear {
                settingsService.syncNotesFolder()
                Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                    AnalyticsParameterScreenName: Self.screen,
                    AnalyticsParameterScreenClass: "LibraryView"
                ])
            }
            .task(id: path.isEmpty) { await offerFolder() }
    }

    private var list: some View {
        ThemedList {
            if let notification = notifications.notification(for: .homeBanner) {
                Section {
                    NotificationBanner(notification: notification)
                        .bareRow()
                }
            }

            if trimmedQuery.isEmpty {
                scripts
            } else {
                results
            }
        }
        .listSectionSpacing(.compact)
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder
    private var scripts: some View {
        let notes = notes
        if settingsService.hasNotesFolder && settingsService.notesFolderName == nil {
            unreachableFolder
        }

        if !settingsService.savedNotes.isEmpty || !collections.isEmpty {
            Section {
                filterChips
                    .bareRow()
            }
        }

        if let openNote {
            Section {
                hero(openNote)
            } header: {
                header(Text("Pick Up Where You Left Off"))
            }
        }

        ForEach(groups(of: notes)) { group in
            Section {
                ForEach(group.notes) { note in
                    row(note, in: group.kind)
                }
            } header: {
                if let title = group.kind?.title { header(Text(title)) }
            }
        }

        if notes.isEmpty {
            Section {
                emptyState
                    .bareRow()
            }
        }

        if let collection {
            Section {
                newMenu {
                    Label("New in \(collection)", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(.tint)
            }
        }

        if !settingsService.savedNotes.isEmpty {
            Section {
                LibraryFooter(colorScheme: colorScheme)
                    .frame(maxWidth: .infinity)
                    .bareRow()
            }
        }
    }

    private func header(_ title: Text) -> some View {
        title
            .font(.theme(.subheadline).weight(.semibold))
            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            .textCase(nil)
    }

    /// The scripts, then the takes, that the search finds.
    @ViewBuilder
    private var results: some View {
        let notes = notes
        let takes = takeNotes.filter { $0.text.localizedStandardContains(trimmedQuery) }
        if notes.isEmpty && takes.isEmpty {
            Section {
                ContentUnavailableView.search(text: trimmedQuery)
                    .bareRow()
            }
        }
        if !notes.isEmpty {
            Section {
                ForEach(notes) { row($0, in: nil) }
            } header: {
                header(Text("In Your Scripts"))
            }
        }
        if !takes.isEmpty {
            Section {
                ForEach(takes) { take in
                    takeRow(take)
                }
            } header: {
                header(Text("In Your Takes"))
            }
        }
    }

    private var searchPrompt: Text {
        if let collection {
            return Text("Search \(collection)", comment: "Search a library collection")
        }
        return Text("Search")
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            newMenu {
                Label("New", systemImage: "plus")
            }
            Menu {
                libraryMenuItems
            } label: {
                Label("Library Options", systemImage: "ellipsis")
            }
        }
    }

    /// What to start writing, or bring in.
    private func newMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            Button {
                startNew(.teleprompter)
            } label: {
                Text("Script")
                Text("Scrolls as you read it out")
                Image(systemName: ScriptMode.teleprompter.systemImage)
            }
            Button {
                startNew(.cards)
            } label: {
                Text("Cards")
                Text("One thought at a time")
                Image(systemName: ScriptMode.cards.systemImage)
            }

            Divider()

            Button {
                AnalyticsEvents.logButtonClick("paste_script", screen: Self.screen)
                pasteScript()
            } label: {
                Text("Paste")
                Text("Starts with the text you copied")
                Image(systemName: "doc.on.clipboard")
            }
            Button {
                AnalyticsEvents.logButtonClick("import_file", screen: Self.screen)
                pick(.script)
            } label: {
                Text("Import a File")
                Text("Plain text, rich text or TextPack")
                Image(systemName: "square.and.arrow.down")
            }
        } label: {
            label()
        }
        .menuOrder(.fixed)
    }

    @ViewBuilder
    private var libraryMenuItems: some View {
        Picker(selection: $sort.loggingClicks("library_sort", screen: Self.screen)) {
            ForEach(LibrarySort.allCases) { Text($0.displayName).tag($0) }
        } label: {
            Label("Sort By", systemImage: "arrow.up.arrow.down")
        }
        .pickerStyle(.menu)

        Button {
            AnalyticsEvents.logButtonClick("new_collection", screen: Self.screen)
            newCollectionName = ""
            showingNewCollection = true
        } label: {
            Label("New Collection", systemImage: "folder.badge.plus")
        }
        if let collection {
            collectionMenu(collection)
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

    @ViewBuilder
    private func collectionMenu(_ name: String) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("rename_collection", screen: Self.screen)
            collectionTitle = name
            collectionToRename = name
        } label: {
            Label("Rename “\(name)”", systemImage: "pencil")
        }
        Button(role: .destructive) {
            AnalyticsEvents.logButtonClick("delete_collection", screen: Self.screen)
            collectionToDelete = name
        } label: {
            Label("Delete “\(name)”", systemImage: "folder.badge.minus")
        }
    }

    // MARK: Chips

    /// All, scripts, cards, then each collection, scrolling sideways. The
    /// list below shows only what's in the chosen one.
    private var filterChips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(.all, String(localized: "All", comment: "Library chip showing every script, in every collection"))
                    chip(.mode(.teleprompter), String(localized: "Scripts"))
                    chip(.mode(.cards), String(localized: "Cards"))
                    ForEach(collections, id: \.self) { name in
                        chip(.collection(name), name, systemImage: "folder")
                            .contextMenu { collectionMenu(name) }
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
            // Back on a collection chosen further along, it's scrolled into view.
            .onAppear { proxy.scrollTo(filter, anchor: .center) }
        }
    }

    private func chip(_ choice: LibraryFilter, _ title: String, systemImage: String? = nil) -> some View {
        let count = notes(in: choice).count
        return FilterChip(title: title, systemImage: systemImage, count: count, isSelected: filter == choice) {
            AnalyticsEvents.logButtonClick("library_filter", screen: Self.screen)
            choose(choice)
        }
        .id(choice)
    }

    // MARK: Rows

    /// The script last open, larger, with its cues in color.
    private func hero(_ note: SavedNote) -> some View {
        let palette = settingsService.settings.theme.shown(in: colorScheme)
        return VStack(alignment: .leading, spacing: 8) {
            Text(note.title)
                .font(.theme(.title3).weight(.semibold))
                .foregroundStyle(palette.text.color)
                .lineLimit(2)
            LibraryText.opening(of: note.content)
                .text(primary: palette.secondaryText.color, cue: palette.cue.color)
                .font(.theme(.subheadline))
                .lineLimit(3)
            HStack(alignment: .bottom) {
                LibraryMetaLine(detail: detail(of: note, date: LibraryText.date(note.updatedAt)),
                                isOnWatch: settingsService.watchNoteIDs.contains(note.id),
                                collection: note.collection)
                Spacer(minLength: 8)
                takeStrip(for: note, limit: TakeCounts.recentLimit)
            }
        }
        .padding(.vertical, 6)
        .modifier(NoteRowActions(list: self, note: note))
    }

    private func row(_ note: SavedNote, in group: LibraryDateGroup?) -> some View {
        let plain = LibraryText.plain(note.content)
        let date = sort == .created ? note.createdAt : note.updatedAt
        let accent = AppColors.accent(for: colorScheme)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: note.mode.systemImage)
                .font(.system(size: 17))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .frame(width: 24, height: 22)
                .accessibilityLabel(note.mode.displayName)
            VStack(alignment: .leading, spacing: 3) {
                Text(LibraryText.highlighting(trimmedQuery, in: note.title, color: accent))
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .lineLimit(1)
                Text(LibraryText.highlighting(trimmedQuery, in: LibraryText.snippet(ofPlain: plain, around: trimmedQuery),
                                              color: accent))
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .lineLimit(trimmedQuery.isEmpty ? 1 : 2)
                LibraryMetaLine(detail: detail(of: note, date: group.map { LibraryText.date(date, in: $0) } ?? LibraryText.date(date)),
                                isOnWatch: settingsService.watchNoteIDs.contains(note.id),
                                collection: collection == nil ? note.collection : nil)
            }
            Spacer(minLength: 0)
            takeStrip(for: note, limit: 1)
        }
        .padding(.vertical, 4)
        .modifier(NoteRowActions(list: self, note: note))
    }

    @ViewBuilder
    private func takeStrip(for note: SavedNote, limit: Int) -> some View {
        let count = takeCounts.count(for: note.id)
        if count > 0 {
            LibraryTakeStrip(takes: count, recentTakes: Array(takeCounts.recentTakes(for: note.id).prefix(limit)),
                             colorScheme: colorScheme) {
                AnalyticsEvents.logButtonClick("library_takes_note", screen: Self.screen)
                takesTarget = TakesTarget(id: note.id)
            }
        }
    }

    private func detail(of note: SavedNote, date: String?) -> String {
        var parts = [date].compactMap { $0 }
        if note.mode == .cards {
            let count = CueCards.cards(in: note.content).count
            parts.insert(String(localized: "\(count) cards", comment: "How many cards a deck has"), at: 0)
        }
        return parts.joined(separator: " · ")
    }

    private func takeRow(_ take: TakeNote) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("library_search_take", screen: Self.screen)
            takesTarget = TakesTarget(id: take.scriptID)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "film.stack")
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .frame(width: 24, height: 22)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: take.scriptTitle)
                        .font(.theme(.headline))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .lineLimit(1)
                    Text(LibraryText.highlighting(trimmedQuery,
                                                  in: LibraryText.snippet(ofPlain: take.text, around: trimmedQuery),
                                                  color: AppColors.accent(for: colorScheme)))
                        .font(.theme(.subheadline))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .lineLimit(2)
                }
            }
        }
    }

    /// What every script in the list does: a tap opens it, a press shows its
    /// menu, and a swipe has the few things done most.
    private struct NoteRowActions: ViewModifier {
        let list: LibraryList
        let note: SavedNote

        func body(content: Content) -> some View {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { list.open(note) }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .contextMenu { list.noteMenu(note) }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        AnalyticsEvents.logButtonClick("delete_note_swipe", screen: LibraryList.screen)
                        list.settingsService.deleteNote(id: note.id)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    Button {
                        AnalyticsEvents.logButtonClick("add_to_collection_swipe", screen: LibraryList.screen)
                        list.noteToCollect = note
                    } label: {
                        Label("Collection", systemImage: "folder")
                    }
                    .tint(.gray)
                }
                .swipeActions(edge: .leading) {
                    Button {
                        list.launch(note, .read, from: "read_note_swipe")
                    } label: {
                        Label("Read", systemImage: "play.fill")
                    }
                    .tint(AppColors.accent(for: list.colorScheme))
                }
        }
    }

    @ViewBuilder
    private func noteMenu(_ note: SavedNote) -> some View {
        ControlGroup {
            Button {
                launch(note, .read, from: "read_note_menu")
            } label: {
                Label("Read", systemImage: "play")
            }
            Button {
                launch(note, .record, from: "record_note_menu")
            } label: {
                Label("Record", systemImage: "record.circle")
            }
            if note.mode == .teleprompter, ReaderLauncher.canFloat {
                Button {
                    launch(note, .float, from: "float_note_menu")
                } label: {
                    Label("Float", systemImage: "pip.enter")
                }
            }
        }

        Button {
            AnalyticsEvents.logButtonClick("rename_note_menu", screen: Self.screen)
            renameTitle = note.title
            noteToRename = note
        } label: {
            Label("Rename", systemImage: "pencil")
        }
        Button {
            AnalyticsEvents.logButtonClick("add_to_collection_menu", screen: Self.screen)
            noteToCollect = note
        } label: {
            Text("Collection")
            if let collection = note.collection { Text(verbatim: collection) }
            Image(systemName: "folder")
        }
        Button {
            AnalyticsEvents.logButtonClick("duplicate_note_menu", screen: Self.screen)
            if settingsService.duplicateNote(id: note.id) == nil {
                errorMessage = String(localized: "The script couldn't be duplicated. Try again.")
            }
        } label: {
            Label("Duplicate", systemImage: "plus.square.on.square")
        }

        ScriptShareLink(title: note.title, content: note.content)

        if watch.isWatchAppInstalled {
            WatchNoteButton(note: note, screen: Self.screen)
        }

        Divider()

        Button(role: .destructive) {
            AnalyticsEvents.logButtonClick("delete_note_menu", screen: Self.screen)
            settingsService.deleteNote(id: note.id)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private var emptyState: some View {
        if settingsService.savedNotes.isEmpty {
            ContentUnavailableView {
                Text("Write It Here. Say It Out There.")
            } description: {
                Text("Paste something you have, or start from a sample.")
            } actions: {
                Button("Paste Text") {
                    AnalyticsEvents.logButtonClick("paste_script_empty", screen: Self.screen)
                    pasteScript()
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(AppColors.onAccent(for: colorScheme))
                Button("Try a Sample") {
                    AnalyticsEvents.logButtonClick("try_sample", screen: Self.screen)
                    settingsService.openSample(for: .teleprompter)
                    path.append(.editor)
                }
            }
        } else {
            ContentUnavailableView {
                Text(filter == .mode(.cards) ? "No Cards Yet" : "No Scripts Yet")
            } description: {
                Text("Tap + to write one.")
            }
        }
    }

    /// The folder scripts are kept in can't be reached, and what to do.
    private var unreachableFolder: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label("Storage Folder Can't Be Reached", systemImage: "exclamationmark.triangle")
                    .font(.theme(.headline))
                Text("Your scripts are only kept in CueCard until it's back. Choose it again if it moved.")
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
            Button("Choose Folder Again") {
                AnalyticsEvents.logButtonClick("choose_notes_folder_banner", screen: Self.screen)
                pick(.folder)
            }
            .foregroundStyle(.tint)
        }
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
                Button("Undo") {
                    AnalyticsEvents.logButtonClick("undo_delete", screen: Self.screen)
                    settingsService.undoDelete()
                }
                .font(.theme(.subheadline).weight(.semibold))
                .foregroundStyle(AppColors.accent(for: colorScheme))
            }
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassedEffect(in: Capsule())
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .frame(maxWidth: 560)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Actions

    /// Open a saved note in the editor.
    private func open(_ note: SavedNote, from button: String = "load_note") {
        AnalyticsEvents.logButtonClick(button, screen: Self.screen)
        settingsService.loadNote(note)
        path.append(.editor)
    }

    /// Read, record or float a script without going through its editor.
    private func launch(_ note: SavedNote, _ start: ReaderLaunch.Start, from button: String) {
        AnalyticsEvents.logButtonClick(button, screen: Self.screen)
        settingsService.loadNote(note)
        launcher.open(note, start)
    }

    private func startNew(_ mode: ScriptMode) {
        AnalyticsEvents.logButtonClick(mode == .cards ? "new_deck" : "new_script", screen: Self.screen)
        settingsService.createNewNote(mode: mode, in: collection)
        path.append(.editor)
    }

    /// Start a script with what was copied. Text split into cards is a deck.
    private func pasteScript() {
        guard let copied = UIPasteboard.general.string,
              !copied.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = String(localized: "There's no text to paste. Copy some first.")
            return
        }
        let text = TeleprompterParser.normalizingTags(in: copied)
        let mode: ScriptMode = CueCards.separatorRanges(in: text).isEmpty ? .teleprompter : .cards
        settingsService.createNewNote(mode: mode, in: collection, text: text)
        path.append(.editor)
    }

    private func pick(_ kind: FilePick) {
        filePick = kind
        showingFilePicker = true
    }

    /// Once there are a few scripts to lose, offer to keep a copy of them.
    /// Asked once; Settings has it from then on.
    private func offerFolder() async {
        guard path.isEmpty, !folderOffered, !settingsService.hasNotesFolder,
              settingsService.ownNoteCount >= Self.notesBeforeFolderOffer else { return }
        try? await Task.sleep(for: .seconds(1))
        guard !Task.isCancelled, trimmedQuery.isEmpty, launcher.isIdle, noteToCollect == nil,
              takesTarget == nil, !showingFilePicker else { return }
        folderOffered = true
        showingFolderOffer = true
    }

    /// What's been written about every script's takes, read once as a search
    /// starts.
    private func loadTakeNotes() {
        guard !trimmedQuery.isEmpty else {
            takeNotes = []
            return
        }
        takeNotes = settingsService.savedNotes.flatMap { note in
            TakeStore.shared.details(for: note.id).map { takeID, details in
                TakeNote(scriptID: note.id, takeID: takeID, scriptTitle: note.title,
                         text: ([details.note] + details.tags).filter { !$0.isEmpty }.joined(separator: " · "))
            }
        }
        .sorted { $0.id < $1.id }
    }

    fileprivate func handlePick(_ result: Result<URL, Error>) {
        switch (filePick, result) {
        case (_, .failure(let error)):
            errorMessage = error.localizedDescription
        case (.folder, .success(let url)):
            do {
                try settingsService.chooseNotesFolder(url)
            } catch {
                errorMessage = String(localized: "This folder can't be used for your scripts.")
            }
        case (.script, .success(let url)):
            importScript(from: url)
        }
    }

    private func importScript(from url: URL) {
        do {
            let text = try ScriptFile.readText(from: url)
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = String(localized: "That file is empty.")
                return
            }
            let content = TeleprompterParser.normalizingTags(in: text)
            // Opened, so it's plain the file came in, whatever the list shows.
            if let note = settingsService.importNote(title: ScriptFile.title(for: url), content: content, collection: collection) {
                open(note, from: "open_imported")
            } else {
                errorMessage = String(localized: "The file couldn't be saved as a script. Try again.")
            }
        } catch let error as ScriptFile.FileTooLarge {
            errorMessage = TextPack.isPackage(url)
                ? String(localized: "That file is larger than 100 MB, so it can't be imported.")
                : String(localized: "That file is larger than 10 MB, so it can't be imported.")
            Analytics.logEvent("file_too_large", parameters: [
                "source": "import",
                "size_mb": error.size / (1024 * 1024)
            ])
        } catch {
            errorMessage = String(localized: "This file couldn't be read as text.")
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

    // MARK: Sheets and alerts

    // Kept apart from the list, which is already as much as the compiler
    // takes at once.

    private struct LibrarySheets: ViewModifier {
        let list: LibraryList

        func body(content: Content) -> some View {
            content
                .sheet(item: list.$takesTarget, onDismiss: list.takeCounts.reload) { target in
                    ScriptTakesSheet(scriptID: target.id)
                }
                .sheet(item: list.$noteToCollect) { note in
                    CollectionPicker(noteID: note.id, screen: LibraryList.screen)
                        // Passed on by hand: opened from a script's menu, the sheet
                        // can come up without the library's environment objects.
                        .environmentObject(list.settingsService)
                }
                .sheet(isPresented: list.$showingFolderOffer, onDismiss: {
                    guard list.picksFolderNext else { return }
                    list.picksFolderNext = false
                    list.pick(.folder)
                }) {
                    FolderOffer(screen: LibraryList.screen) { list.picksFolderNext = true }
                }
                .fileImporter(isPresented: list.$showingFilePicker, allowedContentTypes: list.filePick.contentTypes) {
                    list.handlePick($0)
                }
        }
    }

    private struct LibraryAlerts: ViewModifier {
        let list: LibraryList

        func body(content: Content) -> some View {
            content
                .modifier(NoteAlerts(list: list))
                .modifier(CollectionAlerts(list: list))
        }
    }

    private struct NoteAlerts: ViewModifier {
        let list: LibraryList

        private var settingsService: SettingsService { list.settingsService }

        func body(content: Content) -> some View {
            content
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
                        guard let note = list.noteToRename,
                              !list.renameTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                        if !settingsService.renameNote(id: note.id, to: list.renameTitle) {
                            list.errorMessage = String(localized: "The note couldn't be renamed. Try again.")
                        }
                    }
                }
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
                        list.choose(.collection(name))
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
                        let wasChosen = list.collection == name
                        guard settingsService.renameCollection(name, to: list.collectionTitle) else {
                            list.errorMessage = String(localized: "There's already a collection with that name, or the name can't be used.")
                            return
                        }
                        // The chosen collection stays chosen under its new name.
                        if wasChosen, let renamed = settingsService.collections.first(where: {
                            $0 == ScriptFile.collectionName(from: list.collectionTitle)
                        }) {
                            list.choose(.collection(renamed))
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
                        if list.collection == name { list.choose(.all) }
                        settingsService.deleteCollection(name)
                    }
                } message: { _ in
                    Text("The scripts in it aren't deleted. They stay in All.")
                }
        }
    }
}

// MARK: - Rows

extension View {
    /// A row of a list drawn on the page itself, without a card behind it.
    func bareRow() -> some View {
        listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// A name and how many it holds, filled in while it's the one chosen, for
/// narrowing a list.
struct FilterChip: View {
    let title: String
    var systemImage: String?
    var count: Int?
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .imageScale(.small)
                }
                Text(title)
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .monospacedDigit()
                        .opacity(0.65)
                }
            }
            .font(.theme(.subheadline).weight(.medium))
            .foregroundStyle(isSelected ? AppColors.onAccent(for: colorScheme) : AppColors.textPrimary(for: colorScheme))
            .padding(.horizontal, 14)
            .frame(minHeight: 34)
            .background(isSelected ? AppColors.accent(for: colorScheme) : AppColors.card(for: colorScheme), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A deck's card count and when it was edited, whether it's on the watch,
/// and its collection.
private struct LibraryMetaLine: View {
    let detail: String
    let isOnWatch: Bool
    let collection: String?
    @Environment(\.colorScheme) private var colorScheme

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
                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(collection)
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
    let colorScheme: ColorScheme
    let onTakes: () -> Void

    var body: some View {
        Button(action: onTakes) {
            HStack(spacing: 4) {
                if recentTakes.isEmpty {
                    Image(systemName: "waveform")
                    Text(verbatim: "\(takes)")
                } else {
                    ForEach(recentTakes, id: \.localIdentifier) { asset in
                        TakeThumbnail(asset: asset, size: CGSize(width: 33, height: 44), cornerRadius: 6)
                    }
                    if takes > recentTakes.count {
                        Text(verbatim: "+\(takes - recentTakes.count)")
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

/// Puts a note on the Apple Watch, or takes it off.
struct WatchNoteButton: View {
    let note: SavedNote
    let screen: String
    // Not from the environment, which a menu may not pass on.
    @ObservedObject private var settingsService = SettingsService.shared

    var body: some View {
        let isOnWatch = settingsService.watchNoteIDs.contains(note.id)
        Button {
            AnalyticsEvents.logButtonClick(isOnWatch ? "watch_remove_note" : "watch_add_note", screen: screen)
            settingsService.setOnWatch(!isOnWatch, noteID: note.id)
        } label: {
            Label(isOnWatch ? "Remove from Apple Watch" : "Keep on Apple Watch",
                  systemImage: isOnWatch ? "applewatch.slash" : "applewatch")
        }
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
struct CollectionPicker: View {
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
                    choice(nil)
                    ForEach(collections, id: \.self) { choice($0) }
                }

                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "folder.badge.plus")
                            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        TextField("New Collection", text: $newName)
                            .submitLabel(.done)
                            .onSubmit(create)
                    }
                }
            }
            .themedNavigationTitle("Collection")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("add_to_collection_done", screen: screen)
                        // A name typed and not entered is meant too.
                        if newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { dismiss() } else { create() }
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

    /// A collection, or none of them, with a checkmark on the one it's in.
    private func choice(_ name: String?) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("add_to_collection_choose", screen: screen)
            put(in: name)
        } label: {
            HStack {
                Group {
                    if let name {
                        Label(name, systemImage: "folder")
                    } else {
                        Label("No Collection", systemImage: "tray")
                    }
                }
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Spacer()
                if let name {
                    Text("\(settingsService.savedNotes.filter { $0.collection == name }.count)")
                        .monospacedDigit()
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
                    .opacity(current == name ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(current == name ? .isSelected : [])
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

/// Offers to keep a copy of the scripts in a folder, since they're lost with
/// the app without one.
private struct FolderOffer: View {
    let screen: String
    let onChoose: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 44))
                .foregroundStyle(AppColors.accent(for: colorScheme))
                .padding(.top, 32)
                .accessibilityHidden(true)
            Text("Keep a Copy of Your Scripts")
                .font(.theme(.title2).bold())
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            Text("If CueCard is deleted, your scripts go with it. Choose a folder on this iPhone or in iCloud Drive to keep each one as a file.")
                .font(.theme(.subheadline))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            Spacer(minLength: 16)
            PrimaryButton("Choose a Folder") {
                AnalyticsEvents.logButtonClick("folder_offer_choose", screen: screen)
                onChoose()
                dismiss()
            }
            Button("Not Now") {
                AnalyticsEvents.logButtonClick("folder_offer_not_now", screen: screen)
                dismiss()
            }
            .frame(minHeight: 44)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .themedSheet()
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

/// The one thing a screen is for, across its width in the accent color.
struct PrimaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.theme(.headline))
                .foregroundStyle(AppColors.onAccent(for: colorScheme))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .tint(AppColors.accent(for: colorScheme))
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

    init(scriptID: UUID) {
        _library = StateObject(wrappedValue: {
            let library = TakesLibrary()
            library.load(scriptID: scriptID)
            return library
        }())
    }

    var body: some View {
        TakesView(library: library)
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

    /// The words around the first place `query` is found, on one line, or how
    /// the script starts.
    static func snippet(ofPlain plain: String, around query: String) -> String {
        guard let match = plain.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return preview(ofPlain: plain)
        }
        let start = plain.index(match.lowerBound, offsetBy: -30, limitedBy: plain.startIndex) ?? plain.startIndex
        let end = plain.index(match.upperBound, offsetBy: 100, limitedBy: plain.endIndex) ?? plain.endIndex
        let words = plain[start..<end].replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return start == plain.startIndex ? words : "…" + words
    }

    /// `text` with every place `query` is found in it set in `color`.
    static func highlighting(_ query: String, in text: String, color: Color) -> AttributedString {
        var result = AttributedString(text)
        guard !query.isEmpty else { return result }
        var start = result.startIndex
        while start < result.endIndex,
              let match = result[start...].range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) {
            result[match].foregroundColor = color
            result[match].inlinePresentationIntent = .stronglyEmphasized
            start = match.upperBound
        }
        return result
    }

    /// The first lines of a script with its cues in, for the card of the
    /// one being written.
    static func opening(of content: String) -> [CueCardRun] {
        let lines = TeleprompterParser.removingAnchors(from: TeleprompterParser.removingImages(
            from: CueCards.removingSeparators(from: content)))
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return CueCards.runs(for: lines.prefix(4).joined(separator: " "), maxLength: 240)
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
