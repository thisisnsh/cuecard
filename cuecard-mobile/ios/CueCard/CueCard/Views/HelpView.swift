import SwiftUI
import FirebaseAnalytics

// MARK: - Pages

/// The screens help opens from. Every one shows the same help; the page only
/// tells analytics where it was opened.
enum HelpPage: String {
    case settings
}

struct HelpTopic: Identifiable {
    let title: String
    let detail: String

    var id: String { title }

    init(_ title: LocalizedStringResource, detail: LocalizedStringResource) {
        self.title = String(localized: title)
        self.detail = String(localized: detail)
    }

    /// How many of `words` are in the title or the explanation, ignoring
    /// case and accents.
    func matchCount(of words: [String]) -> Int {
        words.filter { title.localizedStandardContains($0) || detail.localizedStandardContains($0) }.count
    }
}

private struct HelpSection: Identifiable {
    /// Names the section in analytics, the same in every language.
    let id: String
    let title: String
    /// What's in it, under the title on the front page.
    let summary: String
    let systemImage: String
    var topics: [HelpTopic]

    init(_ id: String, title: LocalizedStringResource, summary: LocalizedStringResource,
         systemImage: String, topics: [HelpTopic]) {
        self.id = id
        self.title = String(localized: title)
        self.summary = String(localized: summary)
        self.systemImage = systemImage
        self.topics = topics
    }
}

// MARK: - Topics

private enum AllHelp {
    /// Suggestions are left out on an iPhone with no Apple Intelligence.
    static var writing: HelpSection {
        var section = allWriting
        if OnDeviceModelAvailability.current == .unsupported {
            section.topics.removeAll { $0.id == suggestionsTopic.id }
        }
        return section
    }

    private static let suggestionsTopic = HelpTopic("Suggestions AI",
                  detail: "Tap the sparkles button at the top of a script or deck to have Apple Intelligence on this iPhone suggest spelling fixes, rewrites, cues, anchors, line breaks, and bold or italic words. Suggestions show one at a time below your script. Tap Use It or Skip, and tap the X when you're done. Needs Apple Intelligence turned on.")

    private static let allWriting = HelpSection("writing", title: "Writing",
                                    summary: "Modes, cues, formatting, images and cards",
                                    systemImage: "pencil", topics: [
        HelpTopic("Script or Cards",
                  detail: "In Scripts, tap + at the top. A script scrolls as you read it out. Cards show one thought at a time. To turn one into the other, open it and tap ••• › Copy as Cards or Copy as a Script. The one you have stays as it is."),
        HelpTopic("Add Cues",
                  detail: "Cues are reminders like [pause], shown in color and not read out. Tap one of the ready-made cues above the keyboard, tap My Cue to write your own, or type [."),
        HelpTopic("Bold and Italic",
                  detail: "Select words and tap Bold or Italic above the keyboard. Or type *bold* or _italic_."),
        HelpTopic("Add Anchors",
                  detail: "Anchors mark spots in your script, like [anchor]. Type one or tap Anchor above the keyboard. While you read, the buttons beside Play jump to the anchor before or after."),
        HelpTopic("Add Images",
                  detail: "Tap Photo above the keyboard, or paste an image in. The Lock Screen and Apple Watch show a photo symbol in their place."),
        HelpTopic("Add Cards",
                  detail: "Each box in the editor is one card. Tap New Card to add another at the end, or Split Card above the keyboard to start one where you're writing. What's after the cursor moves to the new card."),
        HelpTopic("Start Cards as You Type",
                  detail: "In Settings, tap Cards, then set Start a New Card to After New Line or After Blank Line. A new card then starts there as you type or paste. Cards you already have stay as they are."),
        HelpTopic("Reorder Cards",
                  detail: "Drag the handle at the top right of a card to move it. To put it back, tap ••• › Undo Move at the top of the editor."),
        HelpTopic("Keep Cards Short",
                  detail: "A card holds 280 characters, or 120 with Show on Lock Screen on. The card you're writing shows its count, and what runs over is marked in red."),
        HelpTopic("Duplicate or Remove Cards",
                  detail: "Open the deck and tap ••• › Choose Cards, or touch and hold a card. Pick the cards you want, then tap Duplicate or Remove."),
        suggestionsTopic
    ])

