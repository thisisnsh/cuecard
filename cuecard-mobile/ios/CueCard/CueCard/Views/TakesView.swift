import SwiftUI
import AVKit
import FirebaseAnalytics
import Photos

/// A take's picture, filled in once the library hands it over.
struct TakeThumbnail: View {
    let asset: PHAsset
    let size: CGSize
    var cornerRadius: CGFloat = 8
    @Environment(\.displayScale) private var displayScale
    @Environment(\.colorScheme) private var colorScheme
    @State private var image: UIImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(AppColors.card(for: colorScheme))
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "video.fill")
                    .font(.system(size: min(size.width, size.height) * 0.3))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                shape.strokeBorder(AppColors.textSecondary(for: colorScheme).opacity(0.25), lineWidth: 0.5)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .task(id: asset.localIdentifier) {
            image = await asset.thumbnail(size: size, scale: displayScale)
        }
    }
}

/// A take's picture: a video's first frame, or a sound wave for an audio take.
struct TakeArtwork: View {
    let take: Take
    let size: CGSize
    var cornerRadius: CGFloat = 8
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let asset = take.asset {
            TakeThumbnail(asset: asset, size: size, cornerRadius: cornerRadius)
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            let secondary = AppColors.textSecondary(for: colorScheme)
            ZStack {
                shape.fill(AppColors.card(for: colorScheme))
                shape.strokeBorder(secondary.opacity(0.25), lineWidth: 0.5)
                Image(systemName: "waveform")
                    .font(.system(size: min(size.width, size.height) * 0.36, weight: .semibold))
                    .foregroundStyle(secondary)
            }
            .frame(width: size.width, height: size.height)
            .accessibilityLabel("Audio")
        }
    }
}

