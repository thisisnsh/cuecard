import Foundation

/// Represents the teleprompter content
/// Text is displayed as a continuous flow with word-by-word highlighting
struct TeleprompterContent {
    /// The full text content (with [cue] tags for styling)
    let fullText: String
    /// All words for highlighting, in reading order (cue words included)
    let words: [WordInfo]
    /// Every cue tag found in the text, for styling
    let cues: [CueMatch]
    /// Whether the text places any images
    let hasImages: Bool
    /// Whether the text marks any anchors to jump between
    let hasAnchors: Bool
}

/// Information about a single word for highlighting
struct WordInfo: Identifiable {
    let id = UUID()
    let text: String
    /// Whether the word belongs to a cue rather than the spoken script
    let isCue: Bool
}

/// A `[…]` cue tag located in a piece of text
struct CueMatch {
    /// The whole tag, brackets included
    let range: NSRange
    /// Just the cue text inside the tag; empty for a cue with nothing written in it yet
    let contentRange: NSRange
    let content: String
}

/// An `[image …]` tag located in a piece of text
struct ImageMatch {
    /// The whole tag, brackets included
    let range: NSRange
    /// The image's file name in the app's image store
    let name: String
}

/// A run of a single line: spoken text, a delivery cue, an image, or an anchor
enum CueSegment {
    case text(String)
    case cue(String)
    /// The image's file name
    case image(String)
    /// A spot the teleprompter can jump to. It takes no room of its own.
    case anchor
}

/// Parser for teleprompter scripts with `[…]` delivery cues
///
/// `[smile]` is the form to write: anything in brackets is a cue, except the
/// `[anchor]`, `[separator]` and `[image …]` tags. `[cue smile]` and
/// `[note smile]` are older spellings and mean exactly the same thing, so
/// scripts written before keep working; importing, exporting or opening the
/// app rewrites them to `[smile]`. A bare `[cue]` is a cue that says "cue",
/// the one Add Cue writes for the user to type over.
///
/// A tag only counts once its closing bracket is there — `[smi` is still
/// plain text, so nothing changes under the user mid-word. Cues can't span lines
/// for the same reason: a stray `[` shouldn't swallow the paragraphs after it.
///
/// Every cue is drawn in the one color from Settings. An older `[cue:green …]`
/// still parses, but the color name is ignored and dropped on the next import
/// or export.
///
/// `[image 3fa9….jpg]` places an image, named for its file in the app's image
/// store. The editor shows it as the image itself, and so does everything
/// that reads the script; where an image can't be drawn, it's left out.
///
/// `[anchor]` marks a spot the teleprompter can jump to, the way a link jumps
/// to an anchor on a web page. It isn't shown while reading, and cards
/// leave it out.
enum TeleprompterParser {

    /// Anything in brackets on one line, but for the tags that aren't cues
    private static let cuePattern =
        #"\[(?!(?i:anchor|separator)\]|image[ \t]+[A-Za-z0-9-]+\.[A-Za-z0-9]+\])([^\]\n]*)\]"#

    private static let cueRegex = try! NSRegularExpression(pattern: cuePattern, options: [])

    /// The `cue ` / `note ` an older cue opens with, with its optional legacy
    /// `:color`. A bare `cue` or `note` is the cue's text, not a prefix.
    private static let legacyPrefixRegex = try! NSRegularExpression(
        pattern: #"^(?:cue|note)(?::[A-Za-z]+(?:[ \t]+|$)|[ \t]+)"#, options: []
    )

    /// `[image name.ext]`. The name is kept to letters, digits and dashes, so
    /// it's always a plain file name and never a path.
    private static let imagePattern = #"\[image[ \t]+([A-Za-z0-9-]+\.[A-Za-z0-9]+)\]"#

    private static let imageRegex = try! NSRegularExpression(pattern: imagePattern, options: [])

    /// The tag that marks an anchor.
    static let anchorTag = "[anchor]"

    private static let anchorRegex = try! NSRegularExpression(
        pattern: #"\[anchor\]"#, options: [.caseInsensitive]
    )

    /// An anchor alone on its line, with the blank lines after it, so it can
    /// be moved onto the line it marks.
    private static let anchorLineRegex = try! NSRegularExpression(
        pattern: #"^[ \t]*((?:\[anchor\][ \t]*)+)\n+"#, options: [.caseInsensitive, .anchorsMatchLines]
    )

    /// Anchors with nothing after them to jump to.
    private static let trailingAnchorsRegex = try! NSRegularExpression(
        pattern: #"(?:\s*\[anchor\])+\s*$"#, options: [.caseInsensitive]
    )

    /// The tag for an image in the store.
    static func imageTag(name: String) -> String {
        "[image \(name)]"
    }

    /// What a cue opens with, and closes with. Typing `[` writes both at once,
    /// leaving the caret between them.
    static let cueTagPrefix = "["
    static let cueTagSuffix = "]"

    /// The tag typing `[` writes, for a cue that hasn't been written yet.
    static let emptyCueTag = cueTagPrefix + cueTagSuffix

