import Observation
import SwiftUI
import UIKit

// MARK: - Fonts

/// The fonts a theme can set the app in. All come with iOS. Cues keep their
/// own condensed one in every theme, so they never read as part of the script,
/// and timers their even-width digits.
///
/// The raw value is saved with the theme, so it has to stay the same.
enum ThemeFont: String, Codable, CaseIterable, Identifiable {
    case system, rounded, newYork, mono
    case georgia, avenirNext, charter, typewriter

    var id: String { rawValue }

    init(from decoder: Decoder) throws {
        self = ThemeFont(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .system
    }

    /// Its own name, the same in every language.
    var displayName: String {
        switch self {
        case .system: "SF Pro"
        case .rounded: "SF Rounded"
        case .newYork: "New York"
        case .mono: "SF Mono"
        case .georgia: "Georgia"
        case .avenirNext: "Avenir Next"
        case .charter: "Charter"
        case .typewriter: "American Typewriter"
        }
    }

    /// The face to write in. A font that isn't one of the system's has only
    /// two weights here: its own, and one for anything bold.
    func uiFont(ofSize size: CGFloat, weight: UIFont.Weight = .medium, italic: Bool = false) -> UIFont {
        let isBold = weight.rawValue >= UIFont.Weight.semibold.rawValue
        let system = UIFont.systemFont(ofSize: size, weight: weight)

        /// One of the system's. Slanted before it's given its design, so it
        /// keeps its weight.
        func design(_ design: UIFontDescriptor.SystemDesign) -> UIFont {
            var descriptor = system.fontDescriptor
            if italic {
                descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.traitItalic)) ?? descriptor
            }
            return UIFont(descriptor: descriptor.withDesign(design) ?? descriptor, size: size)
        }
        func named(_ regular: String, _ bold: String) -> UIFont {
            UIFont(name: isBold ? bold : regular, size: size) ?? system
        }

        switch self {
        case .system: return italic ? design(.default) : system
        case .rounded: return italic ? leaning(Self.rounded.uiFont(ofSize: size, weight: weight)) : design(.rounded)
        case .newYork: return design(.serif)
        case .mono: return design(.monospaced)
        case .georgia:
            return italic ? named("Georgia-Italic", "Georgia-BoldItalic") : named("Georgia", "Georgia-Bold")
        case .avenirNext:
            return italic ? named("AvenirNext-MediumItalic", "AvenirNext-HeavyItalic")
                : named("AvenirNext-Medium", "AvenirNext-Heavy")
        case .charter:
            return italic ? named("Charter-Italic", "Charter-BlackItalic") : named("Charter-Roman", "Charter-Black")
        case .typewriter:
            let font = named("AmericanTypewriter", "AmericanTypewriter-Bold")
            return italic ? leaning(font) : font
        }
    }

    /// A font with no italic of its own, slanted about as much as one. Through
    /// Core Text, since a descriptor for a system font loses the slant.
    private func leaning(_ font: UIFont) -> UIFont {
        var lean = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(font as CTFont, font.pointSize, &lean, nil) as UIFont
    }

    /// The same face for SwiftUI.
    func font(ofSize size: CGFloat, weight: UIFont.Weight = .medium, italic: Bool = false) -> Font {
        Font(uiFont(ofSize: size, weight: weight, italic: italic))
    }

    /// The face for a stretch of a script, heavier for bold and slanted for italic.
    func script(ofSize size: CGFloat, style: EmphasisStyle = []) -> UIFont {
        uiFont(ofSize: size, weight: style.contains(.bold) ? .heavy : .medium, italic: style.contains(.italic))
    }
}

// MARK: - Themes

/// The look of the app: a font, and colors for when it's light and when it's
/// dark. Which of the two shows is up to `ThemePreference`.
struct AppTheme: Codable, Hashable, Identifiable {
    /// Saved as the one chosen. A theme that comes with the app has a name
    /// here, and one the user made has a UUID.
    var id: String
    var name: String
    var font: ThemeFont
    var light: ThemePalette
    var dark: ThemePalette

    func palette(for colorScheme: ColorScheme) -> ThemePalette {
        colorScheme == .dark ? dark : light
    }

    /// The same look under a name and ID of its own, to be changed.
    func copy(named name: String) -> AppTheme {
        var copy = self
        copy.id = UUID().uuidString
        copy.name = name
        return copy
    }

    // MARK: Built in

