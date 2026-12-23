import Foundation

/// Where the share sheet leaves text and files for the app to pick up. The
/// Share extension can't open the app or reach its scripts, so it puts what
/// was shared in a folder both can see, and the app takes it in the next time
/// it's opened.
enum SharedInbox {
    static let appGroup = "group.com.thisisnsh.cuecard.ios"

    enum Item {
        /// Words shared on their own, with no name.
        case text(String)
        /// A file, under the name it was shared with, in a folder of its own.
        case file(URL)
    }

    /// The name words are kept under. A shared file is in a folder instead.
    private static let textExtension = "sharedtext"

    /// Nil where the app group isn't set up for this build.
    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    private static func contents() -> [URL] {
        guard let folder else { return [] }
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                 options: .skipsHiddenFiles)) ?? []
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// A name for something new, which sorts after everything already there.
    private static func newName() -> String {
        String(format: "%014.0f-", Date().timeIntervalSince1970 * 1000) + UUID().uuidString
    }

    // MARK: - From the share sheet

    struct Unavailable: Error {}

    static func add(text: String) throws {
        let folder = try readyFolder()
        try Data(text.utf8).write(to: folder.appendingPathComponent("\(newName()).\(textExtension)"),
                                  options: .atomic)
    }

    /// Copies the file in under a hidden name, then shows it, so the app
    /// never finds half of one.
    static func add(fileAt url: URL, named name: String) throws {
        let folder = try readyFolder()
        let id = newName()
        let hidden = folder.appendingPathComponent(".\(id)", isDirectory: true)
        try FileManager.default.createDirectory(at: hidden, withIntermediateDirectories: true)
        do {
            try FileManager.default.copyItem(at: url, to: hidden.appendingPathComponent(name))
            try FileManager.default.moveItem(at: hidden, to: folder.appendingPathComponent(id, isDirectory: true))
        } catch {
            try? FileManager.default.removeItem(at: hidden)
            throw error
        }
    }

    private static func readyFolder() throws -> URL {
        guard let folder else { throw Unavailable() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - In the app

    static var isEmpty: Bool { contents().isEmpty }

    /// What's been shared, oldest first, each with the entry to `remove` once
    /// it has been taken in.
    static func items() -> [(item: Item, entry: URL)] {
        contents().compactMap { entry in
            if entry.pathExtension == textExtension {
                guard let data = try? Data(contentsOf: entry) else { return nil }
                return (.text(String(decoding: data, as: UTF8.self)), entry)
            }
            guard let file = try? FileManager.default.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil).first
            else { return nil }
            return (.file(file), entry)
        }
    }

    static func remove(_ entry: URL) {
        try? FileManager.default.removeItem(at: entry)
    }
}