/// Every take of the script, newest first, opening into playback and details.
struct TakesView: View {
    @ObservedObject var library: TakesLibrary
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The rows fan out of the stack they were opened from.
    @State private var hasAppeared = false
    /// The take playing.
    @State private var playingTake: Take?
    /// The take being put in albums.
    @State private var albumTake: Take?
    /// The audio take about to be deleted, once that's confirmed: unlike a
    /// video in Photos, nothing else asks first.
    @State private var deletingAudio: Take?

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        NavigationStack {
            Group {
                if !library.canRead && !library.hasAudioTakes {
                    accessPrompt
                } else if library.takes.isEmpty {
                    message(title: "No Takes Yet",
                            detail: "Record a video or audio while the script is open, even with the teleprompter floating over the camera, and it shows up here.") {
                        if library.status == .limited { limitedAccessNote }
                    }
                } else {
                    list
                }
            }
            .fullScreenCover(item: $playingTake) { take in
                TakePlayerView(take: take, library: library)
                    .environment(\.themeSurface, .page)
                    .themedFont()
            }
            .sheet(item: $albumTake) { take in
                AlbumPicker(take: take, library: library)
            }
            .confirmAudioDeletion(of: $deletingAudio, library: library)
            .themedNavigationTitle("Takes")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("takes_done", screen: "takes")
                        dismiss()
                    }
                }
            }
        }
        .themedSheet()
        .onAppear {
            library.reload()
            hasAppeared = true
        }
    }

    private var list: some View {
        let takes = Array(library.takes.reversed())
        return ThemedList(fadesEdges: true) {
            Section {
                ForEach(Array(takes.enumerated()), id: \.element.id) { index, take in
                    row(for: take)
                        .opacity(hasAppeared ? 1 : 0)
                        .offset(y: hasAppeared || reduceMotion ? 0 : -24 * CGFloat(min(index, 6)))
                        .animation(.spring(response: 0.4, dampingFraction: 0.85)
                            .delay(reduceMotion ? 0 : 0.03 * Double(min(index, 6))), value: hasAppeared)
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            // Not a destructive role: that takes the row away at
                            // once, before iOS has asked whether to delete it.
                            Button {
                                AnalyticsEvents.logButtonClick("delete_take", screen: "takes")
                                if take.isAudio {
                                    deletingAudio = take
                                } else {
                                    Task { await library.delete(take) }
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(AppColors.red(for: colorScheme))
                        }
                        .contextMenu {
                            Button {
                                play(take, from: "play_take_menu")
                            } label: {
                                Label("Play", systemImage: "play")
                            }
                            favoriteButton(for: take)
                            if let url = take.audioURL {
                                ShareLink(item: url) {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                            } else {
                                Button {
                                    addToAlbum(take)
                                } label: {
                                    Label("Add to Album", systemImage: "rectangle.stack.badge.plus")
                                }
                            }
                        }
                }
            } footer: {
                VStack(spacing: 8) {
                    if library.status == .limited { limitedAccessNote }
                    if !library.canRead { photosAccessNote }
                    Text("Tap a take to play it and add tags, notes and albums. Your videos stay in Photos, and nothing leaves this device.")
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    if library.hasAudioTakes {
                        Text("Audio takes are in the Files app, in On My iPhone › CueCard.")
                            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    }
                }
                .font(.theme(.caption))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
            }
        }
    }

    private func play(_ take: Take, from button: String = "play_take") {
        AnalyticsEvents.logButtonClick(button, screen: "takes")
        playingTake = take
    }

    private func addToAlbum(_ take: Take) {
        AnalyticsEvents.logButtonClick("album_take", screen: "takes")
        albumTake = take
    }

    private func favoriteButton(for take: Take) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("favorite_take_menu", screen: "takes")
            Task { await library.setFavorite(!take.isFavorite, of: take) }
        } label: {
            if take.isFavorite {
                Label("Unfavorite", systemImage: "heart.slash")
            } else {
                Label("Favorite", systemImage: "heart")
            }
        }
    }

    private func row(for take: Take) -> some View {
        let details = library.details(of: take)
        return HStack(alignment: .center, spacing: 12) {
            TakeArtwork(take: take, size: CGSize(width: 54, height: 72))
                .overlay(alignment: .bottomTrailing) {
                    Text(TeleprompterParser.formatTime(Int(take.duration.rounded())))
                        .font(.theme(.caption2).weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .padding(4)
                }

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Take \(take.number)")
                        .font(.theme(.headline))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    Text(dateFormatter.string(from: take.recordedAt))
                        .font(.theme(.caption))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }

                if !details.tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(details.tags, id: \.self) { tag in
                            TagLabel(tag: tag, colorScheme: colorScheme)
                        }
                    }
                }

                if !details.note.isEmpty {
                    Text(details.note)
                        .font(.theme(.caption))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            FavoriteButton(take: take, library: library, size: 36, event: "favorite_take", screen: "takes", colorScheme: colorScheme)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // The heart takes its own taps; anywhere else plays the take.
        .onTapGesture { play(take) }
        .accessibilityAction(named: Text("Play")) { play(take) }
    }

    /// Before the videos can be looked through: why, and the way to allow it.
    @ViewBuilder
    private var accessPrompt: some View {
        if library.status == .notDetermined {
            message(title: "Find Your Takes",
                    detail: "CueCard can find the videos you record while the teleprompter is open, and keep each one with its script. They stay in Photos.") {
                Button {
                    AnalyticsEvents.logButtonClick("allow_photos", screen: "takes")
                    Task { await library.requestAccess() }
                } label: {
                    Text("Allow Access to Photos")
                        .font(.theme(.headline))
                        .padding(.vertical, 6)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppColors.accent(for: colorScheme))
                .foregroundStyle(AppColors.onAccent(for: colorScheme))
            }
        } else {
            message(title: "Find Your Takes",
                    detail: "CueCard can't see your photos, so it can't find the videos you recorded with this script. Allow access in Settings.") {
                settingsButton("Open Settings", event: "photos_settings")
            }
        }
    }

    /// With audio takes listed but no access to Photos, how to see videos too.
    private var photosAccessNote: some View {
        VStack(spacing: 8) {
            Text("Allow access to Photos to see your video takes here too.")
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            if library.status == .notDetermined {
                Button("Allow Access to Photos") {
                    AnalyticsEvents.logButtonClick("allow_photos_audio", screen: "takes")
                    Task { await library.requestAccess() }
                }
                .foregroundStyle(.tint)
                .font(.theme(.caption).weight(.semibold))
            } else {
                settingsButton("Open Settings", event: "photos_settings_audio")
                    .font(.theme(.caption).weight(.semibold))
            }
        }
    }

    private var limitedAccessNote: some View {
        VStack(spacing: 8) {
            Text("CueCard can only see the videos you've chosen, so some takes may be missing.")
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            settingsButton("Change in Settings", event: "photos_settings_limited")
                .font(.theme(.caption).weight(.semibold))
        }
    }

    private func settingsButton(_ title: LocalizedStringKey, event: String) -> some View {
        Button(title) {
            AnalyticsEvents.logButtonClick(event, screen: "takes")
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
        .foregroundStyle(.tint)
    }

    private func message<Actions: View>(title: LocalizedStringKey, detail: LocalizedStringKey,
                                        @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "film.stack")
                .font(.system(size: 48))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))

            Text(title)
                .font(.theme(.headline))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))

            Text(detail)
                .font(.theme(.subheadline))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .multilineTextAlignment(.center)

            actions()
                .font(.theme(.subheadline))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themedPage()
    }
}

