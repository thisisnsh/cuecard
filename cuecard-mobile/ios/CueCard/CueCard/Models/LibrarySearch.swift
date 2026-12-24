import Foundation

/// What's typed in the library's search, and how well a script matches it.
/// Punctuation, case and accents don't matter: "loud just" finds
/// "Loud, just".
struct LibrarySearch {
    /// How well a script matches, best first.
    enum Tier: Int {
        /// Every word, one after another.
        case exact
        /// Most of the words, in the order they were typed.
        case ordered
        /// Most of the words, in any order.
        case anyOrder
        /// Most of the words, some only as parts of longer ones.
        case partial
    }

    /// Greater is a better match.
    struct Rank: Comparable {
        let tier: Tier
        /// Breaks ties in a tier: how many words matched, how close together
        /// they come, how many were found at all, and how many in the title.
        fileprivate let scores: [Int]

        static func < (a: Rank, b: Rank) -> Bool {
            guard a.tier == b.tier else { return a.tier.rawValue > b.tier.rawValue }
            return a.scores.lexicographicallyPrecedes(b.scores)
        }
    }

    /// A text split into its words, to be searched again and again.
    struct Words {
        struct Word {
            /// In lowercase, without accents or apostrophes.
            let text: String
            /// Where it is in the text, without any quotes around it.
            let range: Range<String.Index>
        }

        let source: String
        let words: [Word]
        /// Each different word once, to look for parts of words in.
        fileprivate let vocabulary: String

        init(_ source: String) {
            self.source = source
            words = Self.split(source)
            vocabulary = Set(words.map(\.text)).joined(separator: " ")
        }

        private static let apostrophes: Set<Character> = ["'", "’", "‘", "ʼ"]

        /// Splits at spaces and punctuation, but not at an apostrophe, so
        /// "don't" is one word however it's written.
        private static func split(_ text: String) -> [Word] {
            var words: [Word] = []
            var letters = ""
            var start = text.startIndex
            var end = text.startIndex
            func finish() {
                if !letters.isEmpty { words.append(Word(text: fold(letters), range: start..<end)) }
                letters = ""
            }
            var index = text.startIndex
            while index < text.endIndex {
                let character = text[index]
                let next = text.index(after: index)
                if apostrophes.contains(character) {
                    // Left out, wherever it is.
                } else if character.isWhitespace || character.isPunctuation {
                    finish()
                } else {
                    if letters.isEmpty { start = index }
                    letters.append(character)
                    end = next
                }
                index = next
            }
            finish()
            return words
        }

        private static func fold(_ word: String) -> String {
            word.utf8.allSatisfy { $0 < 0x80 }
                ? word.lowercased()
                : word.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
        }
    }

    let query: String
    /// Every word typed, in order.
    private let words: [String]
    /// The place of each different word among them.
    private let places: [String: Int]