    static let notes = HelpSection("notes", title: "Saving and Backup",
                                    summary: "Finding, collections, import, versions and sharing",
                                    systemImage: "rectangle.stack", topics: [
        HelpTopic("Open a Script",
                  detail: "Scripts and cards are in one list, in the Scripts tab, with the one you had open last at the top. Tap one to write in it. Touch and hold it to read, record or float it right away."),
        HelpTopic("Find a Script",
                  detail: "Pull the list down and type in the search field to find scripts by their title or by words in them, and takes by their tags and notes. Tap Scripts, Cards or a collection at the top to see only those."),
        HelpTopic("Saving",
                  detail: "There's no Save button. CueCard saves as you write, and keeps earlier versions to go back to."),
        HelpTopic("Rename, Duplicate or Delete",
                  detail: "To rename a script, tap its title in the editor, or touch and hold it in the list. Duplicate and Delete are there too. After deleting one, tap Undo to bring it back. To delete every script, tap ••• › Delete All Scripts above the list."),
        HelpTopic("Organize in Collections",
                  detail: "Touch and hold a script and tap Collection to put it in one, make a new one, or take it out. Tap a collection at the top of the list to see only its scripts. Touch and hold a collection to rename or delete it. Tap ••• › Sort By to change the order."),
        HelpTopic("Import or Paste",
                  detail: "In Scripts, tap +, then Import a File to add a text file or a TextPack, or Paste to start with the text you copied."),
        HelpTopic("Go Back to an Earlier Version",
                  detail: "CueCard keeps a version each time you stop writing. In the editor, tap ••• › Earlier Versions, pick one to see what changed, then tap Go Back to This Version."),
        HelpTopic("Keep Scripts if the App Is Removed",
                  detail: "Until you choose a storage folder, scripts are kept only in CueCard, and removing the app deletes them for good. In Settings, tap Storage Folder to keep each script there as a text file, and pick one in iCloud Drive to keep them there too. To change it or stop, tap Storage Folder again."),
        HelpTopic("Your Privacy",
                  detail: "There's no account, and CueCard doesn't upload your scripts. They're kept on this iPhone, and in the storage folder if you choose one."),
        HelpTopic("Share a Script",
                  detail: "Touch and hold a script and tap Share, or tap ••• in the editor. It's sent as text, cues included. A script with images is sent as a TextPack, with its images.")
    ])

    static let settings = HelpSection("settings", title: "Settings & Timer",
                                    summary: "Text size, themes, timer and language",
                                    systemImage: "gearshape", topics: [
        HelpTopic("Change Text Size",
                  detail: "While you read, tap the button at the top right and drag the slider. For the editor, the floating window or an exact size, go to Settings and tap Teleprompter, Cards or Floating Window."),
        HelpTopic("Change Colors and Font",
                  detail: "In Settings, tap Theme, then tap a theme to use it. It sets the colors and font of the whole app, with your cues and the timer."),
        HelpTopic("Make Your Own Theme",
                  detail: "In Settings, tap Theme. Pick the theme closest to what you want and tap New Theme, then set its font and colors. Light and Dark each have colors of their own. To change it later, tap Edit beside it. To delete it, swipe it left."),
        HelpTopic("Use Dark Mode",
                  detail: "In Settings, tap Theme, then Dark or Light, or Match iPhone to follow your iPhone."),
        HelpTopic("Set a Timer",
                  detail: "In the editor, tap ••• › Timer. Pick a time or set an exact one, and when it warns you. Scripts share one timer, and cards have their own."),
        HelpTopic("Hide the Timer",
                  detail: "In the editor, tap ••• › Timer and turn off Show the Time."),
        HelpTopic("Count Down Before Scrolling",
                  detail: "In a script's timer, set Count Me In to get a few seconds before it starts scrolling. While it counts, tap Start Now to skip the wait."),
        HelpTopic("Change the Language",
                  detail: "In Settings, tap Language, and pick one in the Settings app. It's only offered once your iPhone has a second language, in Settings › General › Language & Region. CueCard is in English, French, Portuguese, Russian and Spanish.")
    ])

