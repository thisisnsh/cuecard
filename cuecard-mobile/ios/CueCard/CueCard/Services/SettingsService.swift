import FirebaseAnalytics
import Foundation
import SwiftUI
import UIKit

/// Which side of the theme the app shows: light, dark, or whichever the iPhone is.
enum ThemePreference: String, Codable, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// The name Settings shows. The raw value is what's saved, so it stays English.
    var displayName: String {
        switch self {
        case .system: return String(localized: "System")
        case .light: return String(localized: "Light")
        case .dark: return String(localized: "Dark")
        }
    }
}

/// How the teleprompter sets its lines across the screen.
enum TeleprompterTextAlignment: String, Codable, CaseIterable {
    case left
    case center
    case right

    /// The name Settings shows. The raw value is what's saved, so it stays English.
    var displayName: String {
        switch self {
        case .left: return String(localized: "Left")
        case .center: return String(localized: "Center")
        case .right: return String(localized: "Right")
        }
    }

    /// Left follows the script's language, as the teleprompter always has.
    var textAlignment: NSTextAlignment {
        switch self {
        case .left: return .natural
        case .center: return .center
        case .right: return .right
        }
    }
}

/// The Small / Medium / Large text sizes settings used to be saved as. Only
/// read, to carry an older choice over to the point size it stood for.
private enum LegacyFontSizePreset: String, Codable {
    case small = "Small"
    case medium = "Medium"
    case large = "Large"

    var fontSize: Int {
        switch self {
        case .small: return 20
        case .medium: return 28
        case .large: return 40
        }
    }

    var pipFontSize: Int {
        switch self {
        case .small: return 12
        case .medium: return 16
        case .large: return 22
        }
    }
}

/// Overlay dimension ratio presets
enum OverlayAspectRatio: String, Codable, CaseIterable {
    case ratio16x9 = "16:9"
    case ratio4x3 = "4:3"
    case ratio1x1 = "1:1"

    var ratio: CGFloat {
        switch self {
        case .ratio16x9:
            return 16.0 / 9.0
        case .ratio4x3:
            return 4.0 / 3.0
        case .ratio1x1:
            return 1.0
        }
    }

    /// The name Settings shows for this layout. The raw value is what's saved,
    /// so it stays the bare ratio.
    var displayName: String {
        switch self {
        case .ratio16x9: return String(localized: "Rectangle 16:9")
        case .ratio4x3: return String(localized: "Rectangle 4:3")
        case .ratio1x1: return String(localized: "Square 1:1")
        }
    }
}

/// How the floating window's page turns with the phone. Another app can be
/// laid out upright while the phone is held sideways, and no app is told how
/// another is laid out, so Auto guesses and the other two say.
enum FloatingWindowRotation: String, Codable, CaseIterable {
    /// Turns the page to how the phone is held.
    case auto
    /// Never turns the page: it reads upright on the screen it's over, as
    /// with an app that turns with the phone.
    case portrait
    /// Always turns the page to read with the phone sideways.
    case landscape

    /// The name Settings shows. The raw value is what's saved, so it stays English.
    var displayName: String {
        switch self {
        case .auto: return String(localized: "Auto")
        case .portrait: return String(localized: "Portrait")
        case .landscape: return String(localized: "Landscape")
        }
    }
}

/// One of the named sizes a text size setting offers in its menu.
struct SettingPreset {
    let label: String
    let value: Int
}

/// How much bigger text needs to be on this device to look the size it does
/// on a phone. Sizes are designed on a 393-point-wide iPhone, and every other
/// screen is measured by its short side, so turning the device doesn't change them.
enum ScreenTextScale {
    private static let referenceWidth: Double = 393

    /// Grows with the screen, so a line holds about as many words on an iPad as
    /// on a phone. What the teleprompter needs, since it's read from a distance.
    static let teleprompter: Double = {
        let bounds = UIScreen.main.bounds
        return Double(min(bounds.width, bounds.height)) / referenceWidth
    }()

    /// Grows half as fast: the editor is read up close, where a phone's size
    /// times two is more than anyone writes in.
    static let editor: Double = 1 + (teleprompter - 1) / 2

    static func scaled(_ size: Int, by scale: Double) -> Int {
        Int((Double(size) * scale).rounded())
    }

    static func scaled(_ range: ClosedRange<Int>, by scale: Double) -> ClosedRange<Int> {
        scaled(range.lowerBound, by: scale)...scaled(range.upperBound, by: scale)
    }

    static func scaled(_ presets: [SettingPreset], by scale: Double) -> [SettingPreset] {
        presets.map { SettingPreset(label: $0.label, value: scaled($0.value, by: scale)) }
    }
}

/// Cards mode's own values for everything it has in common with the
/// teleprompter, so setting one up never changes the other.
struct CardsSettings: Codable, Equatable {
    /// Text size in the cards editor, in points.
    var editorFontSize: Int
    /// Text size on a card being read, in points.
    var fontSize: Int
    var timerMinutes: Int
    var timerSeconds: Int
    /// When the cards timer changes color.
    var timerStyle: TimerStyle
    /// The timer shows while a deck is read, and its button in the editor.
    var showsTimer: Bool
    /// A deck being read is on the Lock Screen too, as a Live Activity. It
    /// keeps cards short enough to read there. Off unless turned on, since
    /// anyone who can see the phone can read the card there.
    var showOnLockScreen: Bool
    /// What starts a new card, as one is typed or pasted. Nothing does unless
    /// it's chosen: a card can hold lines and paragraphs of its own.
    var split: CardSplit
    /// How far a card being read sits in from each side of the screen, in points.
    var margin: Double
    /// How far it sits down from the top, and up from the bottom, of the room
    /// there is for it, as shares of that room's height.
    var topMargin: Double
    var bottomMargin: Double

    /// The margins a card is held to. The least is the room it always had.
    static let marginRange = 20.0...400.0

    var timerDurationSeconds: Int {
        timerMinutes * 60 + timerSeconds
    }

    /// Characters a card holds before the editor marks the rest as too long.
    var characterLimit: Int {
        CueCards.characterLimit(onLockScreen: showOnLockScreen)
    }

    init(editorFontSize: Int, fontSize: Int,
         timerMinutes: Int, timerSeconds: Int, timerStyle: TimerStyle = .default,
         showsTimer: Bool = true, showOnLockScreen: Bool = false, split: CardSplit = .manual,
         margin: Double = CardsSettings.marginRange.lowerBound, topMargin: Double = 0, bottomMargin: Double = 0) {
        self.editorFontSize = editorFontSize
        self.fontSize = fontSize
        self.timerMinutes = timerMinutes
        self.timerSeconds = timerSeconds
        self.timerStyle = timerStyle
        self.showsTimer = showsTimer
        self.showOnLockScreen = showOnLockScreen
        self.split = split
        self.margin = margin
        self.topMargin = topMargin
        self.bottomMargin = bottomMargin
    }

    private enum CodingKeys: String, CodingKey {
        case editorFontSize, fontSize, timerMinutes, timerSeconds, timerStyle, showsTimer, showOnLockScreen
        case split, margin, topMargin, bottomMargin
        /// What `split` was while blank lines were the only choice.
        case splitsParagraphs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        editorFontSize = try container.decode(Int.self, forKey: .editorFontSize)
        fontSize = try container.decode(Int.self, forKey: .fontSize)
        timerMinutes = try container.decode(Int.self, forKey: .timerMinutes)
        timerSeconds = try container.decode(Int.self, forKey: .timerSeconds)
        timerStyle = try container.decodeIfPresent(TimerStyle.self, forKey: .timerStyle) ?? .default
        showsTimer = try container.decodeIfPresent(Bool.self, forKey: .showsTimer) ?? true
        showOnLockScreen = try container.decodeIfPresent(Bool.self, forKey: .showOnLockScreen) ?? false
        if let split = try container.decodeIfPresent(String.self, forKey: .split) {
            self.split = CardSplit(rawValue: split) ?? .manual
        } else {
            split = try container.decodeIfPresent(Bool.self, forKey: .splitsParagraphs) == true ? .blankLine : .manual
        }
        margin = min(max(try container.decodeIfPresent(Double.self, forKey: .margin)
            ?? Self.marginRange.lowerBound, Self.marginRange.lowerBound), Self.marginRange.upperBound)
        topMargin = min(max(try container.decodeIfPresent(Double.self, forKey: .topMargin) ?? 0, 0), 1)
        bottomMargin = min(max(try container.decodeIfPresent(Double.self, forKey: .bottomMargin) ?? 0, 0), 1)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(editorFontSize, forKey: .editorFontSize)
        try container.encode(fontSize, forKey: .fontSize)
        try container.encode(timerMinutes, forKey: .timerMinutes)
        try container.encode(timerSeconds, forKey: .timerSeconds)
        try container.encode(timerStyle, forKey: .timerStyle)
        try container.encode(showsTimer, forKey: .showsTimer)
        try container.encode(showOnLockScreen, forKey: .showOnLockScreen)
        try container.encode(split, forKey: .split)
        try container.encode(margin, forKey: .margin)
        try container.encode(topMargin, forKey: .topMargin)
        try container.encode(bottomMargin, forKey: .bottomMargin)
    }
}

