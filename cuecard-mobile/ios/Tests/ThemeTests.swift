import CoreText
import UIKit

/// Runs against the production theme model without a simulator: see README.md.
@main
struct ThemeTests {
    static func main() throws {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        // Every built-in palette defines three distinct, readable surfaces.
        for theme in AppTheme.builtIns {
            for palette in [theme.light, theme.dark] {
                let surfaces = [palette.background, palette.sheet, palette.card]
                precondition(palette.sheetColor != nil && palette.cardColor != nil, theme.id)
                precondition(Set(surfaces).count == surfaces.count, theme.id)
                for color in [palette.text, palette.secondaryText, palette.cue, palette.countdown,
                              palette.normal, palette.warning, palette.overtime] {
                    for surface in surfaces {
                        precondition(color.contrast(with: surface) >= ThemeColor.readableContrast, theme.id)
                    }
                }
            }
            precondition(!theme.light.background.isDark && theme.dark.background.isDark, theme.id)
        }
        precondition(Set(AppTheme.builtIns.map(\.id)).count == AppTheme.builtIns.count)

        // Colors nobody changed are Classic, with no theme made for them.
        func legacy(_ json: String) throws -> LegacyThemeColors {
            try decoder.decode(LegacyThemeColors.self, from: Data(json.utf8))
        }
        let untouched = try legacy(#"{"cueColor":"pink","timerStyle":{"warningSeconds":10,"normalColor":"green","warningColor":"yellow","overtimeColor":"red","countdownColor":"pink"}}"#)
        let blue = try legacy(#"{"cueColor":"blue","timerStyle":{"warningSeconds":30,"normalColor":"purple","warningColor":"yellow","overtimeColor":"red","countdownColor":"pink"}}"#)
        let green = try legacy(#"{"cueColor":"green"}"#)
        precondition(AppTheme.themes(keeping: untouched, cards: untouched).isEmpty)
        let empty = try legacy("{}")
        precondition(AppTheme.themes(keeping: empty, cards: nil).isEmpty)

        // Changed in either mode, they're kept, the teleprompter's first.
        let one = AppTheme.themes(keeping: blue, cards: blue)
        precondition(one.count == 1 && one[0].light.cue == ThemeColor(0x1462C4) && one[0].dark.cue == ThemeColor(0x4DA6FF))
        precondition(one[0].dark.normal == ThemeColor(0xB07CFF) && one[0].dark.overtime == AppTheme.classic.dark.overtime)
        precondition(AppTheme.themes(keeping: blue, cards: green).map(\.dark.cue) == [ThemeColor(0x4DA6FF), ThemeColor(0x19C332)])
        precondition(AppTheme.themes(keeping: untouched, cards: green).map(\.dark.cue) == [ThemeColor(0x19C332)])

        // The warning time survives losing its colors, and a watch app from
        // before themes can still read what it's sent.
        let style = try decoder.decode(TimerStyle.self, from: Data(#"{"warningSeconds":30,"normalColor":"purple"}"#.utf8))
        precondition(style.warningSeconds == 30)
        let sent = try JSONSerialization.jsonObject(with: encoder.encode(style)) as! [String: Any]
        precondition(sent["normalColor"] as? String == "green" && sent["countdownColor"] as? String == "pink")
        precondition(sent["warningColor"] as? String == "yellow" && sent["overtimeColor"] as? String == "red")
        let state = TeleprompterTimerState.running(since: Date(), duration: 5, style: style)
        let timer = try JSONSerialization.jsonObject(with: encoder.encode(state)) as! [String: Any]
        precondition(state.stage == .warning && timer["tint"] as? String == "yellow")
        let stages = try decoder.decode([TeleprompterTimerState.Stage].self, from: Data(#"["blue","red"]"#.utf8))
        precondition(stages == [.normal, .overtime])

        // A theme comes back as it was saved, and a font from a later version
        // doesn't lose it.
        let custom = AppTheme.builtIns[1].copy(named: "Mine")
        let saved = try decoder.decode(AppTheme.self, from: encoder.encode(custom))
        precondition(saved == custom)
        var previousSettings = try JSONSerialization.jsonObject(with: encoder.encode(custom)) as! [String: Any]
        for side in ["light", "dark"] {
            var colors = previousSettings[side] as! [String: Any]
            colors.removeValue(forKey: "sheetColor")
            colors.removeValue(forKey: "cardColor")
            previousSettings[side] = colors
        }
        let previousTheme = try decoder.decode(AppTheme.self, from: JSONSerialization.data(withJSONObject: previousSettings))
        precondition(previousTheme.id == custom.id && previousTheme.font == custom.font)
        for palette in [previousTheme.light, previousTheme.dark] {
            precondition(Set([palette.background, palette.sheet, palette.card]).count == 3)
        }
        let later = String(decoding: try encoder.encode(custom), as: UTF8.self).replacingOccurrences(of: "newYork", with: "future")
        let fromLater = try decoder.decode(AppTheme.self, from: Data(later.utf8))
        precondition(fromLater.font == .system && fromLater.light == custom.light)

        // Off its own background, a color moves only as far as it has to.
        precondition(ThemeColor(0xFF6ADF).readable(on: .black) == ThemeColor(0xFF6ADF))
        precondition(ThemeColor(0x0033CC).readable(on: .black).contrast(with: .black) >= ThemeColor.readableContrast)
        precondition(ThemeColor(0xFFE600).readable(on: .white).contrast(with: .white) >= ThemeColor.readableContrast)

        // As the app shows a theme: a built-in one is just as it is.
        for theme in AppTheme.builtIns {
            precondition(theme.shown(in: .light) == theme.light && theme.shown(in: .dark) == theme.dark, theme.id)
        }
        // Text that's hard to read is moved until it isn't, and cue and timer
        // colors stay as they were picked.
        var faint = AppTheme.classic.copy(named: "Faint")
        faint.light.text = ThemeColor(0xE0DDD8)
        faint.light.secondaryText = ThemeColor(0xEAE7E2)
        faint.light.cue = ThemeColor(0xF0E0F0)
        let shownFaint = faint.shown(in: .light)
        for color in [shownFaint.text, shownFaint.secondaryText] {
            precondition(color.contrast(with: shownFaint.background) >= ThemeColor.readableContrast)
            precondition(color.contrast(with: shownFaint.card) >= ThemeColor.readableContrast)
            precondition(color.contrast(with: shownFaint.sheet) >= ThemeColor.readableContrast)
        }
        precondition(shownFaint.background == faint.light.background && shownFaint.cue == faint.light.cue)
        // A background on the wrong side gives way to Classic's.
        var backwards = AppTheme.classic.copy(named: "Backwards")
        backwards.light.background = ThemeColor(0x101010)
        backwards.dark.background = ThemeColor(0xF0F0F0)
        precondition(backwards.shown(in: .light) == .classicLight && backwards.shown(in: .dark) == .classicDark)

        // Every font is there, and italic leans without changing its weight.
        func trait(_ key: CFString, of font: UIFont) -> Double {
            ((CTFontCopyTraits(font as CTFont) as NSDictionary)[key] as? NSNumber)?.doubleValue ?? 0
        }
        for font in ThemeFont.allCases {
            for style in [EmphasisStyle(), .bold] {
                let upright = font.script(ofSize: 28, style: style)
                let italic = font.script(ofSize: 28, style: style.union(.italic))
                precondition(trait(kCTFontSlantTrait, of: italic) > 0 || CTFontGetMatrix(italic as CTFont).c > 0, font.rawValue)
                precondition(abs(trait(kCTFontWeightTrait, of: italic) - trait(kCTFontWeightTrait, of: upright)) < 0.01, font.rawValue)
                precondition(font == .system || upright.fontName != ThemeFont.system.script(ofSize: 28, style: style).fontName, font.rawValue)
            }
            precondition(trait(kCTFontWeightTrait, of: font.script(ofSize: 28, style: .bold)) > trait(kCTFontWeightTrait, of: font.script(ofSize: 28)), font.rawValue)
        }
        print("Theme tests passed")
    }
}
