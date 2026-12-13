import Foundation

/// What the editor writes and the Play button opens: a script read as it
/// scrolls, or a deck of cards moved through one at a time.
///
/// The raw value is persisted with the settings, so it has to stay stable.
enum ScriptMode: String, Codable, CaseIterable, Identifiable {
    case teleprompter
    case cards

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .teleprompter: return String(localized: "Teleprompter")
        case .cards: return String(localized: "Cards")
        }
    }

    var systemImage: String {
        switch self {
        case .teleprompter: return "text.alignleft"
        case .cards: return "rectangle.stack"
        }
    }
}

/// How much of a card shows, and where it runs past its limit.
struct CardMeasure {
    /// Characters the card shows: its text and cues, without the tag syntax or
    /// the blank space around it.
    let length: Int
    /// From the first character past the limit to the end of the card.
    let overflow: NSRange?
}

/// Cards mode's `[separator]` tag, which ends one card and starts the next.
///
/// The editor shows each card on its own, and the tag is only written where
/// the deck is stored, imported and exported. The teleprompter reads a
/// separator as a line break.
enum CueCards {
    static let separatorTag = "[separator]"

    /// Characters a card holds before the editor marks the rest as too long.
    /// On the Lock Screen too, it's kept to what the Live Activity has room
    /// for; in the app alone a card has a whole screen.
    static func characterLimit(onLockScreen: Bool) -> Int {
        onLockScreen ? 120 : 280
    }

    private static let separatorRegex = try! NSRegularExpression(
        pattern: #"\[separator\]"#,
        options: [.caseInsensitive]
    )

    /// Every separator in the text, in order.
    static func separatorRanges(in text: String) -> [NSRange] {
        let length = (text as NSString).length
        return separatorRegex
            .matches(in: text, options: [], range: NSRange(location: 0, length: length))
            .map(\.range)
    }

    /// The stretches of text between separators, blank ones included.
    static func cardRanges(in text: String) -> [NSRange] {
        let length = (text as NSString).length
        var ranges: [NSRange] = []
        var start = 0
        for separator in separatorRanges(in: text) {
            ranges.append(NSRange(location: start, length: separator.location - start))
            start = NSMaxRange(separator)
        }
        ranges.append(NSRange(location: start, length: length - start))
        return ranges
    }

