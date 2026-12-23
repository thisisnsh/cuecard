import Foundation
import NaturalLanguage
import PDFKit
import UIKit
import UniformTypeIdentifiers

extension UTType {
    /// A Word document, as Word has saved them since 2007. The older .doc
    /// can't be read.
    static let wordDocument = UTType(filenameExtension: "docx")
        ?? UTType(importedAs: "org.openxmlformats.wordprocessingml.document")
}

/// The words in a PDF or a Word document, as a script.
enum DocumentText {
    /// The document has no words in it, as a scan doesn't.
    struct NoText: Error {}
    /// It can't be read without its password.
    struct Locked: Error {}
    struct Unreadable: Error {}

    static func isDocument(_ url: URL) -> Bool {
        ["pdf", "docx"].contains(url.pathExtension.lowercased())
    }

    static func read(from url: URL) throws -> String {
        let text = url.pathExtension.lowercased() == "pdf" ? try pdf(at: url) : try word(at: url)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NoText() }
        return text
    }

    // MARK: - PDF

    private static func pdf(at url: URL) throws -> String {
        guard let document = PDFDocument(url: url) else { throw Unreadable() }
        guard !document.isLocked else { throw Locked() }
        let pages = (0..<document.pageCount).map { index in
            autoreleasepool { document.page(at: index).map(lines(on:)) ?? [] }
        }
        return paragraphs(ofPages: pages)
    }

    /// A line as it's set on the page.
    struct Line {
        let text: String
        let x: Double
        let width: Double
        /// Up from the bottom of the page.
        let y: Double
    }

    private static func lines(on page: PDFPage) -> [Line] {
        let all = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters))
        return (all?.selectionsByLine() ?? []).compactMap { line in
            let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let bounds = line.bounds(for: page)
            return Line(text: text, x: bounds.minX, width: bounds.width, y: bounds.minY)
        }
    }

    /// A PDF only knows lines, broken where they ran out of room. They're put
    /// back together into paragraphs, by where a new one shows on the page:
    /// more space above it, its first line set in, or a line before it that
    /// stops short.
    static func paragraphs(ofPages pages: [[Line]]) -> String {
        let pages = pages.map { page -> [Line] in
            var lines = page
            // The page's number, at its top or bottom.
            if let last = lines.last, isPageNumber(last.text) { lines.removeLast() }
            if let first = lines.first, isPageNumber(first.text) { lines.removeFirst() }
            return lines
        }
        let widths = pages.joined().map(\.width).sorted(by: >)
        guard !widths.isEmpty else { return "" }
        // Past the few widest, which can be a title across two columns.
        let fullWidth = widths[widths.count / 10]
        let spacings = pages.flatMap { page in zip(page, page.dropFirst()).map { $0.y - $1.y } }
            .filter { $0 > 0 }.sorted()
        let spacing = spacings.isEmpty ? .infinity : spacings[spacings.count / 2]
        let language = NLLanguageRecognizer.dominantLanguage(
            for: pages.joined().prefix(60).map(\.text).joined(separator: " "))?.rawValue

        func startsParagraph(_ line: Line, after last: Line, onSamePage: Bool) -> Bool {
            if startsListItem(line.text) { return true }
            if onSamePage, last.y - line.y > spacing * 1.35 { return true }
            // Set in, but not so far that it's the next column.
            if onSamePage, last.y > line.y, (spacing * 0.5...spacing * 4).contains(line.x - last.x) { return true }
            if let end = last.text.last, hyphens.contains(end) { return false }
            if last.width < fullWidth * 0.7 { return true }
            // Room was left for the next word, so the line was ended there.
            // Measured roughly, so only where a sentence ends too.
            let word = line.text.prefix { !$0.isWhitespace }.count + 1
            let wordWidth = line.width * Double(word) / Double(line.text.count)
            return last.width + wordWidth < fullWidth && endsSentence(last.text)
        }

        var paragraphs: [String] = []
        var last: Line?
        for page in pages {
            for (index, line) in page.enumerated() {
                if let last, let current = paragraphs.last,
                   !startsParagraph(line, after: last, onSamePage: index > 0) {
                    paragraphs[paragraphs.count - 1] = join(current, line.text, language: language)
                } else {
                    paragraphs.append(line.text)
                }
                last = line
            }
        }
        return paragraphs.joined(separator: "\n\n")
    }

    /// Written, typeset, and only shown where a word breaks.
    private static let hyphens: Set<Character> = ["-", "\u{2010}", "\u{AD}"]

    private static func endsSentence(_ text: String) -> Bool {
        let end = text.last { !"\"'”’»)]".contains($0) }
        return end.map { ".!?:…。！？".contains($0) } ?? false
    }

    private static func isPageNumber(_ line: String) -> Bool {
        line.count <= 4 && line.allSatisfy(\.isNumber)
    }

    private static func startsListItem(_ line: String) -> Bool {
        line.range(of: #"^([•◦▪‣●○–-]\s|\d{1,3}[.)]\s)"#, options: .regularExpression) != nil
    }

    /// Two lines of a paragraph as one. A word split over the break with a
    /// hyphen is made whole if that makes a word; a hyphen of its own stays.
    private static func join(_ first: String, _ second: String, language: String?) -> String {
        guard let last = first.last, let next = second.first else { return first + second }
        if hyphens.contains(last) {
            let start = first.dropLast()
            guard start.last?.isLetter == true, next.isLowercase else { return first + second }
            let word = String(start.reversed().prefix { $0.isLetter }.reversed()) + second.prefix { $0.isLetter }
            return last == "\u{AD}" || isWord(word, language: language) ? start + second : first + second
        }
        // Chinese and Japanese run on without a space.
        return isIdeographic(last) && isIdeographic(next) ? first + second : first + " " + second
    }

    private static func isWord(_ word: String, language: String?) -> Bool {
        guard let language,
              let known = UITextChecker.availableLanguages.first(where: { $0.hasPrefix(language) }) else { return true }
        let range = NSRange(location: 0, length: (word as NSString).length)
        return UITextChecker().rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false,
                                                     language: known).location == NSNotFound
    }

    private static func isIdeographic(_ character: Character) -> Bool {
        character.unicodeScalars.contains { (0x3000...0x9FFF).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
    }

    // MARK: - Word

    /// A .docx is a ZIP of XML, with the words in `word/document.xml`.
    private static func word(at url: URL) throws -> String {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        // One with a password isn't a ZIP at all, but an older kind of file.
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw Locked() }
        guard let entry = try ZipArchive.entries(in: data).first(where: { $0.path == "word/document.xml" })
        else { throw Unreadable() }
        return try wordText(inXML: ZipArchive.contents(of: entry, in: data))
    }

    static func wordText(inXML xml: Data) throws -> String {
        let reader = WordReader()
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse() else { throw Unreadable() }
        return ScriptFile.markdown(from: reader.pieces)
    }

    /// Goes through a Word document's XML for its words, each paragraph on a
    /// line of its own, with what's bold and italic.
    private final class WordReader: NSObject, XMLParserDelegate {
        private(set) var pieces: [(text: String, style: EmphasisStyle)] = []
        private var style = EmphasisStyle()
        private var isInRun = false
        private var isInText = false
        /// How deep it is in something left out: an earlier version of what's
        /// written, or a copy of it for older apps.
        private var skipped = 0

        private static let leftOut: Set<String> = ["del", "moveFrom", "rPrChange", "pPrChange", "Fallback"]

        private func add(_ text: String, style: EmphasisStyle = EmphasisStyle()) {
            if let last = pieces.last, last.style == style {
                pieces[pieces.count - 1].text += text
            } else {
                pieces.append((text, style))
            }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String]) {
            if skipped > 0 || Self.leftOut.contains(name) {
                skipped += 1
                return
            }
            guard namespaceURI?.contains("wordprocessingml") == true else { return }
            switch name {
            case "r":
                isInRun = true
                style = EmphasisStyle()
            case "b" where isInRun && isOn(attributes):
                style.insert(.bold)
            case "i" where isInRun && isOn(attributes):
                style.insert(.italic)
            case "t":
                isInText = true
            case "tab" where isInRun:
                add(" ", style: style)
            case "br" where isInRun, "cr" where isInRun:
                add("\n", style: style)
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if skipped > 0 {
                skipped -= 1
                return
            }
            guard namespaceURI?.contains("wordprocessingml") == true else { return }
            switch name {
            case "r": isInRun = false
            case "t": isInText = false
            case "p": add("\n")
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if isInText, skipped == 0 { add(string, style: style) }
        }

        /// `<w:b/>` turns it on, and `<w:b w:val="0"/>` off.
        private func isOn(_ attributes: [String: String]) -> Bool {
            let value = attributes.first { $0.key == "val" || $0.key.hasSuffix(":val") }?.value
            return !["0", "false", "off"].contains(value ?? "1")
        }
    }
}