    private static let followVoiceTopic = HelpTopic("Follow My Voice",
                  detail: "Choose My Voice at the bottom while you read, then tap Play. The script moves as you read it aloud and waits when you stop, and the timer starts with your first words. To go back to scrolling by itself, choose Steady Speed. Your voice never leaves this iPhone.")

    /// The Play or Pause control needs iOS 18. The Action button is only
    /// named on an iPhone that has one.
    private static var controlTopic: HelpTopic? {
        guard #available(iOS 18.0, *) else { return nil }
        if DeviceModel.hasActionButton {
            return HelpTopic("Play or Pause Without Touching the Screen",
                             detail: "Open Control Center, tap + at the top left, then Add a Control, and pick CueCard's Play or Pause. You can also put it on the Lock Screen, or on the Action button in the Settings app, under Action Button › Controls.")
        }
        return HelpTopic("Play or Pause Without Touching the Screen",
                         detail: "Open Control Center, tap + at the top left, then Add a Control, and pick CueCard's Play or Pause. You can also put it on the Lock Screen.")
    }

    static var teleprompter: HelpSection {
        HelpSection("teleprompter", title: "Reading Aloud",
                    summary: "Speed, your voice, mirroring and the timer",
                    systemImage: "text.alignleft", topics: [
            HelpTopic("Play and Pause",
                  detail: "The controls fade while the script scrolls so they stay out of the way. Tap the screen to show them again."),
            HelpTopic("Start Over",
                  detail: "Tap the round arrow at the bottom to go back to the start of the script, with the timer reset."),
            HelpTopic("Scroll by Hand",
                      detail: "Drag the script to go back or skip ahead. It keeps scrolling from where you leave it."),
            HelpTopic("Change Speed",
                  detail: "Drag the slider at the bottom, between the tortoise and the hare. It sets how many lines pass each minute. To type an exact speed, go to Settings › Teleprompter."),
            HelpTopic("Mirror",
                  detail: "While you read, tap the button at the top right, then Mirror, to flip the text for a teleprompter's glass. The floating window flips too."),
            HelpTopic("Keep Your Place",
                  detail: "The arrow at the side of the script marks the line to read. Drag it up or down to read where it suits your eyes. To hide it, tap the button at the top right and turn off Reading Line."),
            HelpTopic("Change the Script Area",
                  detail: "While you read, tap the button at the top right, then Script Area, and drag an edge. The left and right move together, the top and bottom on their own. Drag the bottom up to read from a few lines near the camera. Tap Reset to go back."),
            HelpTopic("Know When Time Is Running Out",
                      detail: "The timer changes color when you're near the end and again once you're over time. The colors are part of your theme, in Settings."),
            followVoiceTopic
        ].compactMap { $0 })
    }

    static var floating: HelpSection {
        HelpSection("floating_window", title: "Over Other Apps",
                    summary: "Your script on top of any app",
                    systemImage: "pip", topics: [
            HelpTopic("Float a Script",
                      detail: "In the editor, tap Float, check how it looks, then tap Start Floating. Your script stays on top of whatever you open, handy on video calls. Leaving CueCard while a script is open to read floats it too. It doesn't float while CueCard's camera is on."),
            HelpTopic("Change the Floating Window",
                      detail: "Set its shape and text size each time you tap Float, or in Settings › Floating Window. Rotation there turns its text when you hold your iPhone sideways."),
            controlTopic
        ].compactMap { $0 })
    }

    static let cards = HelpSection("cards", title: "Cards",
                                    summary: "Turning cards, the timer and the Lock Screen",
                                    systemImage: "rectangle.on.rectangle", topics: [
        HelpTopic("Turn Cards",
                  detail: "Swipe left for the next card, and right to go back, or tap the arrows at the bottom. After the last card, you see how long you took. Tap Start Over to read the deck again."),
        HelpTopic("Turn Cards with Your Voice",
                  detail: "Choose My Voice at the bottom and read your cards aloud. Each card turns once you've said its last words, and your Apple Watch and the Lock Screen turn with it. A card with only a picture stays up until you start the next one. You can still swipe any time. To turn it off, choose Swipe."),
        HelpTopic("Make Cards Smaller",
                  detail: "While you read, tap the button at the top right, then Card Area, and drag an edge. Drag the bottom up to keep cards near the camera. Longer cards scroll."),
        HelpTopic("Read from the Lock Screen",
                  detail: "In Settings, tap Cards and turn on Show on Lock Screen. While a deck is open, lock your iPhone and tap Back and Next on the Lock Screen to turn cards. The buttons ask for Face ID, Touch ID or your passcode. Cards over 120 characters are cut short there. If the deck doesn't show, check that Live Activities are on for CueCard in the Settings app."),
        HelpTopic("Count Up Without a Timer",
                  detail: "The time at the top counts down your timer. With no timer set, it counts up from when you started.")
    ])