    static let builtIns: [AppTheme] = [classic, paper, graphite, ocean, rose, highContrast]

    static let classic = AppTheme(id: "classic", name: String(localized: "Classic", comment: "Name of a theme"),
                                  font: .system, light: .classicLight, dark: .classicDark)

    private static let paper = AppTheme(
        id: "paper", name: String(localized: "Paper", comment: "Name of a theme, after the color of a book's pages"),
        font: .newYork,
        light: ThemePalette(
            background: ThemeColor(0xF3E7D0), text: ThemeColor(0x33271A), secondaryText: ThemeColor(0x6B5942),
            cue: ThemeColor(0xA03A1C), countdown: ThemeColor(0xA03A1C), normal: ThemeColor(0x3C641D),
            warning: ThemeColor(0x845000), overtime: ThemeColor(0xAC241C),
            sheetColor: ThemeColor(0xFFF5E4), cardColor: ThemeColor(0xE7D3AF)),
        dark: ThemePalette(
            background: ThemeColor(0x1E1812), text: ThemeColor(0xECDFC8), secondaryText: ThemeColor(0xB9A88B),
            cue: ThemeColor(0xF09A6A), countdown: ThemeColor(0xF09A6A), normal: ThemeColor(0x9CCC65),
            warning: ThemeColor(0xF2B84B), overtime: ThemeColor(0xFF7A66),
            sheetColor: ThemeColor(0x302419), cardColor: ThemeColor(0x483525))
    )

    private static let graphite = AppTheme(
        id: "graphite", name: String(localized: "Graphite", comment: "Name of a theme, after its grey"),
        font: .system,
        light: ThemePalette(
            background: ThemeColor(0xE6E8EB), text: ThemeColor(0x23272D), secondaryText: ThemeColor(0x545B65),
            cue: ThemeColor(0x2A57B8), countdown: ThemeColor(0x2A57B8), normal: ThemeColor(0x1B6636),
            warning: ThemeColor(0x7C4E00), overtime: ThemeColor(0xAD2B2B),
            sheetColor: ThemeColor(0xD3D8E0), cardColor: ThemeColor(0xF3F5F8)),
        dark: ThemePalette(
            background: ThemeColor(0x1D2025), text: ThemeColor(0xD3D7DD), secondaryText: ThemeColor(0xAEB6C1),
            cue: ThemeColor(0x8AB4FF), countdown: ThemeColor(0x8AB4FF), normal: ThemeColor(0x7FCF95),
            warning: ThemeColor(0xE8BD62), overtime: ThemeColor(0xFF9A92),
            sheetColor: ThemeColor(0x2D323A), cardColor: ThemeColor(0x3E454F))
    )

    private static let ocean = AppTheme(
        id: "ocean", name: String(localized: "Ocean", comment: "Name of a theme, after its blue"),
        font: .system,
        light: ThemePalette(
            background: ThemeColor(0xE4F0F9), text: ThemeColor(0x0F2537), secondaryText: ThemeColor(0x486074),
            cue: ThemeColor(0x005F8A), countdown: ThemeColor(0x005F8A), normal: ThemeColor(0x086354),
            warning: ThemeColor(0x7F5200), overtime: ThemeColor(0xB52934),
            sheetColor: ThemeColor(0xCDDFEF), cardColor: ThemeColor(0xF2F8FD)),
        dark: ThemePalette(
            background: ThemeColor(0x0A1724), text: ThemeColor(0xE2EDF7), secondaryText: ThemeColor(0x97AEC1),
            cue: ThemeColor(0x5CC8FF), countdown: ThemeColor(0x5CC8FF), normal: ThemeColor(0x4FD8B0),
            warning: ThemeColor(0xFFC45C), overtime: ThemeColor(0xFF7A7A),
            sheetColor: ThemeColor(0x11283B), cardColor: ThemeColor(0x1C3D54))
    )