/// Settings for the teleprompter
struct TeleprompterSettings: Codable, Equatable {
    /// Text size in the script editor, in points.
    var editorFontSize: Int
    /// Text size in the in-app prompter, in points.
    var fontSize: Int
    /// Text size in the floating prompter, in points of its 320-point-wide page.
    var pipFontSize: Int
    var overlayAspectRatio: OverlayAspectRatio
    /// How the floating window's page turns with the phone.
    var pipRotation: FloatingWindowRotation
    var scrollSpeed: Double
    /// Scroll speed, in lines of the script as the teleprompter renders them.
    var linesPerMinute: Int
    var timerMinutes: Int
    var timerSeconds: Int
    /// When the teleprompter's timer changes color.
    var timerStyle: TimerStyle
    /// The timer shows in the teleprompter and floating window, and its
    /// button in the editor.
    var showsTimer: Bool
    /// Whether the theme's light or dark colors show.
    var themePreference: ThemePreference
    /// The theme in use, by ID. One that's gone is Classic.
    var themeID: String
    /// The themes the user made, in the order they were made.
    var customThemes: [AppTheme]
    var countdownSeconds: Int
    /// What the editor writes and the Play button opens. Chosen on the home
    /// screen, like the timer.
    var scriptMode: ScriptMode
    /// How the watch app shows cards.
    var watch: WatchSettings
    /// Cards mode's own text sizes and timer.
    var cards: CardsSettings
    /// Play and pause on the teleprompter start and pause the camera's
    /// recording, and the camera's buttons play and pause the teleprompter.
    var syncsCamera: Bool
    /// How strongly the camera's picture shows behind the script, from 0
    /// (not at all: the plain background) to 1 (the picture as it is).
    var cameraVisibility: Double
    /// The teleprompter and floating window draw the text flipped left to
    /// right, for reading off a teleprompter's glass.
    var mirrorsText: Bool
    /// The teleprompter and floating window draw the text upside down, for a
    /// glass that reflects a screen lying the other way up.
    var flipsTextVertically: Bool
    /// The teleprompter draws a pointer on the reading line, which the reader
    /// drags up or down to read wherever suits their eyes.
    var showsReadingGuide: Bool
    /// Where the reading line sits, as a fraction of the teleprompter's height.
    var readingGuidePosition: Double
    /// How far the script sits in from each side of the teleprompter, in
    /// points. The same on both sides, so the lines stay centred on the
    /// screen and on a teleprompter's glass.
    var scriptMargin: Double
    /// How far the script stops short of the top and the bottom of the
    /// teleprompter, as shares of its height. The floating window, too small
    /// for them, has none.
    var scriptTopMargin: Double
    var scriptBottomMargin: Double
    /// How the teleprompter and floating window set the script's lines.
    var textAlignment: TeleprompterTextAlignment
    /// How strongly the teleprompter's script shows, from 0.1 (faint) to 1
    /// (solid). Never less, so the script can't disappear.
    var textVisibility: Double

    static let `default` = TeleprompterSettings(
        editorFontSize: ScreenTextScale.scaled(16, by: ScreenTextScale.editor),
        fontSize: ScreenTextScale.scaled(28, by: ScreenTextScale.teleprompter),
        pipFontSize: 16,
        overlayAspectRatio: .ratio16x9,
        pipRotation: .auto,
        scrollSpeed: 1.0,
        linesPerMinute: 34,
        timerMinutes: 1,
        timerSeconds: 0,
        timerStyle: .default,
        showsTimer: true,
        themePreference: .system,
        themeID: AppTheme.classic.id,
        customThemes: [],
        countdownSeconds: 5,
        scriptMode: .teleprompter,
        watch: .default,
        cards: CardsSettings(
            editorFontSize: ScreenTextScale.scaled(16, by: ScreenTextScale.editor),
            fontSize: ScreenTextScale.scaled(28, by: ScreenTextScale.teleprompter),
            timerMinutes: 1,
            timerSeconds: 0
        ),
        syncsCamera: true,
        cameraVisibility: 1,
        mirrorsText: false,
        flipsTextVertically: false,
        showsReadingGuide: true,
        // As high as the guide goes — the teleprompter holds it just below the
        // top fade — so the most of the script is in view under it.
        readingGuidePosition: 0,
        scriptMargin: TeleprompterSettings.scriptMarginRange.lowerBound,
        scriptTopMargin: 0,
        scriptBottomMargin: 0,
        textAlignment: .left,
        textVisibility: 1
    )

    /// How strongly the script can be set to show.
    static let textVisibilityRange = 0.1...1.0

    /// The margins a dragged margin is held to. The teleprompter also keeps
    /// the script at least 40% of the screen wide, whatever this allows.
    static let scriptMarginRange = 24.0...400.0

    /// Scroll speed range (multiplier)
    static let scrollSpeedRange = 0.5...3.0

    /// The speeds a typed lines-a-minute figure is held to.
    static let lpmRange = 1...300

    /// The countdowns a typed start delay is held to.
    static let countdownRange = 0...60

    /// The editor's text sizes, in points, a typed size is held to. Sized for
    /// this screen, like its presets.
    static let editorFontSizeRange = ScreenTextScale.scaled(12...40, by: ScreenTextScale.editor)

    /// The in-app text sizes, in points, a typed size is held to. Sized for
    /// this screen, like its presets.
    static let fontSizeRange = ScreenTextScale.scaled(16...72, by: ScreenTextScale.teleprompter)

    /// The floating prompter's text sizes, in points, a typed size is held to.
    /// Its page is 320 points wide on every device, so these aren't scaled.
    static let pipFontSizeRange = 10...32

    /// The editor's text sizes offered as presets, around the 16 pt it has
    /// always been set in on a phone, and scaled up for bigger screens.
    static let editorFontSizePresets = ScreenTextScale.scaled([
        SettingPreset(label: "XS", value: 12),
        SettingPreset(label: "S", value: 14),
        SettingPreset(label: "M", value: 16),
        SettingPreset(label: "L", value: 20),
        SettingPreset(label: "XL", value: 24),
    ], by: ScreenTextScale.editor)

    /// The in-app text sizes offered as presets, as a phone sees them and scaled
    /// to this screen. Past 40 pt a phone line holds fewer than three words, so
    /// the larger sizes are left to the exact size field.
    static let fontSizePresets = ScreenTextScale.scaled([
        SettingPreset(label: "XS", value: 20),
        SettingPreset(label: "S", value: 24),
        SettingPreset(label: "M", value: 28),
        SettingPreset(label: "L", value: 34),
        SettingPreset(label: "XL", value: 40),
    ], by: ScreenTextScale.teleprompter)

    /// The floating prompter's text sizes offered as presets, spaced like the
    /// in-app ones around its own default. Not scaled: see `pipFontSizeRange`.
    static let pipFontSizePresets = [
        SettingPreset(label: "XS", value: 12),
        SettingPreset(label: "S", value: 14),
        SettingPreset(label: "M", value: 16),
        SettingPreset(label: "L", value: 19),
        SettingPreset(label: "XL", value: 22),
    ]

    /// Get timer duration in seconds
    var timerDurationSeconds: Int {
        timerMinutes * 60 + timerSeconds
    }

    // MARK: Themes

    /// The theme in use.
    var theme: AppTheme {
        (customThemes + AppTheme.builtIns).first { $0.id == themeID } ?? .classic
    }

    /// Keep a theme the user made, or the changes to it, and use it.
    mutating func keep(_ theme: AppTheme) {
        if let index = customThemes.firstIndex(where: { $0.id == theme.id }) {
            customThemes[index] = theme
        } else {
            customThemes.append(theme)
        }
        themeID = theme.id
    }

    mutating func removeTheme(id: AppTheme.ID) {
        customThemes.removeAll { $0.id == id }
        if themeID == id { themeID = AppTheme.classic.id }
    }

    // MARK: Mode's own values

    /// The editor text size for the mode being written in.
    var activeEditorFontSize: Int {
        get { scriptMode == .cards ? cards.editorFontSize : editorFontSize }
        set { if scriptMode == .cards { cards.editorFontSize = newValue } else { editorFontSize = newValue } }
    }

    /// The timer minutes for the mode being written in.
    var activeTimerMinutes: Int {
        get { scriptMode == .cards ? cards.timerMinutes : timerMinutes }
        set { if scriptMode == .cards { cards.timerMinutes = newValue } else { timerMinutes = newValue } }
    }

    /// The timer seconds for the mode being written in.
    var activeTimerSeconds: Int {
        get { scriptMode == .cards ? cards.timerSeconds : timerSeconds }
        set { if scriptMode == .cards { cards.timerSeconds = newValue } else { timerSeconds = newValue } }
    }