    /// Volume buttons and headphone remotes start and stop a take from
    /// iOS 17.2.
    private static var recordButtonsTopic: HelpTopic? {
        guard #available(iOS 17.2, *) else { return nil }
        return HelpTopic("Record Without Touching the Screen",
                         detail: "With the camera open, press a volume button, or the button on AirPods, wired headphones or a Bluetooth mic, to start recording. Press it again to stop.")
    }

    static var camera: HelpSection {
        HelpSection("camera", title: "Recording",
                    summary: "Recording, video quality, focus and zoom",
                    systemImage: "video", topics: [
            HelpTopic("Record a Video",
                  detail: "Tap Record in the editor. Tap the red button to start, and tap it again to stop. The video is saved to Photos and opens for you to watch. Tag it, record again, or tap Done."),
            HelpTopic("Record Audio Only",
                  detail: "Tap Record in the editor, then choose Audio at the bottom. Tap the red button to record, then the square to stop. Each take is saved in the Files app, in On My iPhone › CueCard, and shows with the script's takes. Tap the gear beside the red button to choose the quality and the microphone."),
            recordButtonsTopic,
            HelpTopic("Record in Step with the Script",
                  detail: "The script starts scrolling when you start recording, and pauses with it. To scroll on your own, turn off Scroll with the Recording in the camera's settings."),
            HelpTopic("Choose How Videos Record",
                  detail: "Tap the gear beside the red button, or go to Settings › Camera, to pick the resolution and frame rate. Show Advanced has dynamic range, codec and stabilization. Each change shows in the camera right away."),
            HelpTopic("Blur the Background",
                  detail: "Tap the gear beside the red button and turn on Blur the Background. The camera keeps you in focus as you move, as Cinematic mode does in the Camera app. It's there on iPhones that record Cinematic video, with iOS 26 or later, and needs good light. Afterward, change the focus or the blur in Photos by tapping Edit."),
            HelpTopic("Focus and Zoom the Camera",
                      detail: "The camera keeps focus and brightness on your face, even when your hands move in front of it. Tap the screen to focus there instead, and touch and hold to lock focus and brightness. Drag the sun beside the square up to brighten the video, or down to darken it. Pinch to zoom, or tap the zoom button next to the red button to step through its stops, such as 0.5×, 1× and 2×. Next time, the camera opens on the front or back camera and at the zoom you left it on. With Blur the Background on, a tap picks who to keep in focus."),
            HelpTopic("Stay in Frame",
                  detail: "Tap the gear beside the red button and turn on Keep Me in Frame. The camera uses Center Stage to follow you as you move. It's there on cameras that have Center Stage. It can't run with Blur the Background or Save Depth: turning one of those on turns it off."),
            HelpTopic("Read Over the Camera",
                      detail: "Your words are drawn over the camera, and stay out of the video. To see more or less of the camera behind them, drag Camera Visibility in the camera's settings.")
        ].compactMap { $0 })
    }

    static let takes = HelpSection("takes", title: "Takes",
                                    summary: "The videos you record with a script",
                                    systemImage: "film.stack", topics: [
        HelpTopic("Find Your Takes",
                  detail: "Videos you record with a script or deck open, in CueCard or in another app under the floating window, are kept as its takes. They're all in the Takes tab, and each script's are also at the top of its editor."),
        HelpTopic("Play a Take",
                  detail: "Tap a take to play it right in CueCard. Below the video, add tags and notes, like what worked and what to change next time. Tags then show at the top of the Takes tab."),
        HelpTopic("Favorite a Take",
                  detail: "Tap the heart on a take. It's a favorite in Photos too."),
        HelpTopic("Add to an Album",
                  detail: "Play a take and tap Albums to put it in a Photos album."),
        HelpTopic("Delete a Take",
                  detail: "Play a take and tap the trash button, or swipe left on it in a script's takes. It's deleted from Photos too."),
        HelpTopic("Where Takes Are Kept",
                  detail: "Your videos stay in Photos, and nothing leaves this device. CueCard needs access to Photos to show them, and with access to only some videos, some takes may be missing.")
    ])

