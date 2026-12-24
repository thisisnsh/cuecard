import Foundation

/// Runs against the production search code without a simulator.
/// See README.md for the commands.
@main
struct LibrarySearchTests {
    typealias Words = LibrarySearch.Words

    static func rank(_ query: String, title: String = "", _ content: String) -> LibrarySearch.Rank? {
        LibrarySearch(query).rank(title: Words(title), content: Words(content))
    }

    static func tier(_ query: String, _ content: String) -> LibrarySearch.Tier? {
        rank(query, content)?.tier
    }

    static func picked(_ query: String, _ text: String) -> [String] {
        LibrarySearch(query).matches(in: Words(text)).map { String(text[$0]) }
    }

    static func expect<T: Equatable>(_ actual: T, _ expected: T, line: Int = #line) {
        guard actual != expected else { return }
        print("FAIL line \(line):\n  got      \(actual)\n  expected \(expected)")
        failures += 1
    }

    static var failures = 0

    static func main() {
        // Every word together, whatever the punctuation, case and accents
        expect(tier("loud just", "Not too loud, just enough"), .exact)
        expect(tier("loud, just!", "LOUD\njust"), .exact)
        expect(tier("dont", "I don’t know"), .exact)
        expect(tier("well known cafe", "A well-known café."), .exact)
        expect(tier("C++", "use C++ now"), .exact)
        expect(tier("[", "a [pause]"), .exact)

        // Most of the words, in order and then in any order
        expect(tier("loud just", "loud and just"), .ordered)
        expect(tier("loud just enough", "loud and just"), .ordered)
        expect(tier("loud just", "just loud"), .anyOrder)
        expect(tier("one two three", "three two"), .anyOrder)

        // Parts of words
        expect(tier("loud ju", "loud, just"), .partial)
        expect(tier("ou", "loud"), .partial)
        expect(tier("今日は 皆", "今日は、皆さん"), .partial)

        // Too little in common
        expect(tier("loud just", "only loud here"), nil)
        expect(tier("i am loud", "in the same place"), nil)
        expect(tier("C++", "a cat"), nil)
        expect(tier("loud", ""), nil)

        // The best match first
        let far = "loud " + String(repeating: "and ", count: 50) + "just"
        let best = ["so loud, just so", "loud and just", far, "just be loud", "louder than justice"]
        let ranks = best.compactMap { rank("loud just", $0) }
        expect(ranks.count, best.count)
        expect(zip(ranks, ranks.dropFirst()).allSatisfy { $0 > $1 }, true)
        expect(rank("loud just", title: "Loud, just", "")! > rank("loud just", title: "Talk", "loud just")!, true)

        // What a result shows
        expect(picked("loud just", "Loud, just and louder"), ["Loud", "just"])
        expect(picked("caf", "Un Café"), ["Caf"])
        expect(picked("dont", "‘don’t’"), ["don’t"])
        let text = "just a start, then many other words that go on for some time until it is loud, just so"
        let start = LibrarySearch("loud just").bestMatch(in: Words(text))
        expect(start.map { text[$0...].hasPrefix("loud, just") }, true)

        precondition(failures == 0, "\(failures) failed")
        print("PASS: search tiers, order, and what a result shows")
    }
}