    /// Whether the mode being written in shows its timer.
    var activeShowsTimer: Bool {
        scriptMode == .cards ? cards.showsTimer : showsTimer
    }

    /// When the timer warns, for the mode being written in.
    var activeTimerStyle: TimerStyle {
        get { scriptMode == .cards ? cards.timerStyle : timerStyle }
        set { if scriptMode == .cards { cards.timerStyle = newValue } else { timerStyle = newValue } }
    }

    enum CodingKeys: String, CodingKey {
        case editorFontSize
        /// Only read, and only to carry an older size setting over. See `init(from:)`.
        case fontSizePreset
        case pipFontSizePreset
        case fontSize
        case pipFontSize
        case overlayAspectRatio
        case pipRotation
        case scrollSpeed
        /// Only read, and only to carry an older speed setting over. See `init(from:)`.
        case wordsPerMinute
        case linesPerMinute
        case timerMinutes
        case timerSeconds
        case timerStyle
        case showsTimer
        case themePreference
        case themeID
        case customThemes
        case countdownSeconds
        case scriptMode
        /// Only read, to carry the old Lock Screen / In App choice over to
        /// `cards.showOnLockScreen`. See `init(from:)`.
        case cardDisplay
        case watch
        case cards
        case syncsCamera
        case cameraVisibility
        case mirrorsText
        case flipsTextVertically
        case showsReadingGuide
        case readingGuidePosition
        case scriptMargin
        case scriptTopMargin
        case scriptBottomMargin
        case textAlignment
        case textVisibility
    }

    init(
        editorFontSize: Int,
        fontSize: Int,
        pipFontSize: Int,
        overlayAspectRatio: OverlayAspectRatio,
        pipRotation: FloatingWindowRotation,
        scrollSpeed: Double,
        linesPerMinute: Int,
        timerMinutes: Int,
        timerSeconds: Int,
        timerStyle: TimerStyle,
        showsTimer: Bool,
        themePreference: ThemePreference,
        themeID: String,
        customThemes: [AppTheme],
        countdownSeconds: Int,
        scriptMode: ScriptMode,
        watch: WatchSettings,
        cards: CardsSettings,
        syncsCamera: Bool,
        cameraVisibility: Double,
        mirrorsText: Bool,
        flipsTextVertically: Bool,
        showsReadingGuide: Bool,
        readingGuidePosition: Double,
        scriptMargin: Double,
        scriptTopMargin: Double,
        scriptBottomMargin: Double,
        textAlignment: TeleprompterTextAlignment,
        textVisibility: Double
    ) {
        self.editorFontSize = editorFontSize
        self.fontSize = fontSize
        self.pipFontSize = pipFontSize
        self.overlayAspectRatio = overlayAspectRatio
        self.pipRotation = pipRotation
        self.scrollSpeed = scrollSpeed
        self.linesPerMinute = linesPerMinute
        self.timerMinutes = timerMinutes
        self.timerSeconds = timerSeconds
        self.timerStyle = timerStyle
        self.showsTimer = showsTimer
        self.themePreference = themePreference
        self.themeID = themeID
        self.customThemes = customThemes
        self.countdownSeconds = countdownSeconds
        self.scriptMode = scriptMode
        self.watch = watch
        self.cards = cards
        self.syncsCamera = syncsCamera
        self.cameraVisibility = cameraVisibility
        self.mirrorsText = mirrorsText
        self.flipsTextVertically = flipsTextVertically
        self.showsReadingGuide = showsReadingGuide
        self.readingGuidePosition = readingGuidePosition
        self.scriptMargin = scriptMargin
        self.scriptTopMargin = scriptTopMargin
        self.scriptBottomMargin = scriptBottomMargin
        self.textAlignment = textAlignment
        self.textVisibility = textVisibility
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        editorFontSize = TeleprompterSettings.clamp(
            try container.decodeIfPresent(Int.self, forKey: .editorFontSize) ?? TeleprompterSettings.default.editorFontSize,
            to: TeleprompterSettings.editorFontSizeRange
        )
        // Text size used to be one of three presets. Settings saved then carry the
        // preset and no size, so start them on the size that preset drew at.
        if let size = try container.decodeIfPresent(Int.self, forKey: .fontSize) {
            fontSize = TeleprompterSettings.clamp(size, to: TeleprompterSettings.fontSizeRange)
        } else {
            fontSize = try container.decodeIfPresent(LegacyFontSizePreset.self, forKey: .fontSizePreset)?.fontSize
                ?? TeleprompterSettings.default.fontSize
        }
        if let size = try container.decodeIfPresent(Int.self, forKey: .pipFontSize) {
            pipFontSize = TeleprompterSettings.clamp(size, to: TeleprompterSettings.pipFontSizeRange)
        } else {
            pipFontSize = try container.decodeIfPresent(LegacyFontSizePreset.self, forKey: .pipFontSizePreset)?.pipFontSize
                ?? TeleprompterSettings.default.pipFontSize
        }
        overlayAspectRatio = try container.decodeIfPresent(OverlayAspectRatio.self, forKey: .overlayAspectRatio)
            ?? TeleprompterSettings.default.overlayAspectRatio
        pipRotation = try container.decodeIfPresent(FloatingWindowRotation.self, forKey: .pipRotation)
            ?? TeleprompterSettings.default.pipRotation
        scrollSpeed = try container.decode(Double.self, forKey: .scrollSpeed)
        // Speed used to be set in words a minute, back when a highlight ran along
        // the words. Settings saved then carry the old figure and no usable line
        // speed, so convert it: a line holds about five words at the sizes on offer.
        if let wordsPerMinute = try container.decodeIfPresent(Int.self, forKey: .wordsPerMinute) {
            linesPerMinute = min(max(wordsPerMinute / 5, TeleprompterSettings.lpmRange.lowerBound), TeleprompterSettings.lpmRange.upperBound)
        } else {
            linesPerMinute = try container.decodeIfPresent(Int.self, forKey: .linesPerMinute) ?? TeleprompterSettings.default.linesPerMinute
        }
        timerMinutes = try container.decode(Int.self, forKey: .timerMinutes)
        timerSeconds = try container.decode(Int.self, forKey: .timerSeconds)
        timerStyle = try container.decodeIfPresent(TimerStyle.self, forKey: .timerStyle) ?? .default
        showsTimer = try container.decodeIfPresent(Bool.self, forKey: .showsTimer)
            ?? TeleprompterSettings.default.showsTimer
        themePreference = try container.decode(ThemePreference.self, forKey: .themePreference)
        // Settings from before themes start on Default, whatever cue and
        // timer colors were picked then.
        themeID = try container.decodeIfPresent(String.self, forKey: .themeID) ?? AppTheme.classic.id
        // Themes that can't be read aren't worth every other setting.
        customThemes = (try? container.decode([AppTheme].self, forKey: .customThemes)) ?? []
        countdownSeconds = try container.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? 5
        scriptMode = try container.decodeIfPresent(ScriptMode.self, forKey: .scriptMode)
            ?? TeleprompterSettings.default.scriptMode
        watch = try container.decodeIfPresent(WatchSettings.self, forKey: .watch)
            ?? TeleprompterSettings.default.watch
        // From before cards kept their own: start them on what both used.
        cards = try container.decodeIfPresent(CardsSettings.self, forKey: .cards)
            ?? CardsSettings(editorFontSize: editorFontSize, fontSize: fontSize,
                             timerMinutes: timerMinutes, timerSeconds: timerSeconds)
        // Cards used to be read either on the Lock Screen or in the app. Now
        // they're read in the app, and In App was the choice to keep them off
        // the Lock Screen.
        if let display = try container.decodeIfPresent(String.self, forKey: .cardDisplay) {
            cards.showOnLockScreen = display != "inApp"
        }
        syncsCamera = try container.decodeIfPresent(Bool.self, forKey: .syncsCamera)
            ?? TeleprompterSettings.default.syncsCamera
        cameraVisibility = min(max(try container.decodeIfPresent(Double.self, forKey: .cameraVisibility)
            ?? TeleprompterSettings.default.cameraVisibility, 0), 1)
        mirrorsText = try container.decodeIfPresent(Bool.self, forKey: .mirrorsText)
            ?? TeleprompterSettings.default.mirrorsText
        flipsTextVertically = try container.decodeIfPresent(Bool.self, forKey: .flipsTextVertically)
            ?? TeleprompterSettings.default.flipsTextVertically
        showsReadingGuide = try container.decodeIfPresent(Bool.self, forKey: .showsReadingGuide)
            ?? TeleprompterSettings.default.showsReadingGuide
        readingGuidePosition = min(max(try container.decodeIfPresent(Double.self, forKey: .readingGuidePosition)
            ?? TeleprompterSettings.default.readingGuidePosition, 0), 1)
        scriptMargin = min(max(try container.decodeIfPresent(Double.self, forKey: .scriptMargin)
            ?? TeleprompterSettings.default.scriptMargin, TeleprompterSettings.scriptMarginRange.lowerBound),
            TeleprompterSettings.scriptMarginRange.upperBound)
        scriptTopMargin = min(max(try container.decodeIfPresent(Double.self, forKey: .scriptTopMargin)
            ?? TeleprompterSettings.default.scriptTopMargin, 0), 1)
        scriptBottomMargin = min(max(try container.decodeIfPresent(Double.self, forKey: .scriptBottomMargin)
            ?? TeleprompterSettings.default.scriptBottomMargin, 0), 1)
        textAlignment = try container.decodeIfPresent(TeleprompterTextAlignment.self, forKey: .textAlignment)
            ?? TeleprompterSettings.default.textAlignment
        textVisibility = min(max(try container.decodeIfPresent(Double.self, forKey: .textVisibility)
            ?? TeleprompterSettings.default.textVisibility, TeleprompterSettings.textVisibilityRange.lowerBound),
            TeleprompterSettings.textVisibilityRange.upperBound)
    }

