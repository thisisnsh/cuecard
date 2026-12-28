import AVFoundation
import Photos
import UIKit

/// A take of a script: a video in the photo library that was being recorded,
/// for any part of it, while a reader was open on the script, or sound alone
/// recorded with its microphone button.
struct Take: Identifiable {
    enum Media {
        case video(PHAsset)
        case audio(AudioTakeRecord)
    }

    let media: Media
    /// 1 for the script's first take, counting up.
    let number: Int

    var id: String {
        switch media {
        case .video(let asset): asset.localIdentifier
        case .audio(let record): record.id.uuidString
        }
    }

    var recordedAt: Date {
        switch media {
        case .video(let asset): asset.creationDate ?? .distantPast
        case .audio(let record): record.recordedAt
        }
    }

    var duration: TimeInterval {
        switch media {
        case .video(let asset): asset.duration
        case .audio(let record): record.duration
        }
    }

    /// Marked as a favorite: in Photos, for a video.
    var isFavorite: Bool {
        switch media {
        case .video(let asset): asset.isFavorite
        case .audio(let record): record.isFavorite
        }
    }

    /// The video in Photos; nil for sound alone.
    var asset: PHAsset? {
        if case .video(let asset) = media { return asset }
        return nil
    }

    /// The sound file, for an audio take.
    var audioURL: URL? {
        if case .audio(let record) = media { return record.url }
        return nil
    }

    var isAudio: Bool { audioURL != nil }
}

/// The takes of one script, found in the photo library by when they were
/// recorded, and kept current as videos come and go.
@MainActor
final class TakesLibrary: NSObject, ObservableObject {
    @Published private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    /// Oldest first.
    @Published private(set) var takes: [Take] = []
    /// The teleprompter has been open on the script, so it may have takes.
    @Published private(set) var hasSessions = false
    /// The tags and notes of each take, by take ID.
    @Published private(set) var details: [String: TakeDetails] = [:]

    private var scriptID: UUID?
    /// These are the takes recorded without a script.
    var isWithoutScript: Bool { scriptID == TakeStore.noScriptID }
    private var isObservingLibrary = false
    private var pendingReload: Task<Void, Never>?

    /// The longest a recording is taken to run. A video started further back
    /// than this before the teleprompter opened isn't looked at.
    nonisolated private static let longestRecording: TimeInterval = 6 * 60 * 60

    var canRead: Bool { status == .authorized || status == .limited }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func load(scriptID: UUID) {
        self.scriptID = scriptID
        reload()
    }

    /// Look again, for a session just ended or a take just recorded.
    func reload() {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard let scriptID else { return }
        let sessions = TakeStore.shared.sessions(for: scriptID)
        hasSessions = !sessions.isEmpty
        details = TakeStore.shared.details(for: scriptID)
        // Audio takes are CueCard's own files: they show without Photos.
        var media = TakeStore.shared.audioTakes(for: scriptID).map(Take.Media.audio)
        if canRead, hasSessions {
            if !isObservingLibrary {
                isObservingLibrary = true
                PHPhotoLibrary.shared().register(self)
            }
            media += Self.videos(recordedDuring: sessions).map(Take.Media.video)
        }
        func date(_ media: Take.Media) -> Date { Take(media: media, number: 0).recordedAt }
        takes = media.sorted { date($0) < date($1) }.enumerated().map { index, media in
            Take(media: media, number: index + 1)
        }
    }

    /// Whether the script has any audio takes, which need no Photos access.
    var hasAudioTakes: Bool { takes.contains(where: \.isAudio) }

    func details(of take: Take) -> TakeDetails {
        details[take.id] ?? TakeDetails()
    }

    func setDetails(_ newDetails: TakeDetails, of take: Take) {
        guard let scriptID, newDetails != details(of: take) else { return }
        details[take.id] = newDetails.isEmpty ? nil : newDetails
        TakeStore.shared.setDetails(newDetails, ofTake: take.id, scriptID: scriptID)
    }

