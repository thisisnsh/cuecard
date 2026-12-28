import Foundation

/// A stretch of time the teleprompter was open on a script: playing, paused,
/// restarted or floating over another app. A video recorded during any part
/// of one is a take of that script.
struct TeleprompterSession: Codable, Equatable {
    let start: Date
    var end: Date

    /// Whether any of `start...end` falls inside this session.
    func overlaps(start: Date, end: Date) -> Bool {
        start <= self.end && self.start <= end
    }
}

/// What the user has said about a take.
struct TakeDetails: Codable, Equatable {
    var tags: [String] = []
    var note = ""

    var isEmpty: Bool { tags.isEmpty && note.isEmpty }
}

/// A take recorded as sound only. Photos can't keep sound alone, so it's a
/// file in the app's Documents folder, which the Files app shows as
/// On My iPhone › CueCard.
struct AudioTakeRecord: Codable, Equatable, Identifiable {
    let id: UUID
    /// Where the file is, from the Documents folder.
    let path: String
    let recordedAt: Date
    let duration: TimeInterval
    var isFavorite = false

    var url: URL { TakeStore.documents.appendingPathComponent(path) }
}

/// When the teleprompter was open on each script, and what's been said about
/// its takes, kept in the app's own storage on this device, a folder for each
/// script. A script is filed under its saved note's ID, or the ID it will be
/// saved under.
@MainActor
final class TakeStore {
    static let shared = TakeStore()

    /// What takes recorded without a script are filed under, all together.
    nonisolated static let noScriptID = UUID(uuidString: "C0ECA2D0-0000-4000-8000-000000000001")!

    private let fileManager = FileManager.default
    private let root: URL?
    /// The script the teleprompter is open on, and its sessions so far, the
    /// last one still going.
    private var open: (scriptID: UUID, sessions: [TeleprompterSession])?
    private var heartbeat: Timer?

    /// How often the open session's end is moved up to now. If the app is
    /// quit with the teleprompter up, the session loses no more than this.
    private static let heartbeatInterval: TimeInterval = 2
    /// A heartbeat this late means the app wasn't running in between: it was
    /// suspended with the teleprompter open but nowhere on screen. That time
    /// isn't counted, and a new session starts from now.
    private static let maxGap: TimeInterval = 10

    private init() {
        root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Takes", isDirectory: true)
    }

