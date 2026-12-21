import SwiftUI

/// A color a theme is made of. Saved as "#RRGGBB".
struct ThemeColor: Hashable {
    let rgb: UInt32

    init(_ rgb: UInt32) {
        self.rgb = rgb & 0xFFFFFF
    }

    init(red: Double, green: Double, blue: Double) {
        func byte(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        self.init(byte(red) << 16 | byte(green) << 8 | byte(blue))
    }

    private var components: (red: Double, green: Double, blue: Double) {
        (Double(rgb >> 16 & 0xFF) / 255, Double(rgb >> 8 & 0xFF) / 255, Double(rgb & 0xFF) / 255)
    }

    var color: Color {
        Color(.sRGB, red: components.red, green: components.green, blue: components.blue, opacity: 1)
    }

    var uiColor: UIColor {
        UIColor(red: components.red, green: components.green, blue: components.blue, alpha: 1)
    }

    static let black = ThemeColor(0x000000)
    static let white = ThemeColor(0xFFFFFF)

    // MARK: Reading on it

    /// How light it looks, from 0 to 1, as accessibility guidelines measure it.
    var luminance: Double {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(components.red) + 0.7152 * linear(components.green) + 0.0722 * linear(components.blue)
    }

    /// White reads better on it than black does.
    var isDark: Bool { luminance < 0.179 }

    /// From 1, the same, to 21, black on white.
    func contrast(with other: ThemeColor) -> Double {
        let (lighter, darker) = (max(luminance, other.luminance), min(luminance, other.luminance))
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// The least contrast text is easy to read at.
    static let readableContrast = 4.5

    /// This color, with `amount` of `other` in it, from 0 to 1.
    func mixed(with other: ThemeColor, by amount: Double) -> ThemeColor {
        let (from, to) = (components, other.components)
        return ThemeColor(red: from.red + (to.red - from.red) * amount,
                          green: from.green + (to.green - from.green) * amount,
                          blue: from.blue + (to.blue - from.blue) * amount)
    }

    /// Adjusts text against surfaces on the same side of the light/dark split.
    func readable(on background: ThemeColor, also otherBackgrounds: ThemeColor...) -> ThemeColor {
        let target: ThemeColor = background.isDark ? .white : .black
        let backgrounds = [background] + otherBackgrounds
        for step in 0...10 {
            let color = mixed(with: target, by: Double(step) / 10)
            if backgrounds.allSatisfy({ color.contrast(with: $0) >= Self.readableContrast }) { return color }
        }
        return target
    }
}

extension ThemeColor: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let hex = try container.decode(String.self)
        guard hex.count == 7, hex.hasPrefix("#"), let rgb = UInt32(hex.dropFirst(), radix: 16) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a color: \(hex)")
        }
        self.init(rgb)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(String(format: "#%06X", rgb))
    }
}

/// One side of a theme: its colors when the app is light, or when it's dark.
///
/// Kept in its own file so the watch app and the Lock Screen can draw cues and
/// timers the same way.
struct ThemePalette: Codable, Hashable {
    var background: ThemeColor
    /// The script, and the app's own text.
    var text: ThemeColor
    /// Quieter text: dates, descriptions, the markers around styled words.
    var secondaryText: ThemeColor
    /// Buttons, links and what's selected: near black or near white, so
    /// the theme's color is left to cues.
    var accent: ThemeColor
    /// Every cue in every script and deck.
    var cue: ThemeColor
    /// The timer while there's time, and during the start delay.
    var timer: ThemeColor
    // The timer near the end, and past it.
    var warning: ThemeColor
    var overtime: ThemeColor
    // Older saved palettes derive their surfaces from the selected background.
    var sheetColor: ThemeColor? = nil
    var cardColor: ThemeColor? = nil

    var sheet: ThemeColor {
        get { sheetColor ?? background.mixed(with: surfaceTint, by: 0.09) }
        set { sheetColor = newValue }
    }

    var card: ThemeColor {
        get { cardColor ?? background.mixed(with: surfaceTint, by: 0.18) }
        set { cardColor = newValue }
    }

    private var surfaceTint: ThemeColor {
        let tint: ThemeColor = background.isDark ? .white : .black
        if background.mixed(with: tint, by: 0.18).isDark == background.isDark { return tint }
        return background.isDark ? .black : .white
    }

    func color(of stage: TeleprompterTimerState.Stage) -> ThemeColor {
        switch stage {
        case .countdown, .normal: return timer
        case .warning: return warning
        case .overtime: return overtime
        }
    }

    /// Its cue and timer colors made readable on black, which is all the watch has.
    var onBlack: ThemePalette {
        var palette = self
        for color in [\ThemePalette.cue, \.timer, \.warning, \.overtime] {
            palette[keyPath: color] = palette[keyPath: color].readable(on: .black)
        }
        return palette
    }

    // MARK: Default

    /// The app's own colors, as they were before themes, and what's drawn
    /// wherever no theme is known yet. Sheets and cards are the system's
    /// grouped backgrounds the app used then.
    static let classicLight = ThemePalette(
        background: ThemeColor(0xF7F4EF), text: ThemeColor(0x141312), secondaryText: ThemeColor(0x5F5B55),
        accent: ThemeColor(0x141312), cue: ThemeColor(0xB82A82), timer: ThemeColor(0x0C7A29),
        warning: ThemeColor(0xB36A00), overtime: ThemeColor(0xC23A36),
        sheetColor: ThemeColor(0xF2F2F7), cardColor: ThemeColor(0xFFFFFF)
    )

    static let classicDark = ThemePalette(
        background: ThemeColor(0x000000), text: ThemeColor(0xFFFFFF), secondaryText: ThemeColor(0xA8A6A6),
        accent: ThemeColor(0xFFFFFF), cue: ThemeColor(0xFF6ADF), timer: ThemeColor(0x19C332),
        warning: ThemeColor(0xFEBC2E), overtime: ThemeColor(0xFF605C),
        sheetColor: ThemeColor(0x1C1C1E), cardColor: ThemeColor(0x2C2C2E)
    )
}

/// A theme color for each side, for the Lock Screen, which is light or dark
/// whatever the app is, and has a background of its own.
struct ThemeColorPair: Codable, Hashable {
    var light: ThemeColor
    var dark: ThemeColor

    init(light: ThemeColor, dark: ThemeColor) {
        self.light = light.readable(on: .white)
        self.dark = dark.readable(on: .black)
    }

    func color(for colorScheme: ColorScheme) -> Color {
        (colorScheme == .dark ? dark : light).color
    }

    static let classicCue = ThemeColorPair(light: ThemePalette.classicLight.cue, dark: ThemePalette.classicDark.cue)

    static func classic(_ stage: TeleprompterTimerState.Stage) -> ThemeColorPair {
        ThemeColorPair(light: ThemePalette.classicLight.color(of: stage), dark: ThemePalette.classicDark.color(of: stage))
    }
}
