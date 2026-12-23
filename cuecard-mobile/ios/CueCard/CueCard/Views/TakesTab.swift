import FirebaseAnalytics
import Photos
import SwiftUI

/// A script's takes, as the Takes tab lists them.
private struct ScriptTakes: Identifiable {
    let id: UUID
    let title: String
    /// Newest first.
    let takes: [Take]
    let details: [String: TakeDetails]
}

/// Every script's takes, newest script first.
@MainActor
private final class AllTakes: NSObject, ObservableObject {
    @Published private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var scripts: [ScriptTakes] = []
    @Published private(set) var hasLoaded = false

    private var isObservingLibrary = false
    private var loading: Task<Void, Never>?
    private var pendingReload: Task<Void, Never>?
    private var notes: [SavedNote] = []

    var canRead: Bool { status == .authorized || status == .limited }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func requestAccess() async {
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        load(notes)
    }

    func load(_ notes: [SavedNote]) {
        self.notes = notes
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if canRead, !isObservingLibrary {
            isObservingLibrary = true
            PHPhotoLibrary.shared().register(self)
        }
        let withTakes = Set(TakeStore.shared.scriptIDsWithSessions())
        let sources = notes.filter { withTakes.contains($0.id) }.map { note in
            (note: note, sessions: TakeStore.shared.sessions(for: note.id),
             audio: TakeStore.shared.audioTakes(for: note.id), details: TakeStore.shared.details(for: note.id))
        }
        let readsVideos = canRead
        loading?.cancel()
        loading = Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [ScriptTakes] in
                sources.compactMap { source in
                    var media = source.audio.map(Take.Media.audio)
                    if readsVideos, !source.sessions.isEmpty {
                        media += TakesLibrary.videos(recordedDuring: source.sessions).map(Take.Media.video)
                    }
                    guard !media.isEmpty else { return nil }
                    // Numbered as the script's own list numbers them.
                    let takes = media.map { Take(media: $0, number: 0) }
                        .sorted { $0.recordedAt < $1.recordedAt }
                        .enumerated().map { Take(media: $1.media, number: $0 + 1) }
                    return ScriptTakes(id: source.note.id, title: source.note.title,
                                       takes: takes.reversed(), details: source.details)
                }
                .sorted { ($0.takes.first?.recordedAt ?? .distantPast) > ($1.takes.first?.recordedAt ?? .distantPast) }
            }.value
            guard !Task.isCancelled else { return }
            scripts = found
            hasLoaded = true
        }
    }
}

extension AllTakes: PHPhotoLibraryChangeObserver {
    /// Changes come in bursts, so a burst is looked at once it settles.
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            pendingReload?.cancel()
            pendingReload = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
                load(notes)
            }
        }
    }
}

/// The Takes tab: everything recorded, a row of takes for each script.
struct TakesTab: View {
    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @StateObject private var library = AllTakes()

    private enum Filter: Hashable {
        case all, favorites, audio
        case tag(String)
    }

    @State private var filter = Filter.all
    @State private var query = ""
    @State private var playing: PlayingTake?
    @State private var opened: OpenedScript?

    private struct PlayingTake: Identifiable {
        let take: Take
        let library: TakesLibrary
        var id: String { take.id }
    }

    private struct OpenedScript: Identifiable { let id: UUID }