    static let appleWatch = HelpSection("apple_watch", title: "Apple Watch",
                                    summary: "Control the teleprompter and read cards",
                                    systemImage: "applewatch", topics: [
        HelpTopic("Install on Apple Watch",
                  detail: "Open the Watch app on your iPhone. Under Available Apps, tap Install next to CueCard. Or go to Settings › Apple Watch in CueCard."),
        HelpTopic("Control the Teleprompter",
                  detail: "Open a script on your iPhone. The watch shows its timer and can play, pause or go back 10 seconds."),
        HelpTopic("Read Cards on Your Wrist",
                  detail: "Open a deck on your iPhone and it shows on the watch too. Turning a card on either one moves both, and so does your voice. Set how big cards are in Settings › Apple Watch."),
        HelpTopic("Keep Scripts on the Watch",
                  detail: "In Settings, tap Apple Watch and turn on the ones to keep there. Or touch and hold one in Scripts and tap Keep on Apple Watch. You can then read it without your iPhone."),
        HelpTopic("Stay on Screen",
                  detail: "The watch goes back to the clock after a while. In the Watch app, go to General › Return to Clock › CueCard and set it to 1 hour.")
    ])

    static var sections: [HelpSection] {
        [writing, teleprompter, cards, camera, floating, takes, notes, settings, appleWatch]
    }
}

/// Every help topic with the section it's in, for answering questions from.
enum HelpLibrary {
    static var topics: [(section: String, topic: HelpTopic)] {
        AllHelp.sections.flatMap { section in section.topics.map { (section.title, $0) } }
    }

    /// A section of help as the model reads it.
    struct Chapter {
        /// The section's id, the same in every language.
        let id: String
        let title: String
        let summary: String
        let topics: [HelpTopic]

        /// The section's title once, then each topic on a line of its own.
        /// Naming the section on every topic instead would cost a few
        /// hundred tokens of the model's small context.
        var text: String {
            ([title] + topics.map { "- \($0.title): \($0.detail)" }).joined(separator: "\n")
        }
    }

    /// Every section of help, in the order help lists them.
    static var chapters: [Chapter] {
        AllHelp.sections.map { Chapter(id: $0.id, title: $0.title, summary: $0.summary, topics: $0.topics) }
    }

    /// `chapters` as plain text for the model to answer from.
    static func text(of chapters: [Chapter]) -> String {
        chapters.map(\.text).joined(separator: "\n\n")
    }

    /// The topics with at least one of the words in `query`, those with the
    /// most of them first, and otherwise in the order help lists them.
    static func search(_ query: String) -> [(section: String, topic: HelpTopic)] {
        var seen = Set<String>()
        var words: [String] = []
        for word in query.split(whereSeparator: \.isWhitespace) where seen.insert(word.lowercased()).inserted {
            words.append(String(word))
        }

        typealias Match = (index: Int, count: Int)
        let all = topics
        var matches: [Match] = []
        for (index, entry) in all.enumerated() {
            let count = entry.topic.matchCount(of: words)
            if count > 0 { matches.append((index, count)) }
        }
        matches.sort { a, b in a.count != b.count ? a.count > b.count : a.index < b.index }
        return matches.map { all[$0.index] }
    }
}

// MARK: - Help Sheet