    static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(editorFontSize, forKey: .editorFontSize)
        try container.encode(fontSize, forKey: .fontSize)
        try container.encode(pipFontSize, forKey: .pipFontSize)
        try container.encode(overlayAspectRatio, forKey: .overlayAspectRatio)
        try container.encode(pipRotation, forKey: .pipRotation)
        try container.encode(scrollSpeed, forKey: .scrollSpeed)
        try container.encode(linesPerMinute, forKey: .linesPerMinute)
        try container.encode(timerMinutes, forKey: .timerMinutes)
        try container.encode(timerSeconds, forKey: .timerSeconds)
        try container.encode(timerStyle, forKey: .timerStyle)
        try container.encode(showsTimer, forKey: .showsTimer)
        try container.encode(themePreference, forKey: .themePreference)
        try container.encode(themeID, forKey: .themeID)
        try container.encode(customThemes, forKey: .customThemes)
        try container.encode(countdownSeconds, forKey: .countdownSeconds)
        try container.encode(scriptMode, forKey: .scriptMode)
        try container.encode(watch, forKey: .watch)
        try container.encode(cards, forKey: .cards)
        try container.encode(syncsCamera, forKey: .syncsCamera)
        try container.encode(cameraVisibility, forKey: .cameraVisibility)
        try container.encode(mirrorsText, forKey: .mirrorsText)
        try container.encode(flipsTextVertically, forKey: .flipsTextVertically)
        try container.encode(showsReadingGuide, forKey: .showsReadingGuide)
        try container.encode(readingGuidePosition, forKey: .readingGuidePosition)
        try container.encode(scriptMargin, forKey: .scriptMargin)
        try container.encode(scriptTopMargin, forKey: .scriptTopMargin)
        try container.encode(scriptBottomMargin, forKey: .scriptBottomMargin)
        try container.encode(textAlignment, forKey: .textAlignment)
        try container.encode(textVisibility, forKey: .textVisibility)
    }
}

/// Saved note model
struct SavedNote: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var content: String
    /// The mode it was written in, and opens back up in.
    var mode: ScriptMode
    /// The collection it's in, or nil for none.
    var collection: String?
    let createdAt: Date
    var updatedAt: Date

    /// The most characters a title is saved with, so it fits on one line of
    /// the library.
    static let titleLimit = 40

    /// The title cut down to `titleLimit` characters.
    static func limitedTitle(_ title: String) -> String {
        String(title.prefix(titleLimit))
    }

    /// The title cut down to `titleLimit` characters at the last word that
    /// fits, for one saved before there was a limit. One long word is cut
    /// where the limit falls.
    static func shortenedTitle(_ title: String) -> String {
        guard title.count > titleLimit else { return title }
        let cut = title.prefix(titleLimit + 1)
        let words = cut.lastIndex(where: \.isWhitespace).map { cut[..<$0] } ?? cut.prefix(titleLimit)
        let shortened = words.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return shortened.isEmpty ? String(title.prefix(titleLimit)) : shortened
    }

    init(id: UUID = UUID(), title: String, content: String, mode: ScriptMode, collection: String? = nil,
         createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.title = Self.limitedTitle(title)
        self.content = content
        self.mode = mode
        self.collection = collection
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        content = try container.decode(String.self, forKey: .content)
        // Notes saved before each mode kept its own are cards if they were
        // split into any.
        mode = try container.decodeIfPresent(ScriptMode.self, forKey: .mode)
            ?? (CueCards.separatorRanges(in: content).isEmpty ? .teleprompter : .cards)
        collection = try container.decodeIfPresent(String.self, forKey: .collection)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }
}

/// Service for persisting user settings
@MainActor
class SettingsService: ObservableObject {
    static let shared = SettingsService()

    private let userDefaults = UserDefaults.standard
    private let settingsKey = "cuecard_settings"
    /// The teleprompter's script. Named from when it was the only one.
    private let notesKey = "cuecard_notes"
    private let cardsNotesKey = "cuecard_cards_notes"
    /// Where saved notes were kept before they moved to `NoteStore`.
    private let savedNotesKey = "cuecard_saved_notes"
    /// The teleprompter's open note. Named from when it was the only one.
    private let currentNoteIdKey = "cuecard_current_note_id"
    private let cardsNoteIdKey = "cuecard_cards_note_id"
    private let teleprompterDraftIdKey = "cuecard_teleprompter_draft_id"
    private let cardsDraftIdKey = "cuecard_cards_draft_id"
    private let watchNoteIDsKey = "cuecard_watch_note_ids"
    private let collectionsKey = "cuecard_collections"
    private let teleprompterDraftCollectionKey = "cuecard_teleprompter_draft_collection"
    private let cardsDraftCollectionKey = "cuecard_cards_draft_collection"
    private let hasSeenWelcomeKey = "cuecard_has_seen_welcome"
    /// Cues used to be saved in a library. They're written straight into the
    /// script now, so the stored library is cleared out on the way past.
    private let retiredCuesKey = "cuecard_cues"
    /// Set once the scripts kept here have had their `[cue …]` tags rewritten
    /// to `[…]`.
    private let bareCuesKey = "cuecard_bare_cues"
    /// Set once titles saved before `SavedNote.titleLimit` was 40 have been
    /// cut down to it.
    private let shortTitlesKey = "cuecard_titles_limited_40"
    /// Set once the collections every library starts with have been made.
    private let defaultCollectionsKey = "cuecard_default_collections_added"
    /// The scripts still named after their first words.
    private let autoTitledKey = "cuecard_auto_titled_notes"
    private let noteStore = NoteStore()
    private let noteFolder = NoteFolder()
    private let noteVersions = NoteVersions()

    @Published var settings: TeleprompterSettings {
        didSet {
            saveSettings()
            CurrentTheme.shared.use(settings.theme)
        }
    }

    /// Scripts named after their first words, until the user names them.
    private var autoTitledIDs: Set<UUID> = [] {
        didSet { userDefaults.set(autoTitledIDs.map(\.uuidString), forKey: autoTitledKey) }
    }

    /// Notes autosaved since the editor opened on them, as they were before.
    /// Their versions and files follow once writing stops.
    private var uncommitted: [UUID: SavedNote] = [:]
    private var autosaveTask: Task<Void, Never>?

    /// A note just deleted, kept whole until it can't be undone any more.
    struct DeletedNote: Equatable {
        let note: SavedNote
        let wasOnWatch: Bool
    }

    /// The last note deleted, while Undo is offered.
    @Published private(set) var recentlyDeleted: DeletedNote?
    private var deletionTask: Task<Void, Never>?
    /// How long Undo is offered for.
    private static let undoSeconds: Double = 6

    /// Each mode keeps its own script, so switching modes never shows one
    /// written for the other.
    @Published private var teleprompterNotes: String {
        didSet { userDefaults.set(teleprompterNotes, forKey: notesKey) }
    }

    @Published private var cardsNotes: String {
        didSet { userDefaults.set(cardsNotes, forKey: cardsNotesKey) }
    }

    /// The script for the mode the editor is in. Kept in UserDefaults as it's
    /// written, so it survives the app closing, and saved to its note a
    /// moment after the writing pauses.
    var notes: String {
        get { notes(for: settings.scriptMode) }
        set {
            setNotes(newValue, for: settings.scriptMode)
            scheduleAutosave()
        }
    }

    func notes(for mode: ScriptMode) -> String {
        mode == .cards ? cardsNotes : teleprompterNotes
    }

    private func setNotes(_ text: String, for mode: ScriptMode) {
        if mode == .cards {
            cardsNotes = text
        } else {
            teleprompterNotes = text
        }
    }

    /// What's in `noteStore`, for the views and the watch to read.
    @Published private(set) var savedNotes: [SavedNote] = []

    /// The library's collections, in the order they were made.
    @Published private(set) var collections: [String] = [] {
        didSet { userDefaults.set(collections, forKey: collectionsKey) }
    }