    /// What Add Cue writes in a new cue, selected for the user to type over.
    static let placeholderCueText = "cue"

    /// Build the tag for a cue.
    static func cueTag(text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cueTagPrefix + trimmed + cueTagSuffix
    }

    /// Parse script content for teleprompter display
    static func parseNotes(_ notes: String) -> TeleprompterContent {
        // A script written as cards reads straight through, a card to a line.
        let cleanedNotes = attachingAnchors(in: cleanText(CueCards.removingSeparators(from: notes)))

        return TeleprompterContent(
            fullText: cleanedNotes,
            words: extractWords(from: cleanedNotes),
            cues: cueMatches(in: cleanedNotes),
            hasImages: !imageMatches(in: cleanedNotes).isEmpty,
            hasAnchors: !anchorRanges(in: cleanedNotes).isEmpty
        )
    }

    /// An anchor written on a line of its own moved onto the start of the
    /// line after it, so it doesn't leave a blank line behind when reading.
    /// Anchors at the very end mark nothing and are dropped.
    private static func attachingAnchors(in text: String) -> String {
        let attached = anchorLineRegex.stringByReplacingMatches(
            in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "$1"
        )
        return trailingAnchorsRegex.stringByReplacingMatches(
            in: attached, options: [], range: NSRange(location: 0, length: (attached as NSString).length),
            withTemplate: ""
        )
    }

    /// Clean text for display
    private static func cleanText(_ text: String) -> String {
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Rewrite every cue tag into the canonical `[…]` spelling, and every
    /// card separator into `[separator]`.
    ///
    /// Used at the file boundary, so a script that leaves the app carries the
    /// current syntax and one that arrives is brought up to it.
    static func normalizingTags(in text: String) -> String {
        let result = NSMutableString(string: CueCards.normalizingSeparators(in: text))

        // Back to front, so replacing a tag doesn't shift the ones still to come.
        for match in cueMatches(in: result as String).reversed() {
            let tag = cueTag(text: match.content)
            // A cue that says "anchor" would come back as an anchor, so it
            // keeps the spelling it has.
            guard cueMatches(in: tag).count == 1 else { continue }
            result.replaceCharacters(in: match.range, with: tag)
        }

        return result as String
    }

    /// Find every cue tag in the text, in order
    static func cueMatches(in text: String) -> [CueMatch] {
        let nsText = text as NSString
        let matches = cueRegex.matches(
            in: text,
            options: [],
            range: NSRange(location: 0, length: nsText.length)
        )

        return matches.map { match in
            // An older `[cue …]` keeps its prefix as tag syntax, outside the text.
            var contentRange = match.range(at: 1)
            if let prefix = legacyPrefixRegex.firstMatch(in: text, options: [], range: contentRange) {
                contentRange = NSRange(location: NSMaxRange(prefix.range),
                                       length: NSMaxRange(contentRange) - NSMaxRange(prefix.range))
            }

            return CueMatch(
                range: match.range,
                contentRange: contentRange,
                content: nsText.substring(with: contentRange)
            )
        }
    }

    /// Find every image tag in the text, in order. One written inside a cue
    /// belongs to the cue's text.
    static func imageMatches(in text: String) -> [ImageMatch] {
        let nsText = text as NSString
        let cues = cueMatches(in: text).map(\.range)
        return imageRegex
            .matches(in: text, options: [], range: NSRange(location: 0, length: nsText.length))
            .filter { match in !cues.contains { NSIntersectionRange($0, match.range).length > 0 } }
            .map { ImageMatch(range: $0.range, name: nsText.substring(with: $0.range(at: 1))) }
    }

    /// The names of the images the text places, each once.
    static func imageNames(in text: String) -> Set<String> {
        Set(imageMatches(in: text).map(\.name))
    }

    /// The text with its image tags taken out, for a preview or a search.
    static func removingImages(from text: String) -> String {
        let result = NSMutableString(string: text)
        for match in imageMatches(in: text).reversed() {
            result.replaceCharacters(in: match.range, with: "")
        }
        return result as String
    }

    /// The text with its cues taken out, leaving only the words read aloud.
    static func removingCues(from text: String) -> String {
        let result = NSMutableString(string: text)
        for match in cueMatches(in: text).reversed() {
            result.replaceCharacters(in: match.range, with: "")
        }
        return result as String
    }

    /// Every anchor tag in the text, in order. One written inside a cue
    /// belongs to the cue's text.
    static func anchorRanges(in text: String) -> [NSRange] {
        let cues = cueMatches(in: text).map(\.range)
        return anchorRegex
            .matches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))
            .map(\.range)
            .filter { range in !cues.contains { NSIntersectionRange($0, range).length > 0 } }
    }

    /// The text with its anchor tags taken out, for a preview or a search.
    static func removingAnchors(from text: String) -> String {
        let result = NSMutableString(string: text)
        for range in anchorRanges(in: text).reversed() {
            result.replaceCharacters(in: range, with: "")
        }
        return result as String
    }

    /// The cue tag the caret is sitting inside, if it is inside one.
    ///
    /// A caret resting against either bracket counts as outside: that's a spot a
    /// new cue can legitimately go, and cues don't nest.
    static func cueTag(containing location: Int, in text: String) -> CueMatch? {
        cueMatches(in: text).first {
            $0.range.location < location && location < NSMaxRange($0.range)
        }
    }

    /// Split a single line into spoken text, cue, image and anchor runs.
    ///
    /// Shared by the teleprompter and the PiP overlay so both render cues identically.
    static func segments(in line: String) -> [CueSegment] {
        let nsLine = line as NSString
        let tags = (cueMatches(in: line).map { ($0.range, CueSegment.cue($0.content)) }
            + imageMatches(in: line).map { ($0.range, CueSegment.image($0.name)) }
            + anchorRanges(in: line).map { ($0, CueSegment.anchor) })
            .sorted { $0.0.location < $1.0.location }

        if tags.isEmpty {
            return [.text(line)]
        }

        var segments: [CueSegment] = []
        var lastEnd = 0

        for (range, tag) in tags {
            // Text before the tag
            if range.location > lastEnd {
                let before = nsLine
                    .substring(with: NSRange(location: lastEnd, length: range.location - lastEnd))
                    .trimmingCharacters(in: .whitespaces)
                if !before.isEmpty {
                    segments.append(.text(before))
                }
            }

            segments.append(tag)
            lastEnd = NSMaxRange(range)
        }

        // Text after the last cue
        if lastEnd < nsLine.length {
            let after = nsLine
                .substring(from: lastEnd)
                .trimmingCharacters(in: .whitespaces)
            if !after.isEmpty {
                segments.append(.text(after))
            }
        }

        return segments
    }

    /// Extract words in reading order, tagging the ones that belong to a cue.
    ///
    /// Cue words are counted too, matching what the teleprompter lays out, so word
    /// indices line up with the highlighting.
    private static func extractWords(from text: String) -> [WordInfo] {
        var words: [WordInfo] = []

        for line in text.components(separatedBy: "\n") where !line.isEmpty {
            for segment in segments(in: line) {
                switch segment {
                case .cue(let cueText):
                    for word in cueText.split(whereSeparator: \.isWhitespace) {
                        words.append(WordInfo(text: String(word), isCue: true))
                    }
                case .text(let textContent):
                    for word in RichText.plain(textContent).split(whereSeparator: \.isWhitespace) {
                        words.append(WordInfo(text: String(word), isCue: false))
                    }
                case .image, .anchor:
                    break
                }
            }
        }

        return words
    }

    /// Format time as mm:ss string
    static func formatTime(_ seconds: Int) -> String {
        let isNegative = seconds < 0
        let absSeconds = abs(seconds)
        let minutes = absSeconds / 60
        let secs = absSeconds % 60
        let formatted = String(format: "%02d:%02d", minutes, secs)
        return isNegative ? "-\(formatted)" : formatted
    }

    /// Calculate word index based on elapsed time and words per minute
    static func calculateCurrentWordIndex(
        elapsedTime: Double,
        totalWords: Int,
        wordsPerMinute: Double
    ) -> Int {
        let wordsPerSecond = wordsPerMinute / 60.0
        let wordIndex = Int(elapsedTime * wordsPerSecond)
        return max(0, min(wordIndex, totalWords - 1))
    }

    /// Calculate line index based on elapsed time and lines per minute
    static func calculateCurrentLineIndex(
        elapsedTime: Double,
        totalLines: Int,
        linesPerMinute: Double
    ) -> Int {
        let linesPerSecond = linesPerMinute / 60.0
        let lineIndex = Int(elapsedTime * linesPerSecond)
        return max(0, min(lineIndex, totalLines - 1))
    }
}

