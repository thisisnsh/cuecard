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

    static let builtIns: [AppTheme] = [classic, rose, ocean, forest, sun, graphite]

    /// The colors the app had before themes. Its ID is from when it was
    /// called Classic, and stays, as it's saved as the one chosen.
    static let classic = AppTheme(id: "classic", name: String(localized: "Default", comment: "Name of the theme the app comes in"),
                                  font: .system, light: .classicLight, dark: .classicDark)

    private static let rose = AppTheme(
        id: "rose", name: String(localized: "Rose", comment: "Name of a theme, after its pink"),
        font: .rounded,
        light: ThemePalette(
            background: ThemeColor(0xFAEBEF), text: ThemeColor(0x33141D), secondaryText: ThemeColor(0x754D59),
            cue: ThemeColor(0xB4236A), timer: ThemeColor(0x1A6643),
            warning: ThemeColor(0x855000), overtime: ThemeColor(0xB3201F),
            sheetColor: ThemeColor(0xF4E0E6), cardColor: ThemeColor(0xFFF9FA)),
        dark: ThemePalette(
            background: ThemeColor(0x1A0E12), text: ThemeColor(0xF7E3E8), secondaryText: ThemeColor(0xB8949E),
            cue: ThemeColor(0xFF8FB8), timer: ThemeColor(0x7FD6A4),
            warning: ThemeColor(0xF5C060), overtime: ThemeColor(0xFF8070),
            sheetColor: ThemeColor(0x29171F), cardColor: ThemeColor(0x3A222C))
    )

    private static let ocean = AppTheme(
        id: "ocean", name: String(localized: "Ocean", comment: "Name of a theme, after its blue"),
        font: .system,
        light: ThemePalette(
            background: ThemeColor(0xE6F0F8), text: ThemeColor(0x0F2537), secondaryText: ThemeColor(0x486074),
            cue: ThemeColor(0x0B5CAD), timer: ThemeColor(0x086354),
            warning: ThemeColor(0x7F5200), overtime: ThemeColor(0xB52934),
            sheetColor: ThemeColor(0xDAE7F2), cardColor: ThemeColor(0xF7FBFE)),
        dark: ThemePalette(
            background: ThemeColor(0x081521), text: ThemeColor(0xE2EDF7), secondaryText: ThemeColor(0x97AEC1),
            cue: ThemeColor(0x5CC8FF), timer: ThemeColor(0x4FD8B0),
            warning: ThemeColor(0xFFC45C), overtime: ThemeColor(0xFF7A7A),
            sheetColor: ThemeColor(0x0F2233), cardColor: ThemeColor(0x183147))
    )

    private static let forest = AppTheme(
        id: "forest", name: String(localized: "Forest", comment: "Name of a theme, after its green"),
        font: .newYork,
        light: ThemePalette(
            background: ThemeColor(0xECF1E8), text: ThemeColor(0x18261A), secondaryText: ThemeColor(0x52624F),
            cue: ThemeColor(0x4F6512), timer: ThemeColor(0x1E6B2E),
            warning: ThemeColor(0x7D5200), overtime: ThemeColor(0xB0302A),
            sheetColor: ThemeColor(0xE0E8DA), cardColor: ThemeColor(0xF9FBF6)),
        dark: ThemePalette(
            background: ThemeColor(0x0F1612), text: ThemeColor(0xE3ECDF), secondaryText: ThemeColor(0xA3B39F),
            cue: ThemeColor(0xB5D46A), timer: ThemeColor(0x7FD08A),
            warning: ThemeColor(0xE9C063), overtime: ThemeColor(0xFF8A78),
            sheetColor: ThemeColor(0x18221B), cardColor: ThemeColor(0x233026))
    )

    private static let sun = AppTheme(
        id: "sun", name: String(localized: "Sun", comment: "Name of a theme, after its yellow"),
        font: .avenirNext,
        light: ThemePalette(
            background: ThemeColor(0xFFF6DC), text: ThemeColor(0x2E2205), secondaryText: ThemeColor(0x6E5A2A),
            cue: ThemeColor(0x7A5A00), timer: ThemeColor(0x2D6A1E),
            warning: ThemeColor(0xA83E12), overtime: ThemeColor(0xB42318),
            sheetColor: ThemeColor(0xFBEBC2), cardColor: ThemeColor(0xFFFCF1)),
        dark: ThemePalette(
            background: ThemeColor(0x1A1408), text: ThemeColor(0xFAEED0), secondaryText: ThemeColor(0xC2B08A),
            cue: ThemeColor(0xFFD54A), timer: ThemeColor(0x8BD67A),
            warning: ThemeColor(0xFF9F4A), overtime: ThemeColor(0xFF7B6B),
            sheetColor: ThemeColor(0x2A2110), cardColor: ThemeColor(0x3A2E17))
    )

    private static let graphite = AppTheme(
        id: "graphite", name: String(localized: "Graphite", comment: "Name of a theme, after its grey"),
        font: .system,
        light: ThemePalette(
            background: ThemeColor(0xE9EBEE), text: ThemeColor(0x23272D), secondaryText: ThemeColor(0x545B65),
            cue: ThemeColor(0x4B5563), timer: ThemeColor(0x1B6636),
            warning: ThemeColor(0x7C4E00), overtime: ThemeColor(0xAD2B2B),
            sheetColor: ThemeColor(0xDDE1E6), cardColor: ThemeColor(0xF7F8FA)),
        dark: ThemePalette(
            background: ThemeColor(0x16181C), text: ThemeColor(0xE1E4E8), secondaryText: ThemeColor(0xA9B0BA),
            cue: ThemeColor(0xB8C0CC), timer: ThemeColor(0x7FCF95),
            warning: ThemeColor(0xE8BD62), overtime: ThemeColor(0xFF9A92),
            sheetColor: ThemeColor(0x22252B), cardColor: ThemeColor(0x30343B))
    )
}

// MARK: - Shown

extension AppTheme {
    /// A side of it as the app draws it: its own colors, with its text made
    /// easy to read on its background, sheets and cards. A background on the
    /// wrong side, too light for dark or too dark for light, would leave the
    /// system's titles, bars and keyboard hard to see on it, so Default's side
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

extension ThemePalette {
    /// The timer's color, made easy to see wherever a button can be.
    var accent: ThemeColor { timer.readable(on: background, also: sheet, card) }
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

    /// Buttons, tabs and whatever is chosen: the color the theme's timer runs in.
    static func accent(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).accent.color
    }

    /// Text and symbols on a button filled with the accent.
    static func onAccent(for colorScheme: ColorScheme) -> Color {
        CurrentTheme.shared.palette(for: colorScheme).accent.isDark ? .white : .black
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