    /// How many versions each saved note has, for notes that have any.
    @Published private(set) var versionCounts: [UUID: Int] = [:]

    /// Whether saved notes are also kept in a folder the user picked.
    @Published private(set) var hasNotesFolder = false
    /// That folder's name, or nil while it can't be reached.
    @Published private(set) var notesFolderName: String?
    /// That folder is in iCloud Drive.
    @Published private(set) var notesFolderIsInICloud = false
    /// Files in the notes folder too large to read, by name.
    @Published private(set) var notesFolderOversizedFiles: [String] = []
    /// Files of deleted notes still in the notes folder, by name. Each sync
    /// tries again to delete them.
    @Published private(set) var notesFolderUndeletedFiles: [String] = []

    /// The saved note open in each mode.
    @Published private var teleprompterNoteId: UUID? {
        didSet { saveNoteId(teleprompterNoteId, forKey: currentNoteIdKey) }
    }

    @Published private var cardsNoteId: UUID? {
        didSet { saveNoteId(cardsNoteId, forKey: cardsNoteIdKey) }
    }

    /// The ID the teleprompter's script is saved under once it's saved, so
    /// takes recorded while it was still a draft go with the note.
    @Published private var teleprompterDraftId: UUID {
        didSet { saveNoteId(teleprompterDraftId, forKey: teleprompterDraftIdKey) }
    }

    /// The same for the cards' deck.
    @Published private var cardsDraftId: UUID {
        didSet { saveNoteId(cardsDraftId, forKey: cardsDraftIdKey) }
    }

    /// The collection each mode's draft is saved into, where it was
    /// started from one.
    private var teleprompterDraftCollection: String? {
        didSet { userDefaults.set(teleprompterDraftCollection, forKey: teleprompterDraftCollectionKey) }
    }

    private var cardsDraftCollection: String? {
        didSet { userDefaults.set(cardsDraftCollection, forKey: cardsDraftCollectionKey) }
    }

    /// What the teleprompter's script is filed under for its takes: the note
    /// it was opened from, or the ID it will be saved under.
    var teleprompterScriptID: UUID {
        teleprompterNoteId ?? teleprompterDraftId
    }

    /// What the cards' deck is filed under for its takes.
    var cardsScriptID: UUID {
        cardsNoteId ?? cardsDraftId
    }

    /// The takes' script for the mode the editor is in.
    var currentScriptID: UUID {
        settings.scriptMode == .cards ? cardsScriptID : teleprompterScriptID
    }

    /// The saved note open in the mode the editor is in.
    var currentNoteId: UUID? {
        get { settings.scriptMode == .cards ? cardsNoteId : teleprompterNoteId }
        set { setNoteId(newValue, for: settings.scriptMode) }
    }

    private func setNoteId(_ id: UUID?, for mode: ScriptMode) {
        if mode == .cards {
            cardsNoteId = id
        } else {
            teleprompterNoteId = id
        }
    }

    /// The saved notes the user has put on their Apple Watch.
    @Published var watchNoteIDs: Set<UUID> = [] {
        didSet {
            userDefaults.set(watchNoteIDs.map(\.uuidString), forKey: watchNoteIDsKey)
        }
    }

    /// Whether the welcome screen has been through. Kept on the device and
    /// nowhere else, so a fresh install opens on it again.
    @Published private(set) var hasSeenWelcome: Bool

    /// The script a new library starts with, and Add Sample Text puts in: it
    /// teaches the teleprompter by having the reader use it. The camera comes
    /// after leaving the app, as nothing floats while the camera is open.
    static let sampleScript = String(localized: """
Hi. Read this out loud, just like you would on camera.

[smile]

Keep your eyes near the top of the screen. The words come to *you*.

[pause]

Too fast? Tap the screen, then the gear, and set your own _speed_.

Lost your place? Drag the script back.

[anchor]

Leave the app, and your script floats over your camera or your video call.

Or open the three-dot menu and choose *Record Video*. You'll see yourself behind these words, and they won't be in your video.

[look at the lens]

[anchor]

Words in color are cues. They're reminders for you, so *don't read them out*.

[slow down]

That's it. Now write your *own*.
""", comment: "Sample teleprompter script. Keep each [anchor] tag as it is, the brackets around each cue, and the * and _ around emphasized words; translate the words inside a cue's brackets and between the markers.")

    /// The sample saved by earlier versions, before recording moved into the menu.
    private static let legacySampleScript = String(localized: """
Hi. Read this out loud, just like you would on camera.

[smile]

Keep your eyes near the top of the screen. The words come to *you*.

[pause]

Too fast? Tap the screen, then the gear, and set your own _speed_.

Lost your place? Drag the script back.

[anchor]

Leave the app, and your script floats over your camera or your video call.

Or tap the *camera* right here. You'll see yourself behind these words, and they won't be in your video.

[look at the lens]

[anchor]

Words in color are cues. They're reminders for you, so *don't read them out*.

[slow down]

That's it. Now write your *own*.
""", comment: "Sample teleprompter script. Keep each [anchor] tag as it is, the brackets around each cue, and the * and _ around emphasized words; translate the words inside a cue's brackets and between the markers.")

    /// The same for cards: a deck about cards, each short enough for the Lock
    /// Screen. Its separators are written as the cards editor writes them, so
    /// opening it changes nothing.
    static let sampleDeck = String(localized: """
One thought per card. Swipe left for the next one. [smile]
[separator]
Glance down, look up, and say it *your* way.
[separator]
Words in color are cues. You don't read them out. [pause]
[separator]
Turn on _Voice Control_ and each card turns once you've read it aloud.
[separator]
Presenting? Your cards can show on your _Lock Screen_ and _Apple Watch_ too.
[separator]
That's it. Now make your *own*.
""", comment: "Sample cards. Keep [separator], the brackets around each cue, and the * and _ around emphasized words; translate the words inside a cue's brackets and between the markers. Keep each card under 120 characters.")

    static func sampleText(for mode: ScriptMode) -> String {
        mode == .cards ? sampleDeck : sampleScript
    }

    /// What the sample is called in a new library.
    private static func sampleTitle(for mode: ScriptMode) -> String {
        mode == .cards
            ? String(localized: "Try Cue Cards", comment: "Title of the sample deck a new library starts with. 40 characters at most.")
            : String(localized: "Try the Teleprompter", comment: "Title of the sample script a new library starts with. 40 characters at most.")
    }