    /// Tags already given to the script's takes, the most used first.
    var usedTags: [String] {
        var counts: [String: Int] = [:]
        for tag in details.values.flatMap(\.tags) {
            counts[tag, default: 0] += 1
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    func requestAccess() async {
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        reload()
    }

    /// Mark the take as a favorite, in Photos for a video, or take the mark off.
    func setFavorite(_ isFavorite: Bool, of take: Take) async {
        switch take.media {
        case .video(let asset):
            try? await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest(for: asset).isFavorite = isFavorite
            }
        case .audio(let record):
            guard let scriptID else { return }
            TakeStore.shared.setFavorite(isFavorite, ofAudioTake: record.id, scriptID: scriptID)
        }
        reload()
    }

    /// Delete the take: a video from Photos, once iOS has asked the user, or
    /// an audio file, which the Takes list asks about itself. Its tags and
    /// notes are forgotten. Whether it was deleted.
    @discardableResult
    func delete(_ take: Take) async -> Bool {
        switch take.media {
        case .video(let asset):
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets([asset] as NSArray)
                }
            } catch {
                return false
            }
        case .audio(let record):
            guard let scriptID else { return false }
            TakeStore.shared.removeAudioTake(record.id, scriptID: scriptID)
        }
        setDetails(TakeDetails(), of: take)
        reload()
        return true
    }

    /// The user's own albums in Photos that a video can be put in, by name.
    func albums() -> [PHAssetCollection] {
        var albums: [PHAssetCollection] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { album, _, _ in
                if album.canPerform(.addContent) { albums.append(album) }
            }
        return albums.sorted {
            ($0.localizedTitle ?? "").localizedStandardCompare($1.localizedTitle ?? "") == .orderedAscending
        }
    }

    /// The IDs of the albums the take is in.
    func albumIDs(holding take: Take) -> Set<String> {
        var ids: Set<String> = []
        guard let asset = take.asset else { return ids }
        PHAssetCollection.fetchAssetCollectionsContaining(asset, with: .album, options: nil)
            .enumerateObjects { album, _, _ in ids.insert(album.localIdentifier) }
        return ids
    }

    /// Put the take in an album, or take it out.
    func setTake(_ take: Take, isIn: Bool, album: PHAssetCollection) async {
        guard let asset = take.asset else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest(for: album)
            if isIn {
                request?.addAssets([asset] as NSArray)
            } else {
                request?.removeAssets([asset] as NSArray)
            }
        }
    }

    /// Make a new album in Photos with the take in it.
    func addTake(_ take: Take, toNewAlbumNamed name: String) async {
        guard let asset = take.asset else { return }
        try? await PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
                .addAssets([asset] as NSArray)
        }
    }

    /// Videos whose recording overlaps a session, oldest first.
    nonisolated static func videos(recordedDuring sessions: [TeleprompterSession]) -> [PHAsset] {
        // A recording that overlaps a session started before it ended, and no
        // longer than the longest recording before it began. Overlapping
        // stretches are merged to keep the query short.
        var windows: [(start: Date, end: Date)] = []
        for session in sessions.sorted(by: { $0.start < $1.start }) {
            let start = session.start.addingTimeInterval(-longestRecording)
            if let last = windows.last, start <= last.end {
                windows[windows.count - 1].end = max(last.end, session.end)
            } else {
                windows.append((start, session.end))
            }
        }

        let options = PHFetchOptions()
        options.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: windows.map { window in
            NSPredicate(format: "creationDate >= %@ AND creationDate <= %@",
                        window.start as NSDate, window.end as NSDate)
        })
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

        var videos: [PHAsset] = []
        PHAsset.fetchAssets(with: .video, options: options).enumerateObjects { asset, _, _ in
            guard let start = asset.creationDate else { return }
            let end = start.addingTimeInterval(max(asset.duration, 0))
            if sessions.contains(where: { $0.overlaps(start: start, end: end) }) {
                videos.append(asset)
            }
        }
        return videos
    }
}

/// How many takes each script has, for the library to show beside it.
@MainActor
final class TakeCounts: NSObject, ObservableObject {
    /// Scripts with no takes aren't in here.
    @Published private(set) var counts: [UUID: Int] = [:]
    /// Each script's newest takes, newest first, as many as the library shows.
    @Published private(set) var recent: [UUID: [PHAsset]] = [:]

    /// How many of a script's takes the library shows pictures of.
    static let recentLimit = 3

    private var isObservingLibrary = false
    private var pendingReload: Task<Void, Never>?
    private var loading: Task<Void, Never>?

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    func count(for scriptID: UUID) -> Int {
        counts[scriptID] ?? 0
    }

    /// The script's newest takes, newest first.
    func recentTakes(for scriptID: UUID) -> [PHAsset] {
        recent[scriptID] ?? []
    }

    /// Count again, for a session just ended or a take just recorded. Videos
    /// only once Photos can be read: the library never asks for access
    /// itself. Audio takes are CueCard's own, and always count.
    func reload() {
        let ids = TakeStore.shared.scriptIDsWithSessions()
        var audioCounts: [UUID: Int] = [:]
        for id in ids {
            let count = TakeStore.shared.audioTakes(for: id).count
            if count > 0 { audioCounts[id] = count }
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            loading?.cancel()
            if audioCounts != counts { counts = audioCounts }
            recent = [:]
            return
        }
        if !isObservingLibrary {
            isObservingLibrary = true
            PHPhotoLibrary.shared().register(self)
        }

        let sessions = ids.map { ($0, TakeStore.shared.sessions(for: $0)) }
        let limit = Self.recentLimit
        loading?.cancel()
        loading = Task {
            let (counted, newest) = await Task.detached(priority: .userInitiated) {
                var counts: [UUID: Int] = [:]
                var newest: [UUID: [PHAsset]] = [:]
                for (id, sessions) in sessions where !sessions.isEmpty {
                    let videos = TakesLibrary.videos(recordedDuring: sessions)
                    guard !videos.isEmpty else { continue }
                    counts[id] = videos.count
                    newest[id] = Array(videos.suffix(limit).reversed())
                }
                return (counts, newest)
            }.value
            guard !Task.isCancelled else { return }
            let all = counted.merging(audioCounts, uniquingKeysWith: +)
            if all != counts { counts = all }
            if newest != recent { recent = newest }
        }
    }
}

extension TakeCounts: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            pendingReload?.cancel()
            pendingReload = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                reload()
            }
        }
    }
}

extension TakesLibrary: PHPhotoLibraryChangeObserver {
    /// Changes come in bursts, a video being saved or iCloud catching up, so
    /// a burst is looked at once it settles.
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in
            pendingReload?.cancel()
            pendingReload = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                reload()
            }
        }
    }
}

extension PHAsset {
    /// The video's first frame, or as near as the library has, at `size` points.
    func thumbnail(size: CGSize, scale: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        // A take kept only in iCloud still shows its picture.
        options.isNetworkAccessAllowed = true
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImage(for: self, targetSize: pixels, contentMode: .aspectFill,
                                                  options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// The video ready to play, once enough of it is on the device.
    func playerItem() async -> AVPlayerItem? {
        let options = PHVideoRequestOptions()
        // Photos supplies the current rendered version, including Cinematic
        // adjustments. Automatic delivery may stream a 720p iCloud rendition.
        options.version = .current
        options.deliveryMode = .highQualityFormat
        // A take kept only in iCloud comes down to play.
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestPlayerItem(forVideo: self, options: options) { item, _ in
                continuation.resume(returning: item)
            }
        }
    }
}