    init(_ query: String) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        words = Words(query).words.map(\.text)
        places = Dictionary(words.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var isEmpty: Bool { query.isEmpty }

    /// More than half.
    private static func most(of count: Int) -> Int { count / 2 + 1 }

    // MARK: - Ranking

    /// How well a script matches, or nil if it doesn't.
    func rank(title: Words, content: Words) -> Rank? {
        // Only punctuation, which is looked for as it is.
        guard !words.isEmpty else {
            guard !query.isEmpty else { return nil }
            let inTitle = title.source.contains(query)
            guard inTitle || content.source.contains(query) else { return nil }
            return Rank(tier: .exact, scores: [inTitle ? 1 : 0])
        }

        let all = title.words + content.words
        let whole = all.indices.compactMap { index in places[all[index].text].map { Hit(index: index, place: $0) } }
        let found = Set(whole.map(\.place))
        let titleCount = Set(title.words.compactMap { places[$0.text] }).count

        if found.count == places.count, phrase(in: title) != nil || phrase(in: content) != nil {
            // In the title before anywhere else.
            return Rank(tier: .exact, scores: [phrase(in: title) != nil ? 1 : 0])
        }
        let inOrder = longestRun(of: whole)
        if inOrder >= Self.most(of: words.count) {
            return Rank(tier: .ordered, scores: [inOrder, closest(whole)?.count ?? 0, found.count, titleCount])
        }
        if found.count >= Self.most(of: places.count) {
            return Rank(tier: .anyOrder, scores: [found.count, closest(whole)?.count ?? 0, titleCount])
        }

        let parts = places.filter { word, place in
            !found.contains(place) && canBePart(word)
                && (title.vocabulary.contains(word) || content.vocabulary.contains(word))
        }
        let matched = found.count + parts.count
        guard matched >= Self.most(of: places.count) else { return nil }
        let close = places.count == 1 ? 1 : closest(hits(in: all, parts: parts))?.count ?? 0
        let titleParts = parts.filter { title.vocabulary.contains($0.key) }.count
        return Rank(tier: .partial, scores: [matched, close, found.count, titleCount + titleParts])
    }

    /// A word of the search found in a text.
    private struct Hit {
        /// Which of the text's words.
        let index: Int
        /// Which of the search's words.
        let place: Int
    }

    /// One or two letters are part of nearly every script, so among other
    /// words they only count whole. The last word may still be being typed.
    /// Chinese and Japanese words are that short, and aren't kept apart.
    private func canBePart(_ word: String) -> Bool {
        words.count == 1 || word == words.last || word.count > 2 || word.first?.isCased == false
    }

    /// Where the text has any of the search's words, or `parts` in longer ones.
    private func hits(in text: [Words.Word], parts: [String: Int]) -> [Hit] {
        text.indices.flatMap { index -> [Hit] in
            if let place = places[text[index].text] { return [Hit(index: index, place: place)] }
            return parts.filter { text[index].text.contains($0.key) }.map { Hit(index: index, place: $0.value) }
        }
    }

    /// Where every word comes one after another.
    private func phrase(in text: Words) -> Int? {
        guard text.words.count >= words.count else { return nil }
        return (0...(text.words.count - words.count)).first { start in
            words.indices.allSatisfy { text.words[start + $0].text == words[$0] }
        }
    }

    /// The most of the search's words found in the order they were typed,
    /// whatever comes between them.
    private func longestRun(of hits: [Hit]) -> Int {
        let found = hits.map { words[$0.place] }
        var lengths = [Int](repeating: 0, count: words.count + 1)
        for word in found {
            var diagonal = 0
            for index in words.indices {
                let above = lengths[index + 1]
                lengths[index + 1] = words[index] == word ? diagonal + 1 : max(above, lengths[index])
                diagonal = above
            }
        }
        return lengths[words.count]
    }

    /// Where the most of the search's words come close together, and how many.
    private func closest(_ hits: [Hit]) -> (index: Int, count: Int)? {
        let reach = words.count * 3
        var best: (index: Int, count: Int)?
        for (offset, first) in hits.enumerated() {
            var places = Set<Int>()
            for hit in hits[offset...] {
                guard hit.index < first.index + reach else { break }
                places.insert(hit.place)
            }
            if places.count > best?.count ?? 0 { best = (first.index, places.count) }
            if places.count == self.places.count { break }
        }
        return best
    }

    // MARK: - Showing

    /// Where the best match starts in a text, or nil if it has none.
    func bestMatch(in text: Words) -> String.Index? {
        guard !words.isEmpty else { return query.isEmpty ? nil : text.source.range(of: query)?.lowerBound }
        if let start = phrase(in: text) { return text.words[start].range.lowerBound }
        return closest(hits(in: text.words, parts: partsMissing(from: text)))
            .map { text.words[$0.index].range.lowerBound }
    }

    /// The words, or parts of words, to pick out in a text.
    func matches(in text: Words) -> [Range<String.Index>] {
        guard !words.isEmpty else { return query.isEmpty ? [] : text.source.ranges(of: query) }
        let parts = partsMissing(from: text)
        return text.words.flatMap { word -> [Range<String.Index>] in
            if places[word.text] != nil { return [word.range] }
            return parts.keys.filter(word.text.contains).map { part in
                text.source.range(of: part, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                                  range: word.range, locale: .current) ?? word.range
            }
        }
    }

    /// The search's words a text only has as parts of others, if at all.
    private func partsMissing(from text: Words) -> [String: Int] {
        let found = Set(text.words.map(\.text))
        return places.filter { !found.contains($0.key) && canBePart($0.key) }
    }
}

/// The library's scripts split into words, kept while they don't change, so
/// each letter typed only compares them.
@MainActor
final class LibrarySearchIndex {
    private struct Entry {
        let title: String
        let content: String
        let titleWords: LibrarySearch.Words
        let contentWords: LibrarySearch.Words
        var query: String?
        var rank: LibrarySearch.Rank?
    }

    private var entries: [String: Entry] = [:]

    /// How well a script matches. `plain` makes its words out of its content.
    func rank(_ id: String, title: String, content: String, plain: (String) -> String,
              for search: LibrarySearch) -> LibrarySearch.Rank? {
        var entry: Entry
        if let known = entries[id], known.title == title, known.content == content {
            if known.query == search.query { return known.rank }
            entry = known
        } else {
            entry = Entry(title: title, content: content, titleWords: .init(title), contentWords: .init(plain(content)))
        }
        entry.query = search.query
        entry.rank = search.rank(title: entry.titleWords, content: entry.contentWords)
        entries[id] = entry
        return entry.rank
    }
}