// MARK: - Cue insertion

extension NSString {
    /// The text to splice in for a new cue at `location`, spaced so it doesn't
    /// collide with the words either side of it, and where in that text its
    /// placeholder is — to be selected, ready for the cue to be typed over it.
    func newCueInsertion(at location: Int) -> (text: String, placeholder: NSRange) {
        let placeholder = TeleprompterParser.placeholderCueText
        let insertion = spacedInsertion(of: TeleprompterParser.cueTag(text: placeholder), at: location)
        let start = insertion.tagOffset + (TeleprompterParser.cueTagPrefix as NSString).length
        return (insertion.text, NSRange(location: start, length: (placeholder as NSString).length))
    }

    /// The text to splice in for `tag` at `location`, spaced so it doesn't
    /// collide with the words either side of it, and how far into that text
    /// the tag starts.
    func spacedInsertion(of tag: String, at location: Int) -> (text: String, tagOffset: Int) {
        let previous = location > 0 ? substring(with: NSRange(location: location - 1, length: 1)) : ""
        let next = location < length ? substring(with: NSRange(location: location, length: 1)) : ""

        let needsLeadingSpace = !previous.isEmpty && previous.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
        let needsTrailingSpace = !next.isEmpty && next.rangeOfCharacter(from: .whitespacesAndNewlines) == nil

        let leading = needsLeadingSpace ? " " : ""
        return (leading + tag + (needsTrailingSpace ? " " : ""), (leading as NSString).length)
    }
}
