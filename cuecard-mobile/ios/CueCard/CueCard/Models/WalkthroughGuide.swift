import Foundation

// What every screen's walkthrough says. Adding a feature to the app:
//
// 1. Give it a case in `WalkthroughSpot`, or in `SettingsItem` if it's a setting.
// 2. Mark its view with `walkthroughSpot(_:in:)`, or its row with `settingRow(_:)`.
// 3. Say what it does below, in its screen's steps or in `SettingsItem.detail`.
// 4. List it in `NewFeatures` with the version it ships in. The ? on its
//    screen then hops until it's opened, and shows it first, tagged New.

// MARK: - New Features

/// The version each feature arrived in. One is new to whoever had CueCard
/// before that version, until they've seen it. Old entries can be removed:
/// the feature stays in the walkthrough, only its tag goes.
enum NewFeatures {
    static let versions: [WalkthroughSpot: String] = [
        .microphone: "1.19.0",
        .setting(.audioQuality): "1.19.0",
        .setting(.microphone): "1.19.0",
        .setting(.textVisibility): "1.19.0",
        .setting(.saveDepth): "1.19.0",

        .cardHandle: "1.19.1",
        .cardButton: "1.19.1",
        .setting(.newCards): "1.19.1",
        .setting(.scriptMargins): "1.19.1",
        .setting(.cardMargins): "1.19.1",

        .setting(.help): "1.20.0"
    ]
}

// MARK: - Spots

/// Something on a screen the walkthrough can light up.
enum WalkthroughSpot: Hashable {
    // The library
    case modeMenu, storageTip, collections, scripts, search, newScript
    // The editor
    case script, card, cardHandle, newCard
    case cueButton, anchorButton, cardButton, formatButtons
    case sampleText, suggestions, takes, timer, play, status, save
    // The teleprompter and cards
    case readingArea, readingGuide, playback, floatingWindow, restart, anchors
    case topCard, dots, voiceControl, microphone, camera, readerTimer
    // On more than one
    case options, settings, walkthrough
    /// A row in Settings.
    case setting(SettingsItem)

    /// Names it in analytics and in what's been seen, the same in every language.
    var name: String {
        if case .setting(let item) = self { return "setting_\(item.rawValue)" }
        return String(describing: self)
    }

    /// The buttons above the keyboard, there only while writing.
    var isOnCueBar: Bool {
        switch self {
        case .cueButton, .anchorButton, .cardButton, .formatButtons: true
        default: false
        }
    }
}

/// One thing the walkthrough explains, with the settings that change it.
struct WalkthroughStep: Identifiable, Equatable {
    let spot: WalkthroughSpot
    let title: String
    let detail: String
    /// Offered as a way to Settings, open at these.
    var settings: [SettingsItem] = []
    /// Offers all of Help instead.
    var opensHelp = false

    var id: WalkthroughSpot { spot }
    /// What it's about, and the settings it leads to.
    var features: [WalkthroughSpot] { [spot] + settings.map(WalkthroughSpot.setting) }

    init(_ spot: WalkthroughSpot, _ title: LocalizedStringResource, _ detail: LocalizedStringResource,
         settings: [SettingsItem] = [], opensHelp: Bool = false) {
        self.spot = spot
        self.title = String(localized: title)
        self.detail = String(localized: detail)
        self.settings = settings
        self.opensHelp = opensHelp
    }
}

// MARK: - Screens