    private init() {
        self.hasSeenWelcome = userDefaults.bool(forKey: hasSeenWelcomeKey)

        // Load settings from UserDefaults
        var needsSave = false
        let loadedSettings: TeleprompterSettings
        if let data = userDefaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(TeleprompterSettings.self, from: data) {
            loadedSettings = decoded
        } else {
            loadedSettings = .default
            needsSave = true
        }
        self.settings = loadedSettings
        CurrentTheme.shared.use(loadedSettings.theme)

        // Load notes from UserDefaults
        let legacyNotes = userDefaults.string(forKey: notesKey) ?? ""
        let legacyNoteId = userDefaults.string(forKey: currentNoteIdKey).flatMap(UUID.init(uuidString:))
        if userDefaults.object(forKey: cardsNotesKey) == nil && loadedSettings.scriptMode == .cards {
            // From before each mode kept its own script: what was being
            // written belongs to cards, the mode it was written in.
            self.teleprompterNotes = ""
            self.cardsNotes = legacyNotes
            self.teleprompterNoteId = nil
            self.cardsNoteId = legacyNoteId
            userDefaults.set(legacyNotes, forKey: cardsNotesKey)
            userDefaults.set("", forKey: notesKey)
            userDefaults.set(legacyNoteId?.uuidString, forKey: cardsNoteIdKey)
            userDefaults.removeObject(forKey: currentNoteIdKey)
        } else {
            self.teleprompterNotes = legacyNotes
            self.cardsNotes = userDefaults.string(forKey: cardsNotesKey) ?? ""
            self.teleprompterNoteId = legacyNoteId
            self.cardsNoteId = userDefaults.string(forKey: cardsNoteIdKey).flatMap(UUID.init(uuidString:))
        }
        if let draftId = userDefaults.string(forKey: teleprompterDraftIdKey).flatMap(UUID.init(uuidString:)) {
            self.teleprompterDraftId = draftId
        } else {
            let draftId = UUID()
            self.teleprompterDraftId = draftId
            userDefaults.set(draftId.uuidString, forKey: teleprompterDraftIdKey)
        }
        if let draftId = userDefaults.string(forKey: cardsDraftIdKey).flatMap(UUID.init(uuidString:)) {
            self.cardsDraftId = draftId
        } else {
            let draftId = UUID()
            self.cardsDraftId = draftId
            userDefaults.set(draftId.uuidString, forKey: cardsDraftIdKey)
        }

        // Saved notes used to be kept in UserDefaults. Move them into the
        // store, and let go of the old copy once they're safely there.
        if let data = userDefaults.data(forKey: savedNotesKey),
           let decoded = try? JSONDecoder().decode([SavedNote].self, from: data),
           noteStore.save(decoded) {
            userDefaults.removeObject(forKey: savedNotesKey)
        }

        // Cues used to be written `[cue …]`. Bring the drafts and saved notes
        // up to `[…]`, keeping each note's date so nothing looks edited.
        if !userDefaults.bool(forKey: bareCuesKey) {
            // Observers don't run in here, so the drafts are written back by hand.
            self.teleprompterNotes = TeleprompterParser.normalizingTags(in: teleprompterNotes)
            self.cardsNotes = TeleprompterParser.normalizingTags(in: cardsNotes)
            userDefaults.set(teleprompterNotes, forKey: notesKey)
            userDefaults.set(cardsNotes, forKey: cardsNotesKey)
            let rewritten = noteStore.fetchAll().compactMap { note -> SavedNote? in
                let content = TeleprompterParser.normalizingTags(in: note.content)
                guard content != note.content else { return nil }
                var note = note
                note.content = content
                return note
            }
            if rewritten.isEmpty || noteStore.save(rewritten) {
                userDefaults.set(true, forKey: bareCuesKey)
            }
        }
        // Titles were once kept to 64 characters. Cut longer ones down to the
        // limit at a word, keeping each note's date so nothing looks edited,
        // and rename their files in the notes folder to match.
        if !userDefaults.bool(forKey: shortTitlesKey) {
            let shortened = noteStore.fetchAll().compactMap { note -> SavedNote? in
                let title = SavedNote.shortenedTitle(note.title)
                guard title != note.title else { return nil }
                var note = note
                note.title = title
                return note
            }
            if shortened.isEmpty || noteStore.save(shortened) {
                shortened.forEach(noteFolder.write)
                userDefaults.set(true, forKey: shortTitlesKey)
            }
        }
        self.savedNotes = noteStore.fetchAll()
        self.versionCounts = noteVersions.counts()
        self.teleprompterDraftCollection = userDefaults.string(forKey: teleprompterDraftCollectionKey)
        self.cardsDraftCollection = userDefaults.string(forKey: cardsDraftCollectionKey)
        // Every collection a note is in is listed, even if the list was lost.
        var collections = userDefaults.stringArray(forKey: collectionsKey) ?? []
        for collection in savedNotes.compactMap(\.collection) where !collections.containsCollection(collection) {
            collections.append(collection)
        }
        // Every library starts with a few collections, made once. Ones
        // deleted after that stay deleted.
        if !userDefaults.bool(forKey: defaultCollectionsKey) {
            for name in Self.defaultCollections where !collections.containsCollection(name) {
                collections.append(name)
            }
            // Observers don't run in here, so the list is written by hand.
            userDefaults.set(collections, forKey: collectionsKey)
            userDefaults.set(true, forKey: defaultCollectionsKey)
        }
        self.collections = collections

        if let strings = userDefaults.stringArray(forKey: watchNoteIDsKey) {
            self.watchNoteIDs = Set(strings.compactMap(UUID.init(uuidString:)))
        }

        self.autoTitledIDs = Set((userDefaults.stringArray(forKey: autoTitledKey) ?? [])
            .compactMap(UUID.init(uuidString:)))

        userDefaults.removeObject(forKey: retiredCuesKey)

        // Drafts and unsaved changes, from before scripts saved themselves or
        // from an app that was quit mid-word, go into their notes. What a
        // note held before stays among its versions.
        for mode in ScriptMode.allCases {
            if isDraftUntouchedSample(in: mode) {
                setNotes("", for: mode)
            } else {
                autosave(mode)
            }
            if let id = noteId(for: mode), let note = savedNotes.first(where: { $0.id == id }) {
                versionCounts[id] = noteVersions.record(note, previous: uncommitted[id])
            }
        }
        uncommitted = [:]

        if needsSave {
            saveSettings()
        }

        syncNotesFolder()
    }

    /// Keep a note in the store, the notes folder, and the list the views read.
    /// If the store can't take it, nothing changes and false is returned.
    private func store(_ note: SavedNote, restoredFrom: Int? = nil) -> Bool {
        guard noteStore.save([note]) else { return false }
        let previous = savedNotes.first { $0.id == note.id }
        noteFolder.write(note)
        keep(note, restoredFrom: restoredFrom)
        // New, or put in another collection: the notes folder's list
        // of how they're filed follows.
        if previous?.collection != note.collection || previous == nil {
            noteFolder.arrange(savedNotes, collections: collections)
        }
        return true
    }

    /// Put `note` in the list the views read, and keep its text as a new
    /// version if it changed.
    private func keep(_ note: SavedNote, restoredFrom: Int? = nil) {
        let previous = savedNotes.first { $0.id == note.id }
        versionCounts[note.id] = noteVersions.record(note, previous: previous, restoredFrom: restoredFrom)
        if let index = savedNotes.firstIndex(where: { $0.id == note.id }) {
            savedNotes[index] = note
        } else {
            savedNotes.insert(note, at: 0)
        }
    }

    private func saveSettings() {
        if let encoded = try? JSONEncoder().encode(settings) {
            userDefaults.set(encoded, forKey: settingsKey)
        }
    }

    private func saveNoteId(_ id: UUID?, forKey key: String) {
        if let id {
            userDefaults.set(id.uuidString, forKey: key)
        } else {
            userDefaults.removeObject(forKey: key)
        }
    }

    /// Leave the welcome screen behind: remember it was seen, and give a
    /// library with nothing in it a script and a deck to try.
    func completeWelcome() {
        // The samples first, so the library is never shown empty.
        defer {
            hasSeenWelcome = true
            userDefaults.set(true, forKey: hasSeenWelcomeKey)
        }

        guard savedNotes.isEmpty,
              ScriptMode.allCases.allSatisfy({ !hasUnsavedChanges(in: $0) }) else { return }
        ScriptMode.allCases.forEach(addSampleNote)
    }

    /// Put the sample in the library, open in its mode. It's saved, so a new
    /// script can be started without being asked about one never written.
    private func addSampleNote(for mode: ScriptMode) {
        let note = SavedNote(title: Self.sampleTitle(for: mode), content: Self.sampleText(for: mode), mode: mode)
        setNotes(note.content, for: mode)
        if store(note) { setNoteId(note.id, for: mode) }
    }

    // MARK: - Saving as it's written