    private static let screen = "takes_tab"
    private static let pictureSize = CGSize(width: 112, height: 164)

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    /// The tags in use, the most used first.
    private var tags: [String] {
        var counts: [String: Int] = [:]
        for tag in library.scripts.flatMap({ script in script.takes.flatMap { script.details[$0.id]?.tags ?? [] } }) {
            counts[tag, default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    private func isShown(_ take: Take, of script: ScriptTakes, in filter: Filter) -> Bool {
        switch filter {
        case .all: true
        case .favorites: take.isFavorite
        case .audio: take.isAudio
        case .tag(let tag): script.details[take.id]?.tags.contains(tag) == true
        }
    }

    private func matches(_ take: Take, of script: ScriptTakes) -> Bool {
        guard !trimmedQuery.isEmpty else { return true }
        let details = script.details[take.id]
        return ([script.title, details?.note ?? ""] + (details?.tags ?? []))
            .contains { $0.localizedStandardContains(trimmedQuery) }
    }

    private func count(in filter: Filter) -> Int {
        library.scripts.reduce(0) { total, script in total + script.takes.filter { isShown($0, of: script, in: filter) }.count }
    }

    /// The scripts with takes to show, and those takes.
    private var shown: [ScriptTakes] {
        library.scripts.compactMap { script in
            let takes = script.takes.filter { isShown($0, of: script, in: filter) && matches($0, of: script) }
            return takes.isEmpty ? nil : ScriptTakes(id: script.id, title: script.title, takes: takes, details: script.details)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.scripts.isEmpty {
                    if library.canRead {
                        if library.hasLoaded { empty } else { Color.clear }
                    } else {
                        accessPrompt
                    }
                } else {
                    list
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .themedPage()
            .themedLargeTitle("Takes")
        }
        .onAppear {
            reload()
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "TakesTab"
            ])
        }
        .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
        .onChange(of: settingsService.savedNotes.map(\.id)) { reload() }
        .fullScreenCover(item: $playing, onDismiss: reload) { playing in
            TakePlayerView(take: playing.take, library: playing.library)
                .environment(\.themeSurface, .page)
                .themedFont()
        }
        .sheet(item: $opened, onDismiss: reload) { ScriptTakesSheet(scriptID: $0.id) }
    }

    private func reload() { library.load(settingsService.savedNotes) }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                chips
                ForEach(shown) { section(for: $0) }
                if shown.isEmpty {
                    if trimmedQuery.isEmpty {
                        ContentUnavailableView("No Takes Here", systemImage: "film.stack")
                    } else {
                        ContentUnavailableView.search(text: trimmedQuery)
                    }
                }
                if !library.canRead || library.status == .limited { accessNote }
            }
            .padding(.bottom, 24)
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic),
                    prompt: "Titles, tags and notes")
        .scrollDismissesKeyboard(.immediately)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(.all, String(localized: "All", comment: "Library chip showing every script, in every collection"))
                chip(.favorites, String(localized: "Favorites"), systemImage: "heart")
                ForEach(tags, id: \.self) { chip(.tag($0), $0, systemImage: "tag") }
                chip(.audio, String(localized: "Audio"), systemImage: "waveform")
            }
            .padding(.horizontal, 20)
        }
    }

    @ViewBuilder
    private func chip(_ choice: Filter, _ title: String, systemImage: String? = nil) -> some View {
        let count = count(in: choice)
        if count > 0 || choice == .all || choice == filter {
            FilterChip(title: title, systemImage: systemImage, count: count, isSelected: filter == choice) {
                AnalyticsEvents.logButtonClick("takes_filter", screen: Self.screen)
                withAnimation { filter = choice }
            }
        }
    }

    private func section(for script: ScriptTakes) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                AnalyticsEvents.logButtonClick("takes_script", screen: Self.screen)
                opened = OpenedScript(id: script.id)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: script.title)
                            .font(.theme(.title3).weight(.semibold))
                            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                            .lineLimit(1)
                        HStack(spacing: 4) {
                            Text("\(script.takes.count) Takes", comment: "How many videos were recorded with a script")
                            if let latest = script.takes.first {
                                Text(verbatim: "·")
                                Text(latest.recordedAt, format: .relative(presentation: .named))
                            }
                        }
                        .font(.theme(.footnote))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(script.takes) { take in
                        Button { play(take, of: script) } label: { picture(of: take) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .frame(height: Self.pictureSize.height)
        }
    }

    private func picture(of take: Take) -> some View {
        TakeArtwork(take: take, size: Self.pictureSize, cornerRadius: 16)
            .overlay(alignment: .bottomLeading) {
                Text(TeleprompterParser.formatTime(Int(take.duration.rounded())))
                    .font(.theme(.caption).weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule())
                    .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                if take.isFavorite {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.5), radius: 3)
                        .padding(9)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Take \(take.number)"))
            .accessibilityValue(Text(Duration.seconds(take.duration.rounded()),
                                     format: .units(allowed: [.minutes, .seconds], width: .wide)))
    }

    private func play(_ take: Take, of script: ScriptTakes) {
        AnalyticsEvents.logButtonClick("play_take", screen: Self.screen)
        // The player keeps the take's tags, note and heart through this.
        let takes = TakesLibrary()
        takes.load(scriptID: script.id)
        playing = PlayingTake(take: take, library: takes)
    }

    // MARK: - Nothing to show

    private var empty: some View {
        ContentUnavailableView("No Takes Yet", systemImage: "film.stack",
                               description: Text("Tap Record in a script, and what you film shows up here."))
    }

    private var accessPrompt: some View {
        ContentUnavailableView {
            Label("Your Videos Are in Photos", systemImage: "film.stack")
        } description: {
            Text("Allow access, and CueCard shows each one with its script. They stay in Photos.")
        } actions: {
            Button(action: allowAccess) {
                Text("Allow Photos")
                    .foregroundStyle(AppColors.onAccent(for: colorScheme))
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var accessNote: some View {
        VStack(spacing: 6) {
            Text(library.canRead
                 ? "CueCard can only see the videos you've chosen, so some takes may be missing."
                 : "Allow access to Photos to see your video takes here too.")
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            Button("Allow Photos", action: allowAccess)
                .foregroundStyle(.tint)
        }
        .font(.theme(.footnote))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 32)
    }

    /// iOS asks once. After that, only the Settings app can change it.
    private func allowAccess() {
        AnalyticsEvents.logButtonClick("allow_photos", screen: Self.screen)
        if library.status == .notDetermined {
            Task { await library.requestAccess() }
        } else {
            openURL(URL(string: UIApplication.openSettingsURLString)!)
        }
    }
}
