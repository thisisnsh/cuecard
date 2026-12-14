import Foundation

/// What starts a new card as a deck is typed or pasted.
///
/// The raw value is persisted with the settings, so it has to stay stable.
enum CardSplit: String, Codable, CaseIterable, Identifiable {
    /// Only where the writer adds one.
    case manual
    case newLine
    case blankLine

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .manual: return String(localized: "Manually")
        case .newLine: return String(localized: "After New Line")
        case .blankLine: return String(localized: "After Blank Line")
        }
    }
}

/// Splitting text into cards.
extension CueCards {
    /// One card's worth of a longer text.
    struct Piece: Equatable {
        let text: String
        /// Where it was in the text it came from.
        let range: NSRange

        var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// Line breaks written one way, so they can be looked for.
    static func normalizingLineBreaks(in text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The text cut at its separators and at `breaks`, with the line breaks
    /// around each piece left out.
    static func pieces(of text: String, cutAt breaks: [NSRange]) -> [Piece] {
        let nsText = text as NSString
        let cuts = (separatorRanges(in: text) + breaks).sorted { $0.location < $1.location }
        var pieces: [Piece] = []
        var start = 0

        func add(upTo end: Int) {
            var range = NSRange(location: start, length: max(end - start, 0))
            func isNewline(_ index: Int) -> Bool {
                Unicode.Scalar(nsText.character(at: index)).map(CharacterSet.newlines.contains) ?? false
            }
            while range.length > 0, isNewline(range.location) {
                range.location += 1
                range.length -= 1
            }
            while range.length > 0, isNewline(NSMaxRange(range) - 1) { range.length -= 1 }
            pieces.append(Piece(text: nsText.substring(with: range), range: range))
        }

        for cut in cuts where cut.location >= start {
            add(upTo: cut.location)
            start = NSMaxRange(cut)
        }
        add(upTo: nsText.length)
        return pieces
    }

    /// Where `text` would be cut into cards, as the blank space each cut
    /// replaces. A line break at the end starts an empty card.
    static func breaks(in text: String, by split: CardSplit) -> [NSRange] {
        switch split {
        case .manual: return []
        case .newLine: return matches(of: lineBreakRegex, in: text)
        case .blankLine: return matches(of: blankLineRegex, in: text)
        }
    }

    /// The cuts an edit from `old` to `new` asks for: only those in what was
    /// just typed or pasted. The rest of the card stays as it was written.
    static func breaks(in new: String, editedFrom old: String, by split: CardSplit) -> [NSRange] {
        let edit = editedRange(from: old, to: new)
        return breaks(in: new, by: split).filter { cut in
            let added = NSIntersectionRange(cut, edit)
            return added.length > 0 && (new as NSString).substring(with: added).contains("\n")
        }
    }

    /// What's new in `new`: everything between the start and the end it
    /// shares with `old`.
    static func editedRange(from old: String, to new: String) -> NSRange {
        let a = old as NSString
        let b = new as NSString
        let shortest = min(a.length, b.length)
        var prefix = 0
        while prefix < shortest, a.character(at: prefix) == b.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < shortest - prefix,
              a.character(at: a.length - 1 - suffix) == b.character(at: b.length - 1 - suffix) { suffix += 1 }
        return NSRange(location: prefix, length: b.length - prefix - suffix)
    }

    /// A card cut in two at `location`, with the blank space there left out.
    /// A cue, image or anchor isn't cut but stays on the first card, and
    /// emphasis that runs across the cut is closed on one and opened on the other.
    static func splitting(_ card: String, at location: Int) -> (before: String, after: String) {
        let text = card as NSString
        var location = min(max(location, 0), text.length)
        let tags = tagRanges(in: card)
        if let tag = tags.first(where: { $0.location < location && location < NSMaxRange($0) }) {
            location = NSMaxRange(tag)
        }

        let emphases = RichText.emphases(in: card, skipping: tags).filter(\.isClosed)
        func isBlank(from start: Int, to end: Int) -> Bool {
            text.substring(with: NSRange(location: start, length: max(end - start, 0)))
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // With nothing to emphasize on one side, the markers stay with the words.
        // Innermost first, as stepping out of one can land at the edge of the next.
        for emphasis in emphases.sorted(by: { $0.range.length < $1.range.length })
        where emphasis.range.location < location && location < NSMaxRange(emphasis.range) {
            if isBlank(from: min(emphasis.content.location, location), to: location) || location <= emphasis.content.location {
                location = emphasis.range.location
            } else if location >= NSMaxRange(emphasis.content)
                        || isBlank(from: location, to: NSMaxRange(emphasis.content)) {
                location = NSMaxRange(emphasis.range)
            }
        }
        let across = emphases
            .filter { $0.range.location < location && location < NSMaxRange($0.range) }
            .sorted { $0.open.location < $1.open.location }

        var before = text.substring(to: location)
        var after = text.substring(from: location)
        while let last = before.last, last.isWhitespace { before.removeLast() }
        while let first = after.first, first.isWhitespace { after.removeFirst() }
        before += across.reversed().map { text.substring(with: $0.close!) }.joined()
        after = across.map { text.substring(with: $0.open) }.joined() + after
        return (before, after)
    }

    // MARK: - Finding where to cut

    private static let blankLineRegex = try! NSRegularExpression(pattern: #"\n[ \t]*\n\s*"#)
    private static let lineBreakRegex = try! NSRegularExpression(pattern: #"\n\s*"#)

    private static func matches(of regex: NSRegularExpression, in text: String) -> [NSRange] {
        regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    /// Cues, images and anchors: nothing is cut inside one.
    private static func tagRanges(in text: String) -> [NSRange] {
        TeleprompterParser.cueMatches(in: text).map(\.range)
            + TeleprompterParser.imageMatches(in: text).map(\.range)
            + TeleprompterParser.anchorRanges(in: text)
    }
}