/// The same help on every page. Where Apple Intelligence can answer, it
/// opens on asking a question, with the sections to browse below; otherwise
/// on the sections, with a search across all of them.
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    let page: HelpPage

    static let screen = "help"

    private var asksFirst: Bool {
        OnDeviceModelAvailability.current == .available
    }

    var body: some View {
        NavigationStack {
            if asksFirst {
                HelpAssistantView(browse: AnyView(HelpBrowseCards(close: close)), close: close)
            } else {
                HelpTopicsList(close: close)
            }
        }
        .themedSheet()
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "HelpView",
                "page": page.rawValue
            ])
        }
    }

    /// Closes the whole sheet, from the front page or a section.
    private func close() {
        dismiss()
    }
}

private extension View {
    /// Help's search, under its title. Not on a Mac, where clicking into a
    /// search field in the bar closes the app: the list has its own there.
    @ViewBuilder
    func searchableInNavigationBar(text: Binding<String>) -> some View {
        if ProcessInfo.processInfo.isiOSAppOnMac {
            self
        } else {
            searchable(text: text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search Help")
        }
    }
}

/// Help's front page where Apple Intelligence can't answer: every section,
/// with the links to report a bug, ask for a feature and see what's new, and
/// a search across all the topics.
private struct HelpTopicsList: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @ObservedObject private var whatsNew = WhatsNewService.shared

    let close: () -> Void

    @State private var query = ""

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespaces)
    }

    /// The topics with any of the words searched for, best match first.
    private var results: [(section: String, topic: HelpTopic)] {
        HelpLibrary.search(trimmedQuery)
    }

    var body: some View {
        ThemedList {
            if ProcessInfo.processInfo.isiOSAppOnMac {
                Section {
                    TextField("Search Help", text: $query)
                        .autocorrectionDisabled()
                }
            }
            if trimmedQuery.isEmpty {
                frontPage
            } else {
                Section {
                    ForEach(results, id: \.topic.id) { result in
                        HelpTopicRow(topic: result.topic, section: result.section, isExpanded: true)
                    }
                }
            }
        }
        .listSectionSpacing(.compact)
        // The list's own gap above the first group is too much under the
        // search field.
        .contentMargins(.top, 8, for: .scrollContent)
        .overlay {
            if !trimmedQuery.isEmpty && results.isEmpty {
                ContentUnavailableView.search(text: trimmedQuery)
            }
        }
        .searchableInNavigationBar(text: $query)
        .themedNavigationTitle("Help")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    AnalyticsEvents.logButtonClick("help_topics_done", screen: HelpView.screen)
                    close()
                }
            }
        }
    }

    @ViewBuilder
    private var frontPage: some View {
        // Only where the iPhone has Apple Intelligence to answer with. While
        // it isn't ready, the page says why.
        if OnDeviceModelAvailability.current != .unsupported {
            Section {
                NavigationLink {
                    HelpAssistantView(close: close)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(AppColors.accent(for: colorScheme))
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Help AI")
                                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                            Text("Answered on this iPhone with Apple Intelligence")
                                .font(.theme(.footnote))
                                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .simultaneousGesture(TapGesture().onEnded {
                    AnalyticsEvents.logButtonClick("help_ask_ai", screen: HelpView.screen)
                })
            }
        }

        Section {
            Button {
                AnalyticsEvents.logButtonClick("report_bug", screen: HelpView.screen)
                openURL(AppLinks.bugReport)
            } label: {
                linkRow("Report a Bug", systemImage: "ladybug")
            }

            Button {
                AnalyticsEvents.logButtonClick("request_feature", screen: HelpView.screen)
                openURL(AppLinks.featureRequest)
            } label: {
                linkRow("Request a Feature", systemImage: "lightbulb")
            }

            if whatsNew.release != nil {
                Button {
                    AnalyticsEvents.logButtonClick("whats_new", screen: HelpView.screen)
                    whatsNew.show()
                } label: {
                    linkRow("What's New in \(whatsNew.version)", systemImage: "sparkles")
                }
            }
        }

        Section {
            ForEach(AllHelp.sections) { section in
                NavigationLink {
                    HelpSectionView(section: section, event: "section_\(section.id)", close: close)
                } label: {
                    HelpSectionLabel(section: section)
                }
            }
        }
    }

    private func linkRow(_ title: LocalizedStringKey, systemImage: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            Spacer()
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        }
        .contentShape(Rectangle())
    }
}

