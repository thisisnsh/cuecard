import CoreGraphics

/// Where the script or the card is on a reader's screen, inside the margins
/// set with the ruler.
///
/// The left and right margins are one, so the words stay centred on the screen
/// and on a teleprompter's glass. The top and bottom each have their own, kept
/// as shares of the height, to mean the same on any screen either way up.
struct ReaderArea: Equatable {
    enum Edge: CaseIterable {
        case top, bottom, left, right
    }

    /// The whole room there is, with no margins.
    let bounds: CGRect
    /// The least the margins leave.
    let minimum: CGSize
    /// How far in from each side of `bounds`.
    private(set) var side: CGFloat
    private(set) var top: CGFloat
    private(set) var bottom: CGFloat

    /// Margins too big for this screen are held to what it has room for, the
    /// bottom one giving way first.
    init(bounds: CGRect, minimum: CGSize, side: CGFloat, topShare: CGFloat, bottomShare: CGFloat) {
        self.bounds = bounds
        self.minimum = CGSize(width: min(minimum.width, bounds.width), height: min(minimum.height, bounds.height))
        self.side = 0
        top = 0
        bottom = 0
        setSide(side)
        setTop(topShare * bounds.height)
        setBottom(bottomShare * bounds.height)
    }

    var rect: CGRect {
        CGRect(x: bounds.minX + side, y: bounds.minY + top,
               width: bounds.width - 2 * side, height: bounds.height - top - bottom)
    }

    /// The top and bottom margins as they're saved.
    var topShare: CGFloat { bounds.height > 0 ? top / bounds.height : 0 }
    var bottomShare: CGFloat { bounds.height > 0 ? bottom / bounds.height : 0 }

    /// With one edge dragged across or down the screen by `distance`. It stops
    /// at the edge of the room there is, and short of the edge across from it.
    func moving(_ edge: Edge, by distance: CGFloat) -> ReaderArea {
        var area = self
        switch edge {
        case .top: area.setTop(top + distance)
        case .bottom: area.setBottom(bottom - distance)
        case .left: area.setSide(side + distance)
        case .right: area.setSide(side - distance)
        }
        return area
    }

    private mutating func setSide(_ value: CGFloat) {
        side = min(max(value, 0), (bounds.width - minimum.width) / 2)
    }

    private mutating func setTop(_ value: CGFloat) {
        top = min(max(value, 0), bounds.height - minimum.height - bottom)
    }

    private mutating func setBottom(_ value: CGFloat) {
        bottom = min(max(value, 0), bounds.height - minimum.height - top)
    }
}

/// Where the teleprompter's reading line can be, between the top and bottom
/// margins. The margins push it along as they reach it, and where the reader
/// put it is kept, so it goes back as they're moved away.
///
/// Measured down the script's view, as the reading guide is. With the script
/// turned upside down that's up from the bottom of the screen.
struct ReadingSpan: Equatable {
    let highest: CGFloat
    let lowest: CGFloat
    /// Where the line goes with the guide off: just above the middle.
    let unguided: CGFloat

    /// Just above centre: high enough to leave the next few lines in view, low
    /// enough to read as the middle rather than the top.
    private static let unguidedShare: CGFloat = 0.45
    /// Between a margin's edge and the line nearest it.
    private static let gap: CGFloat = 4

    /// - Parameters:
    ///   - height: How tall the reader is, below its header.
    ///   - headerClearance: How far below the header the line has to stay.
    ///   - fade: How far the script fades out below the area.
    init(area: ReaderArea, height: CGFloat, headerClearance: CGFloat, fade: CGFloat,
         lineHeight: CGFloat, isFlipped: Bool) {
        let rect = area.rect
        let end: CGFloat
        let middle: CGFloat
        if isFlipped {
            highest = height - rect.maxY + Self.gap
            end = height - rect.minY
            let start = height - rect.maxY - fade
            middle = start + (end - start) * Self.unguidedShare
        } else {
            highest = max(headerClearance, rect.minY + Self.gap)
            end = rect.maxY
            middle = rect.minY + (rect.maxY + fade - rect.minY) * Self.unguidedShare
        }
        lowest = max(highest, end - lineHeight)
        unguided = min(max(middle, highest), lowest)
    }

    func clamp(_ line: CGFloat) -> CGFloat {
        min(max(line, highest), lowest)
    }
}