    /// Save what's being written once the typing pauses.
    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.autosave(self.settings.scriptMode)
        }
    }

    /// Put what's written in `mode` in its note, making one for a new script
    /// with something in it. Returns false if it couldn't be saved; it's still
    /// kept as it is in the editor, and the next change tries again.
    @discardableResult
    private func autosave(_ mode: ScriptMode) -> Bool {
        guard hasUnsavedChanges(in: mode) else { return true }
        let text = notes(for: mode)
        if let id = noteId(for: mode), var note = savedNotes.first(where: { $0.id == id }) {
            let original = note
            note.content = text
            note.updatedAt = Date()
            if autoTitledIDs.contains(id) { note.title = Self.title(from: text, mode: mode) }
            guard noteStore.save([note]) else { return false }
            if uncommitted[id] == nil { uncommitted[id] = original }
            if let index = savedNotes.firstIndex(where: { $0.id == id }) { savedNotes[index] = note }
            return true
        }
        let note = SavedNote(id: mode == .teleprompter ? teleprompterDraftId : cardsDraftId,
                             title: Self.title(from: text, mode: mode), content: text, mode: mode,
                             collection: draftCollection(for: mode))
        guard noteStore.save([note]) else { return false }
        savedNotes.insert(note, at: 0)
        uncommitted[note.id] = note
        autoTitledIDs.insert(note.id)
        setNoteId(note.id, for: mode)
        startNewDraft(for: mode)
        return true
    }

    /// Save everything being written now, and keep it as a version and in the
    /// notes folder. For when the writing stops: the keyboard put away, the
    /// editor closed, or the app left. Returns false if it couldn't be saved.
    @discardableResult
    func commitEditing() -> Bool {
        autosaveTask?.cancel()
        autosaveTask = nil
        let saved = ScriptMode.allCases.map(autosave).allSatisfy { $0 }
        for (id, original) in uncommitted {
            guard let note = savedNotes.first(where: { $0.id == id }) else { continue }
            versionCounts[id] = noteVersions.record(note, previous: original)
            noteFolder.write(note)
        }
        if !uncommitted.isEmpty {
            uncommitted = [:]
            noteFolder.arrange(savedNotes, collections: collections)
        }
        return saved
    }

    /// A name for a script from its first words, until the user gives it one.
    private static func title(from text: String, mode: ScriptMode) -> String {
        let line = LibraryText.plain(TeleprompterParser.removingCues(from: text))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty }
        let title = line.map(SavedNote.shortenedTitle)?
            .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".,;:"))) ?? ""
        guard title.isEmpty else { return title }
        return mode == .cards ? String(localized: "New Cards") : String(localized: "New Script")
    }

    /// The mode's draft was saved or let go of. What's written next is a new
    /// script, with no takes of its own yet.
    private func startNewDraft(for mode: ScriptMode, in collection: String? = nil) {
        if mode == .cards {
            cardsDraftId = UUID()
            cardsDraftCollection = collection
        } else {
            teleprompterDraftId = UUID()
            teleprompterDraftCollection = collection
        }
    }

    /// The collection the mode's draft goes into once it's saved.
    func draftCollection(for mode: ScriptMode) -> String? {
        let collection = mode == .cards ? cardsDraftCollection : teleprompterDraftCollection
        // Not one deleted since.
        return collection.flatMap { name in collections.first { $0.caseInsensitiveCompare(name) == .orderedSame } }
    }

    /// Name the script in the editor, saving it if it isn't yet, with
    /// nothing in it but its name.
    @discardableResult
    func titleCurrentNote(_ title: String) -> Bool {
        commitEditing()
        if let id = currentNoteId { return renameNote(id: id, to: title) }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return true }
        let mode = settings.scriptMode
        let note = SavedNote(id: mode == .teleprompter ? teleprompterDraftId : cardsDraftId, title: title,
                             content: notes, mode: mode, collection: draftCollection(for: mode))
        guard store(note) else { return false }
        setNoteId(note.id, for: mode)
        startNewDraft(for: mode)
        return true
    }

    /// Give a saved note a name of the user's own. Returns false if it
    /// couldn't be saved.
    @discardableResult
    func renameNote(id: UUID, to title: String) -> Bool {
        commitEditing()
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, var note = savedNotes.first(where: { $0.id == id }) else { return false }
        guard note.title != SavedNote.limitedTitle(title) else { return true }
        note.title = SavedNote.limitedTitle(title)
        guard store(note) else { return false }
        autoTitledIDs.remove(id)
        return true
    }

    /// A saved note's versions, oldest first.
    func versions(of id: UUID) -> [NoteVersion] {
        noteVersions.versions(of: id)
    }

    /// Bring back an old version as the note's newest, and into the editor
    /// wherever the note is open. Anything unsaved there is replaced.
    /// Returns false if it couldn't be saved, leaving everything as it was.
    @discardableResult
    func restoreVersion(_ version: NoteVersion, of id: UUID) -> Bool {
        commitEditing()
        guard var note = savedNotes.first(where: { $0.id == id }) else { return false }
        note.content = version.content
        note.updatedAt = Date()
        guard store(note, restoredFrom: version.number) else { return false }
        for mode in ScriptMode.allCases where noteId(for: mode) == id {
            setNotes(version.content, for: mode)
        }
        return true
    }

    /// Load a saved note into the editor, switching to the mode it was written in.
    func loadNote(_ note: SavedNote) {
        commitEditing()
        settings.scriptMode = note.mode
        guard noteId(for: note.mode) != note.id else { return }
        // As it is now: committing may have just saved it.
        let current = savedNotes.first { $0.id == note.id } ?? note
        setNoteId(note.id, for: note.mode)
        setNotes(current.content, for: note.mode)
        startNewDraft(for: note.mode)
    }

    /// Take a note out of the library, to be deleted for good in a moment
    /// unless it's undone.
    func deleteNote(id: UUID) {
        commitEditing()
        finishDeleting()
        guard let note = savedNotes.first(where: { $0.id == id }) else { return }
        close([id])
        for mode in ScriptMode.allCases where noteId(for: mode) == id { setNoteId(nil, for: mode) }
        recentlyDeleted = DeletedNote(note: note, wasOnWatch: watchNoteIDs.contains(id))
        savedNotes.removeAll { $0.id == id }
        watchNoteIDs.remove(id)
        deletionTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard !Task.isCancelled else { return }
            self?.finishDeleting()
        }
    }

    /// Put the note just deleted back as it was.
    func undoDelete() {
        deletionTask?.cancel()
        deletionTask = nil
        guard let deleted = recentlyDeleted else { return }
        recentlyDeleted = nil
        savedNotes.insert(deleted.note, at: 0)
        if deleted.wasOnWatch { watchNoteIDs.insert(deleted.note.id) }
    }

    /// Delete the note for good: its versions, its takes' details, and its
    /// file in the notes folder. A file that can't be deleted now is tried
    /// again on every sync, and the library says so.
    func finishDeleting() {
        deletionTask?.cancel()
        deletionTask = nil
        guard let deleted = recentlyDeleted else { return }
        recentlyDeleted = nil
        noteFolder.remove([deleted.note.id])
        forget(deleted.note.id)
        syncNotesFolder()
    }

    /// Take deleted notes out of the editor and close a deck read from one,
    /// so their text isn't left behind where it was open.
    private func close(_ ids: Set<UUID>) {
        for mode in ScriptMode.allCases {
            if let id = noteId(for: mode), ids.contains(id) {
                setNotes("", for: mode)
            }
        }
        CueCardsSession.shared.end(ifFrom: ids)
    }

    private func forget(_ id: UUID) {
        noteStore.delete(id: id)
        noteVersions.remove(id: id)
        TakeStore.shared.remove(scriptID: id)
        versionCounts[id] = nil
        uncommitted[id] = nil
        autoTitledIDs.remove(id)
        savedNotes.removeAll { $0.id == id }
        watchNoteIDs.remove(id)
        if teleprompterNoteId == id { teleprompterNoteId = nil }
        if cardsNoteId == id { cardsNoteId = nil }
    }

    /// Delete every saved note, and its file in the notes folder. Returns
    /// false if some of those files couldn't be deleted yet.
    @discardableResult
    func deleteAllNotes() -> Bool {
        autosaveTask?.cancel()
        finishDeleting()
        let ids = Set(savedNotes.map(\.id))
        let removed = noteFolder.remove(ids)
        close(ids)
        noteStore.deleteAll()
        noteVersions.removeAll()
        for id in ids {
            TakeStore.shared.remove(scriptID: id)
        }
        versionCounts = [:]
        uncommitted = [:]
        autoTitledIDs = []
        savedNotes = []
        watchNoteIDs = []
        teleprompterNoteId = nil
        cardsNoteId = nil
        return removed
    }

    /// Keep saved notes in `url` too, a folder picked in Files, and take in
    /// any notes already there.
    func chooseNotesFolder(_ url: URL) throws {
        try noteFolder.choose(url)
        syncNotesFolder()
    }

    /// Stop keeping notes in the folder, and delete their files from it.
    /// The notes themselves stay on the device. If a file can't be deleted,
    /// the folder stays in use and false is returned.
    @discardableResult
    func stopUsingNotesFolder() -> Bool {
        guard noteFolder.release() else {
            syncNotesFolder()
            return false
        }
        notesFolderStopped()
        return true
    }

    /// Stop keeping notes in the folder, leaving whatever files are in it.
    func stopUsingNotesFolderKeepingFiles() {
        noteFolder.forget()
        notesFolderStopped()
    }

    private func notesFolderStopped() {
        hasNotesFolder = false
        notesFolderName = nil
        notesFolderIsInICloud = false
        notesFolderOversizedFiles = []
        notesFolderUndeletedFiles = []
    }

    /// Take in what changed in the notes folder outside the app, and write
    /// out any notes it's missing.
    func syncNotesFolder() {
        // The file of a note that can still be brought back would come in as
        // a new one. The folder is looked at once it's gone for good.
        guard recentlyDeleted == nil else { return }
        hasNotesFolder = noteFolder.isChosen
        notesFolderName = noteFolder.name
        notesFolderIsInICloud = noteFolder.isInICloud
        guard hasNotesFolder else {
            notesFolderOversizedFiles = []
            notesFolderUndeletedFiles = []
            return
        }

        let changes = noteFolder.sync(savedNotes, collections: collections)
        if changes.undeletable != notesFolderUndeletedFiles {
            notesFolderUndeletedFiles = changes.undeletable
        }
        if changes.tooLarge != notesFolderOversizedFiles {
            notesFolderOversizedFiles = changes.tooLarge
            // Once for each set of files, not on every sync that finds them.
            if !changes.tooLarge.isEmpty {
                Analytics.logEvent("file_too_large", parameters: [
                    "source": "notes_folder",
                    "count": changes.tooLarge.count
                ])
            }
        }
        if let synced = changes.collections, synced != collections {
            collections = synced
        }
        // A collection is named as the library names it, whatever its case in the
        // notes folder's list.
        let updated = changes.updated.map { note in
            var note = note
            note.collection = note.collection.map { name in
                collections.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
            }
            return note
        }
        if !updated.isEmpty {
            noteStore.save(updated)
        }
        for note in updated {
            // A note open in the editor with nothing unsaved follows its file.
            for mode in ScriptMode.allCases where noteId(for: mode) == note.id {
                if let old = savedNotes.first(where: { $0.id == note.id }), notes(for: mode) == old.content {
                    setNotes(note.content, for: mode)
                }
            }
            keep(note)
        }
        for id in changes.deleted {
            forget(id)
        }
        // Notes in a collection deleted elsewhere are left in none.
        for note in savedNotes where note.collection.map({ !collections.containsCollection($0) }) ?? false {
            moveNote(id: note.id, toCollection: nil)
        }
    }

    // MARK: - Collections

    /// The collections every library starts with, in the order they're made.
    static var defaultCollections: [String] {
        [
            String(localized: "Pitch", comment: "A collection the library starts with, for pitches"),
            String(localized: "Talks", comment: "A collection the library starts with, for talks and speeches"),
            String(localized: "Reel", comment: "A collection the library starts with, for Instagram-style reels"),
            String(localized: "Shorts", comment: "A collection the library starts with, for short vertical videos")
        ]
    }

    /// Make a collection, in the notes folder's list too if there is one.
    /// Returns its name, cleaned up as a file name is, or nil if nothing's
    /// left of it or a collection has it already.
    @discardableResult
    func createCollection(named name: String) -> String? {
        let cleaned = ScriptFile.collectionName(from: name)
        guard !cleaned.isEmpty, !collections.containsCollection(cleaned) else { return nil }
        collections.append(cleaned)
        syncNotesFolder()
        return cleaned
    }

    /// Rename a collection, moving its notes with it. False if the new
    /// name can't be used, or another collection has it.
    @discardableResult
    func renameCollection(_ name: String, to newName: String) -> Bool {
        let cleaned = ScriptFile.collectionName(from: newName)
        guard !cleaned.isEmpty, let index = collections.firstIndex(of: name) else { return false }
        guard cleaned != name else { return true }
        // A change of case alone is the same collection.
        let others = collections.filter { $0 != name }
        guard !others.containsCollection(cleaned) else { return false }
        collections[index] = cleaned
        refile(from: name, to: cleaned)
        syncNotesFolder()
        return true
    }

    /// Delete a collection. Its notes aren't deleted: they're left in none.
    func deleteCollection(_ name: String) {
        collections.removeAll { $0 == name }
        refile(from: name, to: nil)
        syncNotesFolder()
    }

    /// Put a saved note in a collection, or in none for nil. Its
    /// date stays as it is: moving it isn't editing it.
    @discardableResult
    func moveNote(id: UUID, toCollection collection: String?) -> Bool {
        guard var note = savedNotes.first(where: { $0.id == id }), note.collection != collection else { return true }
        note.collection = collection
        return store(note)
    }

    private func refile(from name: String, to newName: String?) {
        for note in savedNotes where note.collection == name {
            moveNote(id: note.id, toCollection: newName)
        }
        if cardsDraftCollection == name { cardsDraftCollection = newName }
        if teleprompterDraftCollection == name { teleprompterDraftCollection = newName }
    }

    /// Save a copy of a note beside it, titled as a copy, with none of the
    /// original's versions or takes. Returns the copy, or nil if it
    /// couldn't be saved.
    @discardableResult
    func duplicateNote(id: UUID) -> SavedNote? {
        commitEditing()
        guard let note = savedNotes.first(where: { $0.id == id }) else { return nil }
        let copy = SavedNote(title: String(localized: "\(note.title) Copy", comment: "Title of a duplicated script"),
                             content: note.content, mode: note.mode, collection: note.collection)
        return store(copy) ? copy : nil
    }

    /// Save a copy of a script as cards, one for each paragraph, or of cards
    /// as a script to scroll. Returns the copy, or nil if it couldn't be saved.
    @discardableResult
    func copyNoteToOtherMode(id: UUID) -> SavedNote? {
        commitEditing()
        guard let note = savedNotes.first(where: { $0.id == id }) else { return nil }
        let content: String
        if note.mode == .cards {
            content = CueCards.cards(in: note.content).joined(separator: "\n\n")
        } else {
            let text = CueCards.normalizingLineBreaks(in: TeleprompterParser.removingAnchors(from: note.content))
            let cards = CueCards.pieces(of: text, cutAt: CueCards.breaks(in: text, by: .blankLine))
                .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            content = CueCards.script(for: cards)
        }
        let copy = SavedNote(title: note.title, content: content,
                             mode: note.mode == .cards ? .teleprompter : .cards, collection: note.collection)
        return store(copy) ? copy : nil
    }

    func noteId(for mode: ScriptMode) -> UUID? {
        mode == .cards ? cardsNoteId : teleprompterNoteId
    }

    /// Start a new script in `mode`, saved into `collection` once there's
    /// something in it.
    func createNewNote(mode: ScriptMode, in collection: String? = nil, text: String = "") {
        commitEditing()
        settings.scriptMode = mode
        setNoteId(nil, for: mode)
        setNotes(text, for: mode)
        startNewDraft(for: mode, in: collection)
        autosave(mode)
    }

    /// Put the sample for `mode` in the library and open it, or open the one
    /// that's there already.
    func openSample(for mode: ScriptMode) {
        if let note = savedNotes.first(where: { $0.mode == mode && Self.isSampleText($0.content, in: mode) }) {
            loadNote(note)
        } else {
            commitEditing()
            settings.scriptMode = mode
            addSampleNote(for: mode)
        }
    }

    /// Keep an imported file as a saved note in `collection`, leaving the editor
    /// as it is. The file already carries a name, so there's nothing to
    /// prompt the user for. A file split into cards is a deck. Returns the
    /// note, or nil if it couldn't be saved.
    func importNote(title: String, content: String, collection: String?) -> SavedNote? {
        commitEditing()
        let mode: ScriptMode = CueCards.separatorRanges(in: content).isEmpty ? .teleprompter : .cards
        let note = SavedNote(title: title, content: content, mode: mode, collection: collection)
        return store(note) ? note : nil
    }

    /// Delete the images nothing places any more: not the scripts being
    /// written, the saved notes or their versions, nor a deck still open.
    /// Run at launch, when no edit can be undone to bring one back.
    func removeUnusedImages() {
        let texts = [teleprompterNotes, cardsNotes] + savedNotes.map(\.content) + CueCardsSession.shared.cards
        let versions = noteVersions
        Task.detached(priority: .utility) {
            var names = Set<String>()
            for text in texts + versions.allContents() {
                names.formUnion(TeleprompterParser.imageNames(in: text))
            }
            ScriptImages.removeUnused(keeping: names)
        }
    }

    /// The draft in `mode` is the sample just as it was put in, so there's
    /// nothing of the user's to lose with it.
    func isDraftUntouchedSample(in mode: ScriptMode) -> Bool {
        noteId(for: mode) == nil && Self.isSampleText(notes(for: mode), in: mode)
    }

    /// How many of the scripts are the user's own, beyond the samples the
    /// library starts with.
    var ownNoteCount: Int {
        savedNotes.filter { !Self.isSampleText($0.content, in: $0.mode) }.count
    }

    private static func isSampleText(_ text: String, in mode: ScriptMode) -> Bool {
        text == sampleText(for: mode) || (mode == .teleprompter && text == legacySampleScript)
    }

    /// Put a saved note on the watch, or take it off.
    func setOnWatch(_ isOnWatch: Bool, noteID: UUID) {
        if isOnWatch {
            watchNoteIDs.insert(noteID)
        } else {
            watchNoteIDs.remove(noteID)
        }
    }

    /// Get the currently loaded note if any
    var currentNote: SavedNote? {
        guard let id = currentNoteId else { return nil }
        return savedNotes.first { $0.id == id }
    }

    /// Check if current notes have unsaved changes
    var hasUnsavedChanges: Bool {
        hasUnsavedChanges(in: settings.scriptMode)
    }

    /// Whether the script being written in `mode` has changes not saved.
    func hasUnsavedChanges(in mode: ScriptMode) -> Bool {
        let text = notes(for: mode)
        guard let id = noteId(for: mode), let saved = savedNotes.first(where: { $0.id == id }) else {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return saved.content != text
    }

    /// Clear all stored data
    func clearAllData() {
        autosaveTask?.cancel()
        deletionTask?.cancel()
        recentlyDeleted = nil
        uncommitted = [:]
        autoTitledIDs = []
        settings = .default
        teleprompterNotes = ""
        cardsNotes = ""
        noteStore.deleteAll()
        noteVersions.removeAll()
        ScriptImages.removeAll()
        TakeStore.shared.removeAll()
        versionCounts = [:]
        savedNotes = []
        teleprompterNoteId = nil
        cardsNoteId = nil
        startNewDraft(for: .teleprompter)
        startNewDraft(for: .cards)
        collections = []
        watchNoteIDs = []
        userDefaults.removeObject(forKey: settingsKey)
        userDefaults.removeObject(forKey: notesKey)
        userDefaults.removeObject(forKey: cardsNotesKey)
        userDefaults.removeObject(forKey: savedNotesKey)
        userDefaults.removeObject(forKey: currentNoteIdKey)
        userDefaults.removeObject(forKey: cardsNoteIdKey)
        ReviewPromptService.shared.reset()
    }
}