/// A section's symbol, title and what's in it.
private struct HelpSectionLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    let section: HelpSection

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: section.systemImage)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(section.title)
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Text(section.summary)
                    .font(.theme(.footnote))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
        }
        .padding(.vertical, 2)
    }
}

/// The help to browse, under the question on the asking page: the links,
/// then the sections, each group on a card of its own. What's typed is a
/// question for AI, so it doesn't narrow them.
private struct HelpBrowseCards: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL
    @ObservedObject private var whatsNew = WhatsNewService.shared

    let close: () -> Void

    var body: some View {
        sections
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Browse Help")
                .font(.theme(.subheadline).weight(.semibold))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .padding(.top, 12)

            card {
                link("Report a Bug", systemImage: "ladybug", event: "report_bug_browse") {
                    openURL(AppLinks.bugReport)
                }
                divider
                link("Request a Feature", systemImage: "lightbulb", event: "request_feature_browse") {
                    openURL(AppLinks.featureRequest)
                }
                if whatsNew.release != nil {
                    divider
                    link("What's New in \(whatsNew.version)", systemImage: "sparkles", event: "whats_new_browse") {
                        whatsNew.show()
                    }
                }
            }

            card {
                ForEach(Array(AllHelp.sections.enumerated()), id: \.element.id) { index, section in
                    if index > 0 { divider }
                    NavigationLink {
                        HelpSectionView(section: section, event: "section_\(section.id)_browse", close: close)
                    } label: {
                        row { HelpSectionLabel(section: section) }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppColors.card(for: colorScheme)))
    }

    private var divider: some View {
        Divider().padding(.leading, 58)
    }

    private func row<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        HStack {
            label()
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func link(_ title: LocalizedStringKey, systemImage: String, event: String,
                      action: @escaping () -> Void) -> some View {
        Button {
            AnalyticsEvents.logButtonClick(event, screen: HelpView.screen)
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .frame(width: 28)
                Text(title)
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One section's topics, each closed to its title until it's tapped.
private struct HelpSectionView: View {
    let section: HelpSection
    /// What opening it is logged as, which says which list it came from.
    let event: String
    /// Closes the sheet. The page's own dismiss would only go back.
    let close: () -> Void

    var body: some View {
        ThemedList {
            ForEach(section.topics) { topic in
                HelpTopicRow(topic: topic)
            }
        }
        .themedNavigationTitle(Text(verbatim: section.title))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") {
                    AnalyticsEvents.logButtonClick("help_section_done", screen: HelpView.screen)
                    close()
                }
            }
        }
        .onAppear {
            AnalyticsEvents.logButtonClick(event, screen: HelpView.screen)
        }
    }
}

/// A topic's title, and its explanation once opened. Search results start
/// open, so the match shows, with the section they're from above the title.
private struct HelpTopicRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let topic: HelpTopic
    var section: String?
    @State var isExpanded = false

    var body: some View {
        Button {
            AnalyticsEvents.logButtonClick(isExpanded ? "help_topic_close" : "help_topic_open", screen: HelpView.screen)
            withAnimation(.snappy(duration: 0.25)) { isExpanded.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let section {
                    Text(section)
                        .font(.theme(.caption).weight(.semibold))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(topic.title)
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .rotationEffect(.degrees(isExpanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                if isExpanded {
                    Text(topic.detail)
                        .font(.theme(.footnote))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
    }
}

extension View {
    /// The help sheet for `page`, opened from Settings.
    func helpSheet(for page: HelpPage, isPresented: Binding<Bool>) -> some View {
        modifier(HelpSheet(page: page, isPresented: isPresented))
    }
}

/// Help, and once it's closed after questions were asked of Help AI, the
/// question of how helpful the answers were, unless it was already asked.
private struct HelpSheet: ViewModifier {
    let page: HelpPage
    @Binding var isPresented: Bool
    @State private var aiExperience: AIExperience?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                if let metrics = HelpFeedback.shared.finish() {
                    aiExperience = .help(metrics)
                }
            }) {
                HelpView(page: page)
            }
            .sheet(isPresented: Binding(
                get: { aiExperience != nil },
                set: { if !$0 { aiExperience = nil } }
            )) {
                if let aiExperience {
                    AIFeedbackSheet(experience: aiExperience)
                }
            }
    }
}