/// A take's preview and editable details, kept as they're changed.
struct TakePlayerView: View {
    let take: Take
    @ObservedObject var library: TakesLibrary
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme
    @State private var player = AVPlayer()
    @State private var details = TakeDetails()
    @State private var hasLoaded = false
    @State private var newTag = ""
    /// The sheet pulled up from the bar, if one is.
    @State private var panel: Panel?
    @State private var deletingAudio: Take?
    @FocusState private var isAddingTag: Bool

    private enum Panel: Identifiable {
        case details, albums
        var id: Self { self }
    }

    static let longestTag = 30

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    /// The take as the library has it now, so the heart keeps up with Photos.
    private var current: Take {
        library.takes.first { $0.id == take.id } ?? take
    }

    /// Tags on the script's other takes, leaving out any this take already
    /// has. A tag no take has any more isn't offered.
    private var suggestedTags: [String] {
        library.usedTags
            .filter { !details.tags.containsIgnoringCase($0) }
            .prefix(8)
            .map { $0 }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VideoPlayer(player: player)
                .overlay {
                    // Sound alone leaves the player black.
                    if take.isAudio {
                        Image(systemName: "waveform")
                            .font(.system(size: 72, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(edges: .horizontal)
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .sheet(item: $panel) { panel in
            Group {
                switch panel {
                case .details: detailsSheet
                case .albums: AlbumPicker(take: take, library: library)
                }
            }
            // Darkens the sheet's glass to sit with the video, still letting
            // it show through.
            .background(Color.black.opacity(0.4).ignoresSafeArea())
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            details = library.details(of: take)
        }
        .confirmAudioDeletion(of: $deletingAudio, library: library) { dismiss() }
        .task { await startPlaying() }
        .onDisappear { player.pause() }
        .onChange(of: details) {
            guard hasLoaded else { return }
            library.setDetails(details, of: take)
        }
    }

    private var header: some View {
        HStack {
            Button {
                AnalyticsEvents.logButtonClick("take_player_close", screen: "take_player")
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .headerSymbol()
                    .frame(width: 44, height: 44)
                    .glassedEffect(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")

            Spacer()
            deleteButton
                .glassedEffect(in: Circle(), interactive: true)
        }
        .overlay {
            VStack(spacing: 1) {
                Text("Take \(take.number)")
                    .font(.theme(.headline))
                Text(dateFormatter.string(from: take.recordedAt))
                    .font(.theme(.caption))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 60)
            .allowsHitTesting(false)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    /// Frequent organization tools sit together, with labels to explain each action.
    private var bottomBar: some View {
        HStack(spacing: 12) {
            FavoriteButton(take: current, library: library, size: 52, event: "favorite_take_player", screen: "take_player",
                           colorScheme: colorScheme, unfilledColor: .white)
                .glassedEffect(in: Circle(), interactive: true)

            HStack(spacing: 0) {
                panelButton(.details, title: "Tags and Notes", systemImage: "tag", event: "take_details")
                Divider().frame(height: 24)
                // Albums are Photos'; an audio take is shared as a file.
                if let url = take.audioURL {
                    ShareLink(item: url) {
                        VStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up").font(.theme(.body))
                            Text("Share").font(.theme(.caption).weight(.semibold))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .simultaneousGesture(TapGesture().onEnded {
                        AnalyticsEvents.logButtonClick("share_audio_take", screen: "take_player")
                    })
                } else {
                    panelButton(.albums, title: "Albums", systemImage: "rectangle.stack.badge.plus", event: "album_take_player")
                }
            }
            .glassedEffect(in: Capsule(), interactive: true)
        }
        .frame(maxWidth: 600)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func panelButton(_ panel: Panel, title: LocalizedStringKey, systemImage: String,
                             event: String) -> some View {
        Button {
            AnalyticsEvents.logButtonClick(event, screen: "take_player")
            self.panel = panel
        } label: {
            VStack(spacing: 4) {
                Image(systemName: systemImage).font(.theme(.body))
                Text(title).font(.theme(.caption).weight(.semibold))
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// The take's tags and notes, pulled up over the video in the same glass
    /// sheet as the albums.
    private var detailsSheet: some View {
        NavigationStack {
            ThemedList(fadesEdges: true) {
                tagsSection
                notesSection
            }
            .scrollDismissesKeyboard(.interactively)
            .themedNavigationTitle("Take \(take.number)")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("take_details_done", screen: "take_details")
                        panel = nil
                    }
                }
            }
        }
        .themedSheet()
        .presentationDetents([.medium, .large])
    }

    private var tagsSection: some View {
        Section("Tags") {
            if !details.tags.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(details.tags, id: \.self) { tag in
                        TagButton(tag: tag, systemImage: "xmark", colorScheme: colorScheme) {
                            AnalyticsEvents.logButtonClick("remove_tag", screen: "take_player")
                            details.tags.removeAll { $0 == tag }
                        }
                        .accessibilityLabel(String(localized: "Remove \(tag)", comment: "Takes a tag off a take"))
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Add a Tag", text: $newTag)
                    .focused($isAddingTag)
                    .submitLabel(.done)
                    .onSubmit { add(newTag, from: "tag_take_keyboard") }

                Button {
                    add(newTag, from: "tag_take")
                    isAddingTag = true
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 24))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(AppColors.accent(for: colorScheme))
                .disabled(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                .accessibilityLabel("Add a Tag")
            }

            if !suggestedTags.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(suggestedTags, id: \.self) { tag in
                        TagButton(tag: tag, systemImage: "plus", isSuggestion: true, colorScheme: colorScheme) {
                            add(tag, from: "tag_take_suggested")
                        }
                        .accessibilityLabel(String(localized: "Add \(tag)", comment: "Puts a tag on a take"))
                    }
                }
            }
        }
    }

    private var notesSection: some View {
        Section("Notes") {
            TextField("What worked, and what to change next time", text: $details.note, axis: .vertical)
                .lineLimit(3...)
                .accessibilityLabel("Notes")
        }
    }

    private var deleteButton: some View {
        Button(role: .destructive) {
            AnalyticsEvents.logButtonClick("delete_take_player", screen: "take_player")
            player.pause()
            if take.isAudio {
                deletingAudio = take
                return
            }
            Task {
                if await library.delete(take) { dismiss() }
            }
        } label: {
            Image(systemName: "trash")
                .headerSymbol()
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete")
    }

    /// Play from the start once the video is on hand, heard even with the
    /// ringer off. The audio session is set off the main thread, where it can hang.
    private func startPlaying() async {
        guard player.currentItem == nil else { return }
        let item: AVPlayerItem?
        switch take.media {
        case .video(let asset): item = await asset.playerItem()
        case .audio(let record): item = AVPlayerItem(url: record.url)
        }
        guard let item else { return }
        await Task.detached {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }.value
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private func add(_ tag: String, from button: String) {
        let tag = String(tag.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.longestTag))
        newTag = ""
        guard !tag.isEmpty, !details.tags.containsIgnoringCase(tag) else { return }
        AnalyticsEvents.logButtonClick(button, screen: "take_player")
        details.tags.append(tag)
    }
}

/// A heart that marks the take as a favorite in Photos, or takes the mark off.
private struct FavoriteButton: View {
    let take: Take
    @ObservedObject var library: TakesLibrary
    let size: CGFloat
    /// What a tap is logged as, so each heart can be told apart.
    let event: String
    let screen: String
    let colorScheme: ColorScheme
    /// The empty heart's color, where the usual gray would be lost.
    var unfilledColor: Color?

    var body: some View {
        Button {
            AnalyticsEvents.logButtonClick(event, screen: screen)
            Task { await library.setFavorite(!take.isFavorite, of: take) }
        } label: {
            Image(systemName: take.isFavorite ? "heart.fill" : "heart")
                .font(size > 40 ? .title3 : .body)
                .foregroundStyle(take.isFavorite
                                 ? AppColors.red(for: colorScheme)
                                 : unfilledColor ?? AppColors.textSecondary(for: colorScheme))
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.selection, trigger: take.isFavorite)
        .accessibilityLabel(take.isFavorite ? "Unfavorite" : "Favorite")
    }
}

/// The user's albums in Photos, ticked where the take is in one. A tap puts it
/// in or takes it out, and a new album can be made with it in.
private struct AlbumPicker: View {
    let take: Take
    @ObservedObject var library: TakesLibrary
    @Environment(\.dismiss) var dismiss
    @Environment(\.colorScheme) var colorScheme
    @State private var albums: [PHAssetCollection] = []
    @State private var holdingIDs: Set<String> = []
    @State private var isNaming = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            ThemedList(fadesEdges: true) {
                Section {
                    Button {
                        AnalyticsEvents.logButtonClick("new_album_button", screen: "albums")
                        newName = ""
                        isNaming = true
                    } label: {
                        Label("New Album", systemImage: "plus")
                    }
                    .foregroundStyle(.tint)
                }

                if !albums.isEmpty {
                    Section {
                        ForEach(albums, id: \.localIdentifier) { album in
                            row(for: album)
                        }
                    }
                }
            }
            .themedNavigationTitle("Add to Album")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("albums_done", screen: "albums")
                        dismiss()
                    }
                }
            }
            .alert("New Album", isPresented: $isNaming) {
                TextField("Title", text: $newName)
                Button("Cancel", role: .cancel) {
                    AnalyticsEvents.logButtonClick("new_album_cancel", screen: "albums")
                }
                Button("Save") {
                    let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    AnalyticsEvents.logButtonClick("new_album", screen: "albums")
                    Task {
                        await library.addTake(take, toNewAlbumNamed: name)
                        refresh()
                    }
                }
            }
        }
        .themedSheet()
        .presentationDetents([.medium, .large])
        .onAppear(perform: refresh)
    }

    private func row(for album: PHAssetCollection) -> some View {
        let isIn = holdingIDs.contains(album.localIdentifier)
        return Button {
            AnalyticsEvents.logButtonClick(isIn ? "remove_from_album" : "add_to_album", screen: "albums")
            Task {
                await library.setTake(take, isIn: !isIn, album: album)
                refresh()
            }
        } label: {
            HStack {
                Text(album.localizedTitle ?? "")
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Spacer()
                if isIn {
                    Image(systemName: "checkmark")
                        .font(.theme(.body).weight(.semibold))
                        .foregroundStyle(AppColors.accent(for: colorScheme))
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isIn ? .isSelected : [])
    }

    private func refresh() {
        albums = library.albums()
        holdingIDs = library.albumIDs(holding: take)
    }
}

/// A tag on a take, as it shows in the list.
private struct TagLabel: View {
    let tag: String
    let colorScheme: ColorScheme

    var body: some View {
        Text(tag)
            .font(.theme(.caption2).weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(AppColors.accent(for: colorScheme))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(AppColors.accent(for: colorScheme).opacity(0.15)))
    }
}

/// A tag to take off, or a suggested one to put on.
private struct TagButton: View {
    let tag: String
    let systemImage: String
    var isSuggestion = false
    let colorScheme: ColorScheme
    let action: () -> Void

    var body: some View {
        let color = isSuggestion ? AppColors.textSecondary(for: colorScheme) : AppColors.accent(for: colorScheme)
        Button(action: action) {
            HStack(spacing: 4) {
                Text(tag)
                    .lineLimit(1)
                Image(systemName: systemImage)
                    .font(.theme(.caption2).weight(.bold))
            }
            .font(.theme(.subheadline).weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(isSuggestion ? 0.12 : 0.15)))
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// Views in rows, wrapping to a new row when the next one doesn't fit.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let arrangement = arrange(subviews, width: proposal.width ?? .infinity)
        return arrangement.size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(subviews, width: bounds.width)
        for (subview, origin) in zip(subviews, arrangement.origins) {
            subview.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y),
                          proposal: ProposedViewSize(width: min(subview.sizeThatFits(.unspecified).width, bounds.width),
                                                     height: nil))
        }
    }

    private func arrange(_ subviews: Subviews, width maxWidth: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, min(x - spacing, maxWidth))
        }
        return (origins, CGSize(width: width, height: y + rowHeight))
    }
}

private extension Array where Element == String {
    func containsIgnoringCase(_ string: String) -> Bool {
        contains { $0.caseInsensitiveCompare(string) == .orderedSame }
    }
}

// MARK: - Deleting an audio take

extension View {
    /// Asks before deleting an audio take's file, which nothing else does,
    /// then deletes it and calls `onDeleted`.
    fileprivate func confirmAudioDeletion(of take: Binding<Take?>, library: TakesLibrary,
                                          onDeleted: @escaping () -> Void = {}) -> some View {
        confirmationDialog("Delete This Audio Take?", isPresented: Binding(
            get: { take.wrappedValue != nil },
            set: { if !$0 { take.wrappedValue = nil } }
        ), titleVisibility: .visible, presenting: take.wrappedValue) { deleting in
            Button("Delete", role: .destructive) {
                AnalyticsEvents.logButtonClick("delete_audio_take", screen: "takes")
                Task {
                    if await library.delete(deleting) { onDeleted() }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its file is deleted from the Files app too.")
        }
    }
}

// MARK: - Just recorded

/// The take just saved: watch it, tag it, and record another or finish.
struct TakeReview: View {
    let take: Take
    @ObservedObject var library: TakesLibrary
    let onAgain: () -> Void
    let onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var player = AVPlayer()
    @State private var newTag = ""
    @State private var isAddingTag = false

    private static let screen = "take_review"
    /// Offered until the script's takes have tags of their own.
    private static let commonTags = [
        String(localized: "Best One", comment: "A tag for a take"),
        String(localized: "Good Opening", comment: "A tag for a take")
    ]

    private var current: Take { library.takes.first { $0.id == take.id } ?? take }

    private var tags: [String] {
        let own = library.details(of: take).tags
        let others = (library.usedTags + Self.commonTags).filter { !own.containsIgnoringCase($0) }
        return own + others.reduce(into: []) { if !$0.containsIgnoringCase($1) { $0.append($1) } }.prefix(4)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VideoPlayer(player: player)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                HStack(spacing: 8) {
                    Label("Saved to Photos", systemImage: "checkmark")
                        .font(.theme(.headline))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    FavoriteButton(take: current, library: library, size: 44, event: "favorite_take_review",
                                   screen: Self.screen, colorScheme: colorScheme)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tags, id: \.self) { tag in
                            FilterChip(title: tag, isSelected: library.details(of: take).tags.contains(tag)) { toggle(tag) }
                        }
                        FilterChip(title: String(localized: "Add a Tag"), systemImage: "plus", isSelected: false) {
                            AnalyticsEvents.logButtonClick("review_new_tag", screen: Self.screen)
                            newTag = ""
                            isAddingTag = true
                        }
                    }
                }
                .scrollClipDisabled()

                HStack(spacing: 12) {
                    Button {
                        AnalyticsEvents.logButtonClick("review_record_again", screen: Self.screen)
                        onAgain()
                        dismiss()
                    } label: {
                        Text("Record Again").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .font(.theme(.headline))
                    PrimaryButton("Done") {
                        AnalyticsEvents.logButtonClick("review_done", screen: Self.screen)
                        onDone()
                        dismiss()
                    }
                }

                Button("Delete This Take", role: .destructive) {
                    AnalyticsEvents.logButtonClick("review_delete", screen: Self.screen)
                    player.pause()
                    // iOS asks before a video leaves Photos.
                    Task { if await library.delete(take) { dismiss() } }
                }
                .font(.theme(.subheadline).weight(.semibold))
                .foregroundStyle(AppColors.red(for: colorScheme))
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 20)
            .themedNavigationTitle("Take \(take.number)")
            .toolbar {
                if let asset = take.asset {
                    ToolbarItem(placement: .topBarTrailing) { VideoShareButton(asset: asset, screen: Self.screen) }
                }
            }
            .alert("Add a Tag", isPresented: $isAddingTag) {
                TextField("Tag", text: $newTag)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    let tag = String(newTag.trimmingCharacters(in: .whitespacesAndNewlines).prefix(TakePlayerView.longestTag))
                    if !tag.isEmpty, !library.details(of: take).tags.containsIgnoringCase(tag) { toggle(tag) }
                }
            }
        }
        .themedSheet()
        .task {
            guard player.currentItem == nil, let item = await take.asset?.playerItem() else { return }
            await Task.detached {
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            }.value
            player.replaceCurrentItem(with: item)
        }
        .onDisappear { player.pause() }
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "TakeReview"
            ])
        }
    }

    private func toggle(_ tag: String) {
        AnalyticsEvents.logButtonClick("review_tag", screen: Self.screen)
        var details = library.details(of: take)
        if details.tags.contains(tag) { details.tags.removeAll { $0 == tag } } else { details.tags.append(tag) }
        library.setDetails(details, of: take)
    }
}

/// Shares a video out of Photos, which first has to hand over a copy of it.
struct VideoShareButton: View {
    let asset: PHAsset
    let screen: String
    @State private var isPreparing = false

    var body: some View {
        Button {
            AnalyticsEvents.logButtonClick("share_video_take", screen: screen)
            isPreparing = true
            Task {
                defer { isPreparing = false }
                guard let url = await asset.exportedVideo() else { return }
                Self.share(url)
            }
        } label: {
            if isPreparing {
                ProgressView()
            } else {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        .disabled(isPreparing)
    }

    /// Over whatever is on screen, and the copy deleted once it's done with.
    private static func share(_ url: URL) {
        guard var top = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: url) }
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY,
                                                                      width: 0, height: 0)
        top.present(controller, animated: true)
    }
}

private extension PHAsset {
    /// A copy of the video, as it is in Photos with any edits.
    func exportedVideo() async -> URL? {
        let resources = PHAssetResource.assetResources(for: self)
        guard let resource = resources.first(where: { $0.type == .fullSizeVideo }) ?? resources.first(where: { $0.type == .video })
        else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension((resource.originalFilename as NSString).pathExtension)
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        do {
            try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
            return url
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }
}