/// Each screen's steps, in the order they're walked through. A screen says
/// what it's showing now, and what it isn't is left out.
enum WalkthroughGuide {
    static func library(showsStorageTip: Bool, hasCollections: Bool, hasScripts: Bool) -> [WalkthroughStep] {
        var steps = [
            WalkthroughStep(.modeMenu, "Teleprompter or Cards",
                            "Choose which ones your library shows. Teleprompter scrolls your whole script. Cards shows it one card at a time.")
        ]
        if showsStorageTip {
            steps.append(WalkthroughStep(.storageTip, "Keep Your Scripts Safe",
                                         "If CueCard is deleted, your scripts go with it. Choose a folder to keep each one as a file too.",
                                         settings: [.storageFolder]))
        }
        if hasCollections {
            steps.append(WalkthroughStep(.collections, "Collections",
                                         "Tap one to see only its scripts, or + to make another. Touch and hold one to rename or delete it."))
        }
        if hasScripts {
            steps.append(WalkthroughStep(.scripts, "Your Scripts",
                                         "Tap one to write or read it. Swipe it, or touch and hold it, to rename, duplicate or delete it, or to add it to a collection."))
        }
        steps += [
            WalkthroughStep(.search, "Find a Script", "Finds scripts by their title, or by any words in them."),
            WalkthroughStep(.newScript, "Start Writing",
                            "Tap + to start a new script, or a new deck if Cards is chosen at the top."),
            WalkthroughStep(.options, "More Options",
                            "Sort your library, import a text file, make a collection, or delete every script."),
            WalkthroughStep(.settings, "Settings",
                            "These are for the whole app. The editor, the teleprompter and cards each have a gear with settings of their own.",
                            settings: [.storageFolder, .theme, .language]),
            walkthrough
        ]
        return steps
    }

    /// What the editor is showing besides what's always there.
    struct Editor {
        var mode: ScriptMode
        var hasText = false
        var hasCardHandle = false
        var showsSuggestions = false
        var hasTakes = false
        var showsTimer = false
        var isUnsaved = false
    }

    static func editor(_ editor: Editor) -> [WalkthroughStep] {
        let isCards = editor.mode == .cards
        var steps: [WalkthroughStep] = []

        if isCards {
            steps.append(WalkthroughStep(.card, "Write Your Cards",
                                         "Each box is one card. Keep one thought on each, so it's easy to read at a glance.",
                                         settings: [.deckTextSize, .deckCueColor]))
            if editor.hasCardHandle {
                steps.append(WalkthroughStep(.cardHandle, "Reorder Cards",
                                             "Drag this handle to move a card. To put it back, tap ••• and then Undo Move."))
            }
            steps.append(WalkthroughStep(.newCard, "Create New Card",
                                         "Adds a card after the last one. A new line can start one as you type, too.",
                                         settings: [.newCards]))
        } else {
            steps.append(WalkthroughStep(.script, "Write Your Script",
                                         "Tap to write, or paste your words in. Anything in brackets, like [pause], is a cue: a reminder in color that you don't read out.",
                                         settings: [.editorTextSize, .editorCueColor]))
        }

        steps.append(WalkthroughStep(.cueButton, "Add Cues",
                                     "These buttons sit above the keyboard while you write. Cue adds a reminder, ready for you to type.",
                                     settings: [isCards ? .deckCueColor : .editorCueColor]))
        if isCards {
            steps.append(WalkthroughStep(.cardButton, "Split a Card",
                                         "Starts a new card where you're writing. What's after the cursor moves to it.",
                                         settings: [.newCards]))
        } else {
            steps.append(WalkthroughStep(.anchorButton, "Add Anchors",
                                         "An anchor marks a spot in your script. While you read, the buttons at the sides jump from one to the next."))
        }
        steps.append(WalkthroughStep(.formatButtons, "Format and Add Images",
                                     "Make the words you've selected bold or italic, or add a photo."))

        if editor.showsSuggestions {
            steps.append(WalkthroughStep(.suggestions, "Suggestions AI",
                                         "Apple Intelligence suggests fixes, cues and line breaks right in your words. Tap one to accept or reject it."))
        }
        if editor.hasTakes {
            steps.append(WalkthroughStep(.takes, "Takes",
                                         "Every video and audio you record with this script is kept here, to play again, tag and share."))
        }
        if editor.hasText {
            // Margins aren't offered here: they're only set over the reader.
            if editor.showsTimer {
                steps.append(isCards
                    ? WalkthroughStep(.timer, "Timer",
                                      "Set how long you have and when it warns you. With no time set, it counts up.",
                                      settings: [.deckTimer])
                    : WalkthroughStep(.timer, "Timer",
                                      "Set how long you have, when it warns you, and a countdown before the script starts.",
                                      settings: [.editorTimer]))
            }
            steps.append(isCards
                ? WalkthroughStep(.play, "Start Reading",
                                  "Opens your cards, one at a time. Swipe to turn them, or let your voice do it.",
                                  settings: [.cardTextSize, .lockScreen])
                : WalkthroughStep(.play, "Start Reading",
                                  "Opens the teleprompter, where your script scrolls as you read. You can record yourself there, or float your script over other apps.",
                                  settings: [.scrollSpeed, .scriptTextSize]))
        } else {
            steps.append(WalkthroughStep(.sampleText, "Add Sample Text",
                                         "Puts in an example to try. Once there are words here, the buttons to time and read them take its place."))
        }

        steps.append(WalkthroughStep(.status, "Title and Versions",
                                     "Shows whether your changes are saved. Once they are, tap the title to rename it, or the version to go back to an older one."))
        if editor.isUnsaved {
            steps.append(WalkthroughStep(.save, "Save",
                                         "Shows up when there are changes to keep. Every save is a version you can go back to."))
        }
        steps += [
            isCards
                ? WalkthroughStep(.options, "More Options",
                                  "Save your deck, or save it as a new one. Select Cards lets you pick several to remove together.")
                : WalkthroughStep(.options, "More Options",
                                  "Save your script, or save it as a new one. Older versions are here too, once there are some."),
            WalkthroughStep(.settings, "Settings",
                            "Set how this editor looks. Show All Settings has the ones from every other screen too.",
                            settings: isCards ? [.deckTextSize, .deckCueColor, .deckTimer]
                                : [.editorTextSize, .editorCueColor, .editorTimer]),
            walkthrough
        ]
        return steps
    }