    private static let rose = AppTheme(
        id: "rose", name: String(localized: "Rose", comment: "Name of a theme, after its pink"),
        font: .rounded,
        light: ThemePalette(
            background: ThemeColor(0xFBE9EE), text: ThemeColor(0x33141D), secondaryText: ThemeColor(0x754D59),
            cue: ThemeColor(0xB01E5A), countdown: ThemeColor(0xB01E5A), normal: ThemeColor(0x1A6643),
            warning: ThemeColor(0x855000), overtime: ThemeColor(0xB3201F),
            sheetColor: ThemeColor(0xF2D4DF), cardColor: ThemeColor(0xFFF4F7)),
        dark: ThemePalette(
            background: ThemeColor(0x211217), text: ThemeColor(0xF7E3E8), secondaryText: ThemeColor(0xB8949E),
            cue: ThemeColor(0xFF8FB8), countdown: ThemeColor(0xFF8FB8), normal: ThemeColor(0x7FD6A4),
            warning: ThemeColor(0xF5C060), overtime: ThemeColor(0xFF8070),
            sheetColor: ThemeColor(0x35202A), cardColor: ThemeColor(0x4D2B38))
    )

    private static let highContrast = AppTheme(
        id: "highContrast", name: String(localized: "High Contrast", comment: "Name of a theme in pure black and white"),
        font: .system,
        light: ThemePalette(
            background: .white, text: .black, secondaryText: ThemeColor(0x3A3A3A),
            cue: ThemeColor(0x0033CC), countdown: ThemeColor(0x0033CC), normal: ThemeColor(0x005C1A),
            warning: ThemeColor(0x7A4300), overtime: ThemeColor(0xB00000),
            sheetColor: ThemeColor(0xD9D9D9), cardColor: ThemeColor(0xF2F2F2)),
        dark: ThemePalette(
            background: .black, text: .white, secondaryText: ThemeColor(0xD0D0D0),
            cue: ThemeColor(0xFFE600), countdown: ThemeColor(0xFFE600), normal: ThemeColor(0x3DFF6E),
            warning: ThemeColor(0xFFB300), overtime: ThemeColor(0xFF7070),
            sheetColor: ThemeColor(0x1C1C1C), cardColor: ThemeColor(0x333333))
    )
}

// MARK: - Before themes

/// The cue and timer colors as they were saved before themes, when each mode
/// picked its own from six.
struct LegacyThemeColors: Decodable, Equatable {
    private enum Choice: String, Decodable {
        case pink, yellow, green, blue, purple, red

        var light: ThemeColor {
            switch self {
            case .pink: ThemeColor(0xB82A82)
            case .yellow: ThemeColor(0xA05E00)
            case .green: ThemeColor(0x0C7A29)
            case .blue: ThemeColor(0x1462C4)
            case .purple: ThemeColor(0x6B3FBE)
            case .red: ThemeColor(0xC23A36)
            }
        }

        var dark: ThemeColor {
            switch self {
            case .pink: ThemeColor(0xFF6ADF)
            case .yellow: ThemeColor(0xFEBC2E)
            case .green: ThemeColor(0x19C332)
            case .blue: ThemeColor(0x4DA6FF)
            case .purple: ThemeColor(0xB07CFF)
            case .red: ThemeColor(0xFF605C)
            }
        }
    }

    private struct Timer: Decodable, Equatable {
        var normalColor: Choice?
        var warningColor: Choice?
        var overtimeColor: Choice?
        var countdownColor: Choice?
    }

    private var cueColor: Choice?
    private var timerStyle: Timer?

    /// The Classic theme in these colors.
    func theme(named name: String) -> AppTheme {
        var theme = AppTheme.classic.copy(named: name)
        func set(_ color: WritableKeyPath<ThemePalette, ThemeColor>, to choice: Choice?, default defaultChoice: Choice) {
            guard let choice, choice != defaultChoice else { return }
            theme.light[keyPath: color] = choice.light
            theme.dark[keyPath: color] = choice.dark
        }
        set(\.cue, to: cueColor, default: .pink)
        set(\.normal, to: timerStyle?.normalColor, default: .green)
        set(\.warning, to: timerStyle?.warningColor, default: .yellow)
        set(\.overtime, to: timerStyle?.overtimeColor, default: .red)
        set(\.countdown, to: timerStyle?.countdownColor, default: .pink)
        return theme
    }
}

extension AppTheme {
    /// Themes that keep the colors picked before there were any, with the one
    /// to use first: the teleprompter's if they were changed, and if not, the
    /// cards'. None if nobody changed them.
    static func themes(keeping teleprompter: LegacyThemeColors?, cards: LegacyThemeColors?) -> [AppTheme] {
        func changed(_ colors: LegacyThemeColors?, named name: String) -> AppTheme? {
            guard let theme = colors?.theme(named: name), !theme.hasSameLook(as: .classic) else { return nil }
            return theme
        }
        let name = String(localized: "My Colors", comment: "Name of a theme made from the colors someone had picked before themes")
        guard let first = changed(teleprompter, named: name) else {
            return [changed(cards, named: name)].compactMap { $0 }
        }
        let cardsName = String(localized: "My Cards Colors", comment: "Name of a theme made from the colors someone had picked for cards before themes")
        guard let second = changed(cards, named: cardsName), !second.hasSameLook(as: first) else { return [first] }
        return [first, second]
    }

