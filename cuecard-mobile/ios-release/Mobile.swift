// Appended only to the disposable simulator build.
private struct StoreScene: View {
    @EnvironmentObject var service: SettingsService
    static let shot = ProcessInfo.processInfo.environment["SHOT"]!
    static let stories = try! JSONDecoder().decode(Stories.self, from: Data(#"""
STORIES_JSON
"""#.utf8))

    struct Stories: Decodable {
        let script, camera: String
        let cards: [String]
        let notes: [[String]]
    }

    static func seed() {
        let service = SettingsService.shared
        UserDefaults.standard.set(10, forKey: "teleprompter_tap_hints_shown")
        UserDefaults.standard.set(try! JSONEncoder().encode(shot == "cards" ? [LibraryRoute.editor] : []),
                                  forKey: "library_path")
        if service.savedNotes.isEmpty {
            for row in stories.notes.reversed() {
                let content = ["script": stories.script, "camera": stories.camera,
                               "cards": stories.cards.joined(separator: "\n[separator]\n")][row[2]] ?? row[2]
                _ = service.createCollection(named: row[1])
                _ = service.importNote(title: row[0], content: content, collection: row[1])
            }
        }
        if let deck = service.savedNotes.first(where: { $0.mode == .cards }) {
            service.loadNote(deck)
        }
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        var settings = TeleprompterSettings.default
        settings.scriptMode = shot == "cards" ? .cards : .teleprompter
        settings.timerMinutes = 3
        settings.fontSize = shot == "camera" ? (pad ? 52 : 30) : (pad ? 50 : 32)
        settings.cards.editorFontSize = pad ? 32 : 21
        settings.pipFontSize = 19
        if shot == "theme" { settings.themeID = "ocean" }
        service.settings = settings
        if shot == "library" && !service.hasNotesFolder {
            let folder = URL.documentsDirectory.appendingPathComponent("Scripts")
            try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try! service.chooseNotesFolder(folder)
        }
        if shot == "reader" {
            TeleprompterPiPManager.exportPage(text: stories.script, settings: settings)
        }
    }

    var body: some View {
        switch Self.shot {
        case "library", "cards": LibraryView()
        case "theme":
            if UIDevice.current.userInterfaceIdiom == .pad {
                LibraryView()
                    .sheet(isPresented: .constant(true)) {
                        NavigationStack { ThemeView(settingsService: service) }
                            .themedSheet()
                    }
            } else {
                NavigationStack { ThemeView(settingsService: service) }
            }
        default:
            TeleprompterView(content: TeleprompterParser.parseNotes(
                Self.shot == "camera" ? Self.stories.camera : Self.stories.script))
        }
    }
}
