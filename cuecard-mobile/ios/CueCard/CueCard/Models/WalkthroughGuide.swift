import Foundation

// Add a spot and a step to introduce a feature on its screen. For a button
// or other fixed control, mark its view with walkthroughSpot(_:in:) as well.
enum WalkthroughSpot: String {
    case modeMenu, storageTip, collections, scripts, search, newScript
    case script, card, cardHandle, newCard
    case cueButton, anchorButton, cardButton, formatButtons
    case sampleText, suggestions, takes, timer, play, status, save
    case readingArea, readingGuide, playback, floatingWindow, restart, anchors
    case topCard, dots, voiceControl, readerTimer
    case options

    var isInTopBar: Bool {
        self == .modeMenu || self == .options || self == .save || self == .readerTimer
    }

    var isOnCueBar: Bool {
        self == .cueButton || self == .anchorButton || self == .cardButton || self == .formatButtons
    }

    var isContentArea: Bool {
        self == .script || self == .scripts || self == .readingArea || self == .card || self == .topCard
    }
}

struct WalkthroughCatalog: Equatable {
    let page: HelpPage
    let steps: [WalkthroughStep]

    func key(for step: WalkthroughStep) -> String {
        "\(page.rawValue)|\(step.spot.rawValue)|\(step.revision)"
    }
}

struct WalkthroughStep: Identifiable, Equatable {
    let spot: WalkthroughSpot
    let title: String
    let detail: String
    let settings: [SettingsItem]
    /// Increase this when a changed feature needs to be introduced again.
    let revision: Int

    var id: WalkthroughSpot { spot }

    init(_ spot: WalkthroughSpot, _ title: LocalizedStringResource, _ detail: LocalizedStringResource,
         settings: [SettingsItem] = [], revision: Int = 1) {
        self.spot = spot
        self.title = String(localized: title)
        self.detail = String(localized: detail)
        self.settings = settings
        self.revision = revision
    }
}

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
                            "Sort your library, import a text file, make a collection, or delete every script.")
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
                                         settings: [.deckTextSize, .theme]))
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
                                         settings: [.editorTextSize, .theme]))
        }

        steps.append(WalkthroughStep(.cueButton, "Add Cues",
                                     "These buttons sit above the keyboard while you write. Cue adds a reminder, ready for you to type.",
                                     settings: [.theme]))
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
                                  "Save your script, or save it as a new one. Older versions are here too, once there are some.")
        ]
        return steps
    }

    static func teleprompter(showsGuide: Bool, showsFloatingWindow: Bool, hasAnchors: Bool,
                             showsTimer: Bool) -> [WalkthroughStep] {
        var steps = [
            WalkthroughStep(.readingArea, "Your Script",
                            "Drag it to go back or skip ahead. Tap it to hide the buttons, or to bring them back.",
                            settings: [.scriptTextSize, .theme, .textVisibility, .textAlignment, .scriptMargins])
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
            recordingOptions(cameraSettings: [.cameraVisibility, .cameraSync, .resolution])
        ]
        if showsTimer {
            steps.append(WalkthroughStep(.readerTimer, "Timer",
                                         "Shows the time you have left, or how long you've been reading. Set it with the timer in the editor. To hide it, turn off Show Timer in the editor's Settings."))
        }
        return steps
    }

    static func cards(showsTimer: Bool) -> [WalkthroughStep] {
        var steps = [
            WalkthroughStep(.topCard, "Turn Cards", "Swipe left for the next card, and right to go back.",
                            settings: [.cardTextSize, .theme, .cardMargins, .lockScreen]),
            WalkthroughStep(.dots, "Where You Are", "Each dot is a card. The long one is the card you're on."),
            WalkthroughStep(.voiceControl, "Voice Control",
                            "Each card turns once you've read it aloud. Your voice never leaves this iPhone."),
            recordingOptions(cameraSettings: [.cameraVisibility, .resolution])
        ]
        if showsTimer {
            steps.append(WalkthroughStep(.readerTimer, "Timer",
                                         "Shows the time you have left, or how long you've been reading. Set it with the timer in the editor. To hide it, turn off Show Timer in the editor's Settings."))
        }
        return steps
    }

    private static func recordingOptions(cameraSettings: [SettingsItem]) -> WalkthroughStep {
        WalkthroughStep(.options, "Recording Options",
                        "Choose Record Video to open the camera behind your words, or Record Audio to record your voice while you read. Tap the red button at the bottom to start.",
                        settings: cameraSettings + [.audioQuality, .microphone])
    }
}

/// The settings referenced by tips on the feature screens.
enum SettingsItem {
    case storageFolder, theme
    // The teleprompter's editor, then the cards' one
    case editorTextSize, editorTimer
    case deckTextSize, deckTimer, newCards
    // The teleprompter
    case scrollSpeed, scriptTextSize, textVisibility, textAlignment, readingGuide, scriptMargins
    case floatingTextSize, floatingLayout, floatingRotation
    // Cards
    case cardTextSize, cardMargins, lockScreen
    case cameraSync, cameraVisibility, resolution
    case audioQuality, microphone

    /// The name its row shows.
    var title: LocalizedStringResource {
        switch self {
        case .storageFolder: "Storage Folder"
        case .theme: "Theme"
        case .editorTextSize, .deckTextSize, .scriptTextSize, .floatingTextSize, .cardTextSize: "Text Size"
        case .editorTimer, .deckTimer: "Show Timer"
        case .newCards: "Start a New Card"
        case .scrollSpeed: "Scroll Speed"
        case .textVisibility: "Text Visibility"
        case .textAlignment: "Text Alignment"
        case .readingGuide: "Reading Guide Line"
        case .scriptMargins, .cardMargins: "Margins"
        case .floatingLayout: "Layout"
        case .floatingRotation: "Rotation"
        case .lockScreen: "Show on Lock Screen"
        case .cameraSync: "Sync with Teleprompter"
        case .cameraVisibility: "Camera Visibility"
        case .resolution: "Resolution"
        case .audioQuality: "Quality"
        case .microphone: "Microphone"
        }
    }
}