    static func teleprompter(showsGuide: Bool, showsFloatingWindow: Bool, hasAnchors: Bool,
                             showsTimer: Bool) -> [WalkthroughStep] {
        var steps = [
            WalkthroughStep(.readingArea, "Your Script",
                            "Drag it to go back or skip ahead. Tap it to hide the buttons, or to bring them back.",
                            settings: [.scriptTextSize, .textVisibility, .textAlignment, .scriptMargins])
        ]
        if showsGuide {
            steps.append(WalkthroughStep(.readingGuide, "Reading Guide",
                                         "Read at this line. Drag its pointer up or down to where it suits your eyes.",
                                         settings: [.readingGuide]))
        }
        steps.append(WalkthroughStep(.playback, "Play and Pause",
                                     "Starts the script scrolling. The buttons fade while you read, and a tap brings them back.",
                                     settings: [.scrollSpeed]))
        if showsFloatingWindow {
            steps.append(WalkthroughStep(.floatingWindow, "Use Over Other Apps",
                                         "Floats your script over other apps, for a video call or to record somewhere else.",
                                         settings: [.floatingTextSize, .floatingLayout, .floatingRotation]))
        }
        steps.append(WalkthroughStep(.restart, "Start Over", "Goes back to the start of the script, with the timer reset."))
        if hasAnchors {
            steps.append(WalkthroughStep(.anchors, "Jump Between Anchors",
                                         "The buttons at either side go to the next anchor in your script, or back to the one before."))
        }
        steps += [
            WalkthroughStep(.voiceControl, "Voice Control",
                            "The script follows your voice, so it keeps your pace and waits when you stop. Your voice never leaves this iPhone."),
            microphone,
            WalkthroughStep(.camera, "Record a Video",
                            "Shows the camera behind your words, so you can read and look at the lens as you record.",
                            settings: [.cameraVisibility, .cameraSync, .resolution])
        ]
        if showsTimer {
            steps.append(WalkthroughStep(.readerTimer, "Timer",
                                         "Shows the time you have left, or how long you've been reading. Set it with the timer in the editor.",
                                         settings: [.editorTimer]))
        }
        steps += [
            WalkthroughStep(.settings, "Settings",
                            "Set how your script scrolls and looks. You see each change right away.",
                            settings: [.scrollSpeed, .scriptTextSize, .flipHorizontally]),
            walkthrough
        ]
        return steps
    }

