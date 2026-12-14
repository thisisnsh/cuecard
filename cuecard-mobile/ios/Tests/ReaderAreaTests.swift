import CoreGraphics

/// Runs against the production margins and reading line without a simulator.
/// See README.md for the commands.
@main
struct ReaderAreaTests {
    static let height: CGFloat = 700
    static let fade: CGFloat = 72
    static let line: CGFloat = 34

    static func area(side: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0, in height: CGFloat = height) -> ReaderArea {
        ReaderArea(bounds: CGRect(x: 24, y: 0, width: 342, height: height - fade),
                   minimum: CGSize(width: 156, height: 110), side: side, topShare: top, bottomShare: bottom)
    }

    static func span(_ area: ReaderArea, height: CGFloat = height, flipped: Bool = false) -> ReadingSpan {
        ReadingSpan(area: area, height: height, headerClearance: 28, fade: max(fade - area.bottom, 20),
                    lineHeight: line, isFlipped: flipped)
    }

    static func isClose(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.001 }

    static func main() {
        // With no margins, the reader is as it was before they existed.
        let full = span(area())
        precondition(full.highest == 28 && full.lowest == height - fade - line)
        precondition(isClose(full.unguided, height * 0.45))
        precondition(isClose(span(area(), flipped: true).unguided, height * 0.45))

        // Left and right move together, and stop at the least width.
        precondition(area().moving(.left, by: 30).rect == area().moving(.right, by: -30).rect)
        precondition(area().moving(.left, by: 900).rect.width == 156)
        precondition(area().moving(.left, by: -50).side == 0)

        // Top and bottom are apart, and stop short of each other.
        let top = area().moving(.top, by: 200)
        precondition(top.top == 200 && top.bottom == 0)
        let small = top.moving(.bottom, by: -900)
        precondition(small.top == 200 && small.rect.height == 110)
        precondition(small.moving(.top, by: 900) == small)

        // Saved shares come back the same, and hold on a much shorter screen.
        let again = area(top: small.topShare, bottom: small.bottomShare)
        precondition(isClose(again.top, small.top) && isClose(again.bottom, small.bottom))
        let sideways = area(top: small.topShare, bottom: small.bottomShare, in: 260)
        precondition(sideways.rect.height >= 110 && sideways.rect.maxY <= 260 - fade)
        // Less room than the least there should be: all of it is used.
        precondition(area(top: 0.5, bottom: 0.5, in: 150).rect.height == 78)

        // An edge pushes the guide along and lets it back.
        let saved: CGFloat = 250
        precondition(full.clamp(saved) == saved)
        precondition(span(area().moving(.top, by: 300)).clamp(saved) == 304)
        precondition(span(area().moving(.bottom, by: -450)).clamp(saved) == 628 - 450 - line)
        precondition(span(area().moving(.top, by: 100)).clamp(saved) == saved)
        // At the very top, where it starts out, it goes with the top edge.
        precondition(span(top).clamp(0) == 204)

        // However small, the whole line is inside, either way up.
        for flipped in [false, true] {
            for area in [small, top, area(top: 0.4, bottom: 0.4), area(bottom: 0.9), again] {
                let span = span(area, flipped: flipped)
                for line in [span.highest, span.lowest, span.unguided] {
                    let onScreen = flipped ? height - line - Self.line : line
                    precondition(onScreen >= area.rect.minY && onScreen + Self.line <= area.rect.maxY)
                }
            }
        }
        print("PASS: margins, their limits and shares, and the reading line between them")
    }
}