    /// Every session the teleprompter was open on a script, oldest first.
    func sessions(for scriptID: UUID) -> [TeleprompterSession] {
        if let open, open.scriptID == scriptID { return open.sessions }
        guard let url = sessionsFile(of: scriptID), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([TeleprompterSession].self, from: data)) ?? []
    }

    /// Every script the teleprompter or cards have been open on.
    func scriptIDsWithSessions() -> [UUID] {
        var ids = Set((try? fileManager.contentsOfDirectory(atPath: root?.path ?? ""))?
            .compactMap(UUID.init(uuidString:)) ?? [])
        if let open { ids.insert(open.scriptID) }
        return Array(ids)
    }

    /// The tags and notes of a script's takes, by take ID.
    func details(for scriptID: UUID) -> [String: TakeDetails] {
        guard let url = detailsFile(of: scriptID), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: TakeDetails].self, from: data)) ?? [:]
    }

    /// Keep what's been said about a take. Saying nothing forgets it.
    func setDetails(_ details: TakeDetails, ofTake takeID: String, scriptID: UUID) {
        var all = self.details(for: scriptID)
        all[takeID] = details.isEmpty ? nil : details
        guard let folder = folder(of: scriptID), let url = detailsFile(of: scriptID),
              let data = try? JSONEncoder().encode(all) else { return }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Start counting the teleprompter as open on `scriptID`.
    func begin(scriptID: UUID) {
        end()
        let now = Date()
        open = (scriptID, sessions(for: scriptID) + [TeleprompterSession(start: now, end: now)])
        writeOpenSessions()

        let timer = Timer(timeInterval: Self.heartbeatInterval, repeats: true) { _ in
            Task { @MainActor in TakeStore.shared.beat() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    /// A native camera take also belongs to its card deck or script, even if
    /// saving to Photos completes after the reader closes.
    func recordSession(scriptID: UUID, start: Date, end: Date) {
        let recorded = TeleprompterSession(start: start, end: end)
        if open?.scriptID == scriptID {
            open?.sessions.append(recorded)
            writeOpenSessions()
            return
        }
        let all = sessions(for: scriptID) + [recorded]
        guard let folder = folder(of: scriptID), let url = sessionsFile(of: scriptID),
              let data = try? JSONEncoder().encode(all) else { return }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// The teleprompter closed. Nothing happens if it wasn't open.
    func end() {
        heartbeat?.invalidate()
        heartbeat = nil
        guard open != nil else { return }
        beat(startingOver: false)
        open = nil
    }

    private func beat() {
        beat(startingOver: true)
    }

    /// Move the open session's end up to now, or, after a gap, leave it where
    /// it was and start another.
    private func beat(startingOver: Bool) {
        guard var open, let last = open.sessions.last else { return }
        let now = Date()
        if now.timeIntervalSince(last.end) > Self.maxGap {
            guard startingOver else { return }
            open.sessions.append(TeleprompterSession(start: now, end: now))
        } else {
            open.sessions[open.sessions.count - 1].end = now
        }
        self.open = open
        writeOpenSessions()
    }

    // MARK: - Audio takes

    /// The app's Documents folder, shown in the Files app.
    nonisolated static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Where new audio takes are saved, in the Files app.
    nonisolated static var audioFolder: URL {
        documents.appendingPathComponent(String(localized: "Audio Takes", comment: "A folder in the Files app"),
                                         isDirectory: true)
    }

    /// A script's audio takes whose files are still there, oldest first. One
    /// deleted or moved in the Files app is gone from its takes too.
    func audioTakes(for scriptID: UUID) -> [AudioTakeRecord] {
        allAudioTakes(for: scriptID)
            .filter { fileManager.fileExists(atPath: $0.url.path) }
            .sorted { $0.recordedAt < $1.recordedAt }
    }

    func addAudioTake(_ take: AudioTakeRecord, scriptID: UUID) {
        writeAudioTakes(allAudioTakes(for: scriptID) + [take], scriptID: scriptID)
    }

    func setFavorite(_ isFavorite: Bool, ofAudioTake id: UUID, scriptID: UUID) {
        var takes = allAudioTakes(for: scriptID)
        guard let index = takes.firstIndex(where: { $0.id == id }) else { return }
        takes[index].isFavorite = isFavorite
        writeAudioTakes(takes, scriptID: scriptID)
    }

    /// Deletes the take's file, and forgets it.
    func removeAudioTake(_ id: UUID, scriptID: UUID) {
        var takes = allAudioTakes(for: scriptID)
        guard let index = takes.firstIndex(where: { $0.id == id }) else { return }
        try? fileManager.removeItem(at: takes[index].url)
        takes.remove(at: index)
        writeAudioTakes(takes, scriptID: scriptID)
    }

    private func allAudioTakes(for scriptID: UUID) -> [AudioTakeRecord] {
        guard let url = audioFile(of: scriptID), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([AudioTakeRecord].self, from: data)) ?? []
    }

    private func writeAudioTakes(_ takes: [AudioTakeRecord], scriptID: UUID) {
        guard let folder = folder(of: scriptID), let url = audioFile(of: scriptID),
              let data = try? JSONEncoder().encode(takes) else { return }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// Forgets the script's takes. Its audio files stay in the Files app.
    func remove(scriptID: UUID) {
        guard let folder = folder(of: scriptID) else { return }
        try? fileManager.removeItem(at: folder)
    }

    func removeAll() {
        guard let root else { return }
        try? fileManager.removeItem(at: root)
    }

    // MARK: - Files

    private func folder(of scriptID: UUID) -> URL? {
        root?.appendingPathComponent(scriptID.uuidString, isDirectory: true)
    }

    private func sessionsFile(of scriptID: UUID) -> URL? {
        folder(of: scriptID)?.appendingPathComponent("sessions.json")
    }

    private func detailsFile(of scriptID: UUID) -> URL? {
        folder(of: scriptID)?.appendingPathComponent("details.json")
    }

    private func audioFile(of scriptID: UUID) -> URL? {
        folder(of: scriptID)?.appendingPathComponent("audio.json")
    }

    private func writeOpenSessions() {
        guard let open, let folder = folder(of: open.scriptID), let url = sessionsFile(of: open.scriptID),
              let data = try? JSONEncoder().encode(open.sessions) else { return }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