    func hasSameLook(as other: AppTheme) -> Bool {
        font == other.font && light == other.light && dark == other.dark
    }
}

// MARK: - Shown

extension AppTheme {
    /// A side of it as the app draws it: its own colors, with its text made
    /// easy to read on its background, sheets and cards. A background on the wrong
    /// side, too light for dark or too dark for light, would leave the
    /// system's titles, bars and keyboard hard to see on it, so Classic's side
    /// stands in for it there. Cue and timer colors are left as they were
    /// picked.
    func shown(in colorScheme: ColorScheme) -> ThemePalette {
        var palette = palette(for: colorScheme)
        guard palette.background.isDark == (colorScheme == .dark) else {
            return colorScheme == .dark ? .classicDark : .classicLight
        }
        if palette.sheet.isDark != palette.background.isDark { palette.sheetColor = nil }
        if palette.card.isDark != palette.background.isDark { palette.cardColor = nil }
        for color in [\ThemePalette.text, \.secondaryText] {
            palette[keyPath: color] = palette[keyPath: color].readable(on: palette.background, also: palette.sheet, palette.card)
        }
        return palette
    }
}

// MARK: - The theme in use

/// The theme the app is drawn in. Observed, so any view that takes a color
/// from `AppColors` or a font from `Font.theme` is drawn again when the theme
/// changes.
///
/// `SettingsService` keeps it up to date; nothing else sets it.
@Observable
final class CurrentTheme {
    static let shared = CurrentTheme()

    private(set) var theme = AppTheme.classic
    /// Each side as it's shown, worked out once for every color drawn with it.
    private(set) var light = AppTheme.classic.shown(in: .light)
    private(set) var dark = AppTheme.classic.shown(in: .dark)

    private init() {}

    func use(_ theme: AppTheme) {
        guard theme != self.theme else { return }
        self.theme = theme
        light = theme.shown(in: .light)
        dark = theme.shown(in: .dark)
    }

    func palette(for colorScheme: ColorScheme) -> ThemePalette {
        colorScheme == .dark ? dark : light
    }
}

/// The theme's colors, for everything the app draws itself. Colors that mean
/// something, such as red for delete, stay the same in every theme.
extension AppColors {
    static func background(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).background.color
    }

    /// A card lying on the background, and the rows of a list.
    static func card(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).card.color
    }

    static func sheet(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).sheet.color
    }

    static func textPrimary(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).text.color
    }

    static func textSecondary(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).secondaryText.color
    }
}

// MARK: - Fonts for everything

extension ThemeFont {
    /// The face at a text style's size, growing and shrinking with the
    /// iPhone's text size as the system's own does.
    func font(_ style: Font.TextStyle) -> Font {
        let font: Font
        switch self {
        case .system: font = .system(style)
        case .rounded: font = .system(style, design: .rounded)
        case .newYork: font = .system(style, design: .serif)
        case .mono: font = .system(style, design: .monospaced)
        case .georgia, .avenirNext, .charter, .typewriter:
            // Named at the style's usual size, and scaled from there.
            let name = uiFont(ofSize: style.defaultSize, weight: .regular).fontName
            font = .custom(name, size: style.defaultSize, relativeTo: style)
        }
        // The system's headline is semibold; the others are regular.
        return style == .headline ? font.weight(.semibold) : font
    }
}

private extension Font.TextStyle {
    /// Its size at the iPhone's standard text size.
    var defaultSize: CGFloat {
        switch self {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        @unknown default: 17
        }
    }
}

extension Font {
    /// The theme's font at a text style: what all the app's own text is in.
    /// Cues and SF Symbols keep their own.
    static func theme(_ style: Font.TextStyle) -> Font {
        CurrentTheme.shared.theme.font.font(style)
    }

    /// The theme's font at a set size, for text that doesn't grow with the
    /// iPhone's text size.
    static func theme(size: CGFloat, weight: UIFont.Weight = .regular) -> Font {
        CurrentTheme.shared.theme.font.font(ofSize: size, weight: weight)
    }
}
