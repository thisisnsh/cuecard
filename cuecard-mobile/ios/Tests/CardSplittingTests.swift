import Foundation

/// Runs against the production splitting code without a simulator.
/// See README.md for the commands.
@main
struct CardSplittingTests {
    static func cards(_ text: String, _ split: CardSplit) -> [String] {
        CueCards.pieces(of: text, cutAt: CueCards.breaks(in: text, by: split)).map(\.text)
    }

    static func edit(_ old: String, _ new: String, _ split: CardSplit) -> [String] {
        CueCards.pieces(of: new, cutAt: CueCards.breaks(in: new, editedFrom: old, by: split)).map(\.text)
    }

    static func expect<T: Equatable>(_ actual: T, _ expected: T, line: Int = #line) {
        guard actual != expected else { return }
        print("FAIL line \(line):\n  got      \(actual)\n  expected \(expected)")
        failures += 1
    }

    static var failures = 0

    static func main() {
        // Lines
        expect(cards("a\nb\n\nc", .manual), ["a\nb\n\nc"])
        expect(cards("a\nb\n\nc", .blankLine), ["a\nb", "c"])
        expect(cards("a\nb\n \n\nc", .newLine), ["a", "b", "c"])
        expect(cards("a[separator]b", .manual), ["a", "b"])

        // Only what was just typed or pasted splits
        expect(edit("a\nb\nc", "a\nb\ncx", .newLine), ["a\nb\ncx"])
        expect(edit("a\n\nb", "a\n\n b", .blankLine), ["a\n\n b"])
        expect(edit("a\nb\nc", "a\nb\nc\n", .newLine), ["a\nb\nc", ""])
        expect(edit("a\n", "a\n\n", .blankLine), ["a", ""])
        expect(edit("ab", "a\nb", .newLine), ["a", "b"])
        expect(edit("a\nword\nb", "a\n\nb", .blankLine), ["a\n\nb"])

        // At the caret
        func at(_ text: String, _ marked: Int) -> [String] {
            let halves = CueCards.splitting(text, at: marked)
            return [halves.before, halves.after]
        }
        expect(at("Hello world", 5), ["Hello", "world"])
        expect(at("Hello world", 11), ["Hello world", ""])
        expect(at("Hello world", 0), ["", "Hello world"])
        expect(at("Say [big smile] now", 8), ["Say [big smile]", "now"])
        expect(at("*big words* now", 4), ["*big*", "*words* now"])
        expect(at("*big words* now", 1), ["", "*big words* now"])
        expect(at("*big words* now", 10), ["*big words*", "now"])
        expect(at("*_big words_*", 5), ["*_big_*", "*_words_*"])

        precondition(failures == 0, "\(failures) failed")
        print("PASS: splitting at new lines and blank lines, edits and the caret")
    }
}