    static func cards(showsTimer: Bool) -> [WalkthroughStep] {
        var steps = [
            WalkthroughStep(.topCard, "Turn Cards", "Swipe left for the next card, and right to go back.",
                            settings: [.cardTextSize, .cardMargins, .lockScreen]),
            WalkthroughStep(.dots, "Where You Are", "Each dot is a card. The long one is the card you're on."),
            WalkthroughStep(.voiceControl, "Voice Control",
                            "Each card turns once you've read it aloud. Your voice never leaves this iPhone."),
            microphone,
            WalkthroughStep(.camera, "Record a Video",
                            "Shows the camera behind your words, so you can read and look at the lens as you record.",
                            settings: [.cameraVisibility, .resolution])
        ]
        if showsTimer {
            steps.append(WalkthroughStep(.readerTimer, "Timer",
                                         "Shows the time you have left, or how long you've been reading. Set it with the timer in the editor.",
                                         settings: [.deckTimer]))
        }
        steps += [
            WalkthroughStep(.settings, "Settings",
                            "Set how your cards look. You see each change right away.",
                            settings: [.cardTextSize, .cardMargins, .lockScreen]),
            walkthrough
        ]
        return steps
    }

    /// A step for each setting Settings is showing.
    static func settings(_ items: [SettingsItem]) -> [WalkthroughStep] {
        items.map { WalkthroughStep(.setting($0), $0.title, $0.detail, opensHelp: $0 == .help) }
    }

    private static var microphone: WalkthroughStep {
        WalkthroughStep(.microphone, "Record Audio Only", "Records your voice while you read, without video.",
                        settings: [.audioQuality, .microphone])
    }

    /// The last step on every screen: where to find all this again.
    private static var walkthrough: WalkthroughStep {
        WalkthroughStep(.walkthrough, "Every Screen Has This",
                        "Tap ? on any screen to see what's on it. It hops when there's something new. All of Help is in Settings.",
                        opensHelp: true)
    }
}

// MARK: - Settings

/// Every setting the walkthrough explains, or sends people to.
enum SettingsItem: String, CaseIterable {
    case storageFolder, theme, language
    // The teleprompter's editor, then the cards' one
    case editorTextSize, editorCueColor, editorTimer
    case deckTextSize, deckCueColor, deckTimer, newCards
    // The teleprompter
    case scrollSpeed, scriptTextSize, textVisibility, textAlignment, readingGuide, scriptMargins
    case flipHorizontally, flipVertically
    case floatingTextSize, floatingLayout, floatingRotation
    // Cards
    case cardTextSize, cardMargins, lockScreen
    case cameraSync, cameraVisibility, cinematicMode, centerStage, depth, saveDepth, resolution, frameRate
    case autoFrameRate, dynamicRange, codec, stabilization, mirrorFrontCamera
    case audioQuality, microphone
    // On more than one page
    case watchTextSize, watchInstall, help, showAll

    /// The name its row shows.
    var title: LocalizedStringResource {
        switch self {
        case .storageFolder: "Storage Folder"
        case .theme: "Theme"
        case .language: "Language"
        case .editorTextSize, .deckTextSize, .scriptTextSize, .floatingTextSize, .cardTextSize: "Text Size"
        case .editorCueColor, .deckCueColor: "Cue Color"
        case .editorTimer, .deckTimer: "Show Timer"
        case .newCards: "Start a New Card"
        case .scrollSpeed: "Scroll Speed"
        case .textVisibility: "Text Visibility"
        case .textAlignment: "Text Alignment"
        case .readingGuide: "Reading Guide Line"
        case .scriptMargins, .cardMargins: "Margins"
        case .flipHorizontally: "Flip Horizontally"
        case .flipVertically: "Flip Vertically"
        case .floatingLayout: "Layout"
        case .floatingRotation: "Rotation"
        case .lockScreen: "Show on Lock Screen"
        case .cameraSync: "Sync with Teleprompter"
        case .cameraVisibility: "Camera Visibility"
        case .cinematicMode: "Cinematic Mode"
        case .centerStage: "Center Stage"
        case .depth: "Depth"
        case .saveDepth: "Save Depth"
        case .resolution: "Resolution"
        case .frameRate: "Frame Rate"
        case .autoFrameRate: "Auto FPS"
        case .dynamicRange: "Dynamic Range"
        case .codec: "Codec"
        case .stabilization: "Stabilization"
        case .mirrorFrontCamera: "Mirror Front Camera"
        case .audioQuality: "Quality"
        case .microphone: "Microphone"
        case .watchTextSize: "Card Text Size"
        case .watchInstall: "Install on Apple Watch"
        case .help: "Help"
        case .showAll: "Show All Settings"
        }
    }