    /// The cards of a script, trimmed, with blank ones left out.
    static func cards(in text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let nsText = normalized as NSString
        return cardRanges(in: normalized)
            .map { nsText.substring(with: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// A separator in place of each blank line, so every paragraph is a
    /// card of its own. A blank line at the end leaves an empty card after.
    static func separatingParagraphs(in text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: #"\n[ \t]*\n\s*"#, with: "\n\(separatorTag)\n", options: .regularExpression)
    }

    /// Separators swapped for line breaks, for the teleprompter.
    static func removingSeparators(from text: String) -> String {
        let length = (text as NSString).length
        return separatorRegex.stringByReplacingMatches(
            in: text, options: [], range: NSRange(location: 0, length: length), withTemplate: "\n"
        )
    }

    /// Every separator written in the canonical lowercase spelling.
    static func normalizingSeparators(in text: String) -> String {
        let length = (text as NSString).length
        return separatorRegex.stringByReplacingMatches(
            in: text, options: [], range: NSRange(location: 0, length: length), withTemplate: separatorTag
        )
    }

    /// The character the editor holds an image in, where the script has its
    /// `[image …]` tag.
    static let imageCharacter = "\u{FFFC}"

    /// Count what a card shows against `limit`. Cue text counts, the `[`
    /// and `]` around it don't, nor do emphasis `markers`, and neither does
    /// blank space at either end. An image doesn't count, written as its tag
    /// or held in the editor as `imageCharacter`, and nor does an `[anchor]`.
    static func measure(_ card: NSRange, in text: NSString, cues: [CueMatch], markers: [NSRange] = [],
                        images: [NSRange] = [], anchors: [NSRange] = [], limit: Int) -> CardMeasure {
        var count = 0
        var solidCount = 0
        var overflowStart: Int?

        text.enumerateSubstrings(in: card, options: .byComposedCharacterSequences) { character, range, _, _ in
            guard let character, character != imageCharacter else { return }
            let isTagSyntax = cues.contains {
                NSLocationInRange(range.location, $0.range) && !NSLocationInRange(range.location, $0.contentRange)
            }
            if isTagSyntax || markers.contains(where: { NSLocationInRange(range.location, $0) })
                || images.contains(where: { NSLocationInRange(range.location, $0) })
                || anchors.contains(where: { NSLocationInRange(range.location, $0) }) { return }

            let isBlank = character.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if isBlank && count == 0 { return }
            count += 1
            guard !isBlank else { return }
            solidCount = count
            if count > limit && overflowStart == nil {
                overflowStart = range.location
            }
        }

        let overflow = overflowStart.map { NSRange(location: $0, length: NSMaxRange(card) - $0) }
        return CardMeasure(length: solidCount, overflow: overflow)
    }

    /// How much of a single card shows against `limit`.
    static func measure(card: String, limit: Int) -> CardMeasure {
        let nsText = card as NSString
        let cues = TeleprompterParser.cueMatches(in: card)
        return measure(NSRange(location: 0, length: nsText.length), in: nsText, cues: cues,
                       markers: RichText.markerRanges(in: card, skipping: cues.map(\.range)),
                       images: TeleprompterParser.imageMatches(in: card).map(\.range),
                       anchors: TeleprompterParser.anchorRanges(in: card), limit: limit)
    }

    /// The cards as the editor shows them: blank ones kept, so a card just
    /// added stays put, and the line breaks around each separator left out.
    static func editableCards(in text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let nsText = normalized as NSString
        return cardRanges(in: normalized)
            .map { nsText.substring(with: $0).trimmingCharacters(in: .newlines) }
    }

    /// The script for a deck, a separator on its own line between each card.
    /// A single blank card is no script at all.
    static func script(for cards: [String]) -> String {
        if cards.count == 1, cards[0].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "" }
        return cards.joined(separator: "\n\(separatorTag)\n")
    }

    /// A card as runs of text and cue, the way the app and the watch draw it,
    /// and the Lock Screen as plain text. Past `maxLength` characters the rest is cut, which only
    /// a card far over its limit ever reaches. An image is a run of its own,
    /// which counts as a character.
    static func runs(for card: String, maxLength: Int = .max) -> [CueCardRun] {
        var runs: [CueCardRun] = []
        var remaining = maxLength

        func append(_ text: String, isCue: Bool, style: EmphasisStyle = []) {
            guard remaining > 0, !text.isEmpty else { return }
            let piece = String(text.prefix(remaining))
            remaining -= piece.count
            if let last = runs.last, !last.isImage, last.isCue == isCue, last.style == style {
                runs[runs.count - 1].text += piece
            } else {
                runs.append(CueCardRun(text: piece, isCue: isCue, style: style))
            }
        }

        func appendImage() {
            guard remaining > 0 else { return }
            remaining -= 1
            runs.append(CueCardRun(text: "", isCue: false, isImage: true))
        }

        for (lineIndex, line) in card.components(separatedBy: "\n").enumerated() {
            if lineIndex > 0 { append("\n", isCue: false) }

            var isFirst = true
            for segment in TeleprompterParser.segments(in: line) {
                switch segment {
                case .text(let text):
                    guard !text.isEmpty else { continue }
                    if !isFirst { append(" ", isCue: false) }
                    for run in RichText.styled(text).runs {
                        append(run.text, isCue: false, style: run.style)
                    }
                case .cue(let cue):
                    let cue = cue.trimmingCharacters(in: .whitespaces)
                    guard !cue.isEmpty else { continue }
                    if !isFirst { append(" ", isCue: false) }
                    append(cue, isCue: true)
                case .image:
                    if !isFirst { append(" ", isCue: false) }
                    appendImage()
                case .anchor:
                    // Cards are turned, not jumped through.
                    continue
                }
                isFirst = false
            }
        }
        return runs
    }
}

/// A deck as Voice Control listens for it: the words of every card one after
/// another, without cues or images, which aren't said, and the card each
/// stretch of them came from.
struct SpokenDeck: Equatable {
    /// Every card's words, a blank line between cards.
    let text: String
    /// Where each card's words start in `text`, in UTF-16 units. A card with
    /// none starts where the next one does.
    private let starts: [Int]
    /// Where each card's last word ends, as Voice Control finds words, the
    /// same as its start when it has none.
    private let ends: [Int]

    init(cards: [String]) {
        var text = ""
        var starts: [Int] = []
        var ends: [Int] = []
        for (index, card) in cards.enumerated() {
            if index > 0 { text += "\n\n" }
            let words = CueCards.runs(for: card)
                .filter { !$0.isCue && !$0.isImage }
                .map(\.text)
                .joined()
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let start = (text as NSString).length
            starts.append(start)
            text += words
            ends.append(start + Self.endOfLastWord(in: words))
        }
        self.text = text
        self.starts = starts
        self.ends = ends
    }

    var count: Int { starts.count }

    /// Where the last word with a letter or number in it ends, or 0.
    private static func endOfLastWord(in text: String) -> Int {
        let string = text as NSString
        var end = 0
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length),
                                   options: [.byWords, .reverse]) { word, range, _, stop in
            guard let word, word.contains(where: { $0.isLetter || $0.isNumber }) else { return }
            end = NSMaxRange(range)
            stop.pointee = true
        }
        return end
    }

    /// Where reading picks up on a card: its first word. Past the last card,
    /// the end of the deck.
    func start(ofCard index: Int) -> Double {
        index < count ? Double(starts[index]) : Double((text as NSString).length)
    }

    /// How many of a card's words are still to be said once the voice
    /// reaches `character`, the start of the word it expects next.
    func wordsLeft(onCard index: Int, from character: Double) -> Int {
        guard index < count else { return 0 }
        let end = ends[index]
        let start = min(max(Int(character.rounded(.down)), starts[index]), end)
        var left = 0
        (text as NSString).enumerateSubstrings(in: NSRange(location: start, length: end - start),
                                               options: .byWords) { word, _, _, _ in
            if let word, word.contains(where: { $0.isLetter || $0.isNumber }) { left += 1 }
        }
        return left
    }

    /// The card to show once the voice reaches `character`, the start of the
    /// word it expects next. When every word of a card has been said, that's
    /// the card after it, even one with nothing to say, such as a picture:
    /// it stays up until the reader goes on. After the last word, it's the
    /// number of cards, which puts them all away.
    func card(at character: Double) -> Int {
        // The last card with any of its words before this character.
        guard let reached = ends.indices.last(where: { ends[$0] > starts[$0] && Double(starts[$0]) < character })
        else { return 0 }
        // Still on its words, or past their last one.
        return character < Double(ends[reached]) ? reached : reached + 1
    }
}