    /// When to change it and what it does, beyond the line on its row.
    var detail: LocalizedStringResource {
        switch self {
        case .storageFolder: "Pick a folder and each script is kept there as a text file too, so your scripts are safe even if CueCard is removed."
        case .theme: "Makes CueCard light or dark, or lets it change along with your iPhone."
        case .language: "Opens the Settings app, where you can pick CueCard's language. It's offered once your iPhone has a second language."
        case .editorTextSize: "Makes the words bigger or smaller while you write. The teleprompter has a text size of its own."
        case .deckTextSize: "Makes the words bigger or smaller while you write. Cards have a text size of their own for reading."
        case .editorCueColor, .deckCueColor: "Cues like [pause] show in this color, here and while you read."
        case .editorTimer, .deckTimer: "Turn it off to hide the timer while you read, and its button in the editor."
        case .newCards: "Let a new line or a blank line start a new card as you type or paste. It's a quick way to turn a script into cards."
        case .scrollSpeed: "How many lines go by each minute. Start slow, then raise it until it matches how you speak."
        case .scriptTextSize: "Bigger words are easier to read from farther away. Smaller ones fit more of the script on screen."
        case .textVisibility: "Lower it to make the words fainter. It's handy with the camera on, to see more of yourself."
        case .textAlignment: "Lines your script up on the left, in the center or on the right."
        case .readingGuide: "Shows a line to read at, so you don't lose your place. Drag its pointer to move it."
        case .scriptMargins: "Drag the edges to set how much of the screen your script uses. Keep it near the camera and your eyes stay close to the lens."
        case .flipHorizontally: "Mirrors the words, for a teleprompter that reflects them in glass."
        case .flipVertically: "Turns the words upside down, for a teleprompter that holds your iPhone the other way up."
        case .floatingTextSize: "Sets the size of the words in the window that floats over other apps."
        case .floatingLayout: "Makes the floating window wide or square. A square one shows more lines."
        case .floatingRotation: "Auto turns the words with your iPhone. Choose Portrait or Landscape to keep them one way."
        case .cardTextSize: "Bigger words are easier to read at a glance. A card with too many to fit scrolls."
        case .cardMargins: "Drag the edges to make your cards smaller and keep them near the camera."
        case .lockScreen: "Turn your cards from the Lock Screen. Anyone who can see your iPhone can read them there."
        case .cameraSync: "Play also starts recording, and Pause pauses it. The camera's buttons do the same for your script."
        case .cameraVisibility: "Lower it to dim the camera behind your words. It changes only what you see, not the video."
        case .cinematicMode: "Keeps you sharp and blurs what's behind you, as in the Camera app. It needs good light."
        case .centerStage: "Follows you as you move, so you can walk around and stay in the picture."
        case .depth: "Sets how much the background blurs. A lower number blurs it more."
        case .saveDepth: "Records depth with the video, so you can still blur the background afterward when you edit it."
        case .resolution: "4K is the sharpest and takes the most space."
        case .frameRate: "30 fps suits most videos. 24 fps looks like film, and 60 fps is smoother when there's a lot of movement."
        case .autoFrameRate: "Lets the camera drop to 24 fps when it's dark, for a brighter picture."
        case .dynamicRange: "HDR keeps more detail in bright places. Log looks flat until you color grade it."
        case .codec: "HEVC makes the smallest files. H.264 plays almost anywhere, and ProRes is for editing."
        case .stabilization: "Smooths out shaky hands. With your iPhone on a tripod, you don't need it."
        case .mirrorFrontCamera: "Saves the video flipped, the way you see yourself while you record."
        case .audioQuality: "Standard makes small files. High sounds better, and Lossless keeps every detail in much bigger files."
        case .microphone: "Choose which microphone records you. Automatic uses the one you connected last."
        case .watchTextSize: "Open a deck on your iPhone and its cards show on your Apple Watch too. This sets how big they are."
        case .watchInstall: "Read cards on your wrist, and play or pause the teleprompter from there."
        case .help: "Look up how anything works, report a bug or ask for a feature. What's New is in there too."
        case .showAll: "Adds the settings of every other screen below, so you can change them from here."
        }
    }
}
