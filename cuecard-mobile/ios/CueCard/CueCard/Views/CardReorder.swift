import SwiftUI
import UIKit

/// Moves cards by the handle at the top of each.
///
/// The drag is followed by the list itself rather than by the card's row, so
/// it carries on as the rows change places and scroll by. The card being
/// dragged follows the finger in a drawing of its own, over the list.
@MainActor @Observable
final class CardReorder: NSObject, UIGestureRecognizerDelegate {
    /// The card being dragged.
    private(set) var draggedID: UUID?
    /// Where the top of that card is, down the window.
    private(set) var top: CGFloat = 0

    /// Where a card is in the deck.
    @ObservationIgnored var index: (UUID) -> Int? = { _ in nil }
    @ObservationIgnored var count: () -> Int = { 0 }
    @ObservationIgnored var onBegan: () -> Void = {}
    /// Moves the card at the first place to the second.
    @ObservationIgnored var onMove: (Int, Int) -> Void = { _, _ in }
    @ObservationIgnored var onEnded: () -> Void = {}
    /// How much of the list's top and bottom is under something else.
    @ObservationIgnored var covered = (top: CGFloat(0), bottom: CGFloat(0))

    @ObservationIgnored private weak var list: UICollectionView?
    @ObservationIgnored private var recognizer: UILongPressGestureRecognizer?
    @ObservationIgnored private var displayLink: CADisplayLink?
    /// The card whose handle was touched.
    @ObservationIgnored private var touchedID: UUID?
    @ObservationIgnored private var finger: CGFloat = 0
    /// How far down the card the finger took hold of it.
    @ObservationIgnored private var grip: CGFloat = 0
    /// When the rows last changed, to let them settle before the next change.
    @ObservationIgnored private var lastChange: CFTimeInterval = 0

    /// The room a row keeps clear above its card.
    static let rowInset: CGFloat = 8
    /// How close to the edge of what's in view the list starts to scroll.
    private static let scrollZone: CGFloat = 70
    /// Points a second, with the finger right at the edge.
    private static let scrollSpeed: CGFloat = 700
    private static let settleTime: CFTimeInterval = 0.12

    /// Follow drags in the list a handle is in. Called by each handle.
    fileprivate func attach(to list: UICollectionView) {
        guard self.list !== list else { return }
        if let recognizer { self.list?.removeGestureRecognizer(recognizer) }
        // Takes hold right away, before the list can take it for a scroll.
        let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(dragged(_:)))
        recognizer.minimumPressDuration = 0
        recognizer.delegate = self
        list.addGestureRecognizer(recognizer)
        self.recognizer = recognizer
        self.list = list
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard draggedID == nil, let handle = touch.view as? CardHandleView else { return false }
        touchedID = handle.cardID
        return true
    }

    @objc private func dragged(_ gesture: UILongPressGestureRecognizer) {
        finger = gesture.location(in: nil).y
        switch gesture.state {
        case .began: begin()
        case .changed: top = finger - grip
        default: end()
        }
    }

    private func begin() {
        guard let touchedID, let place = index(touchedID), let row = frame(ofRow: place) else { return }
        grip = finger - row.minY - Self.rowInset
        top = finger - grip
        lastChange = CACurrentMediaTime()
        onBegan()
        withAnimation(.easeInOut(duration: 0.2)) { draggedID = touchedID }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    private func end() {
        displayLink?.invalidate()
        displayLink = nil
        touchedID = nil
        guard draggedID != nil else { return }
        withAnimation(.easeInOut(duration: 0.2)) { draggedID = nil }
        onEnded()
    }

    /// The list going away takes the drag with it.
    func cancel() { end() }

    @objc private func tick(_ link: CADisplayLink) {
        scroll(for: link.targetTimestamp - link.timestamp)
        changePlaces()
    }

    /// Scroll on toward cards out of view, faster nearer the edge.
    private func scroll(for duration: CFTimeInterval) {
        guard let list else { return }
        let bounds = list.convert(list.bounds, to: nil)
        let above = bounds.minY + covered.top + Self.scrollZone - finger
        let below = finger - (bounds.maxY - covered.bottom - Self.scrollZone)
        let reach = above > 0 ? -above : below > 0 ? below : 0
        guard reach != 0 else { return }

        let share = min(max(reach / Self.scrollZone, -1), 1)
        let lowest = -list.adjustedContentInset.top
        let highest = max(lowest, list.contentSize.height + list.adjustedContentInset.bottom - list.bounds.height)
        let offset = min(max(list.contentOffset.y + share * Self.scrollSpeed * duration, lowest), highest)
        guard offset != list.contentOffset.y else { return }
        list.contentOffset.y = offset
    }

    /// Put the card where it's been dragged to, once its middle is past the
    /// cards between. A tall card is only passed where the dragged one fits
    /// beyond it, so the two don't swap back and forth.
    private func changePlaces() {
        guard let draggedID, let place = index(draggedID), let row = frame(ofRow: place),
              CACurrentMediaTime() - lastChange > Self.settleTime else { return }
        let middle = finger - grip - Self.rowInset + row.height / 2

        var target = place
        while target + 1 < count(), let next = frame(ofRow: target + 1),
              middle > max(next.midY, next.maxY - row.height) { target += 1 }
        if target == place {
            while target > 0, let previous = frame(ofRow: target - 1),
                  middle < min(previous.midY, previous.minY + row.height) { target -= 1 }
        }
        guard target != place else { return }
        lastChange = CACurrentMediaTime()
        UISelectionFeedbackGenerator().selectionChanged()
        onMove(place, target)
    }

    /// Where a card's row is in the window. The cards are the list's first rows.
    private func frame(ofRow row: Int) -> CGRect? {
        guard let list, list.numberOfSections > 0, row >= 0, row < list.numberOfItems(inSection: 0),
              let attributes = list.layoutAttributesForItem(at: IndexPath(item: row, section: 0)) else { return nil }
        return list.convert(attributes.frame, to: nil)
    }
}

/// The handle at the top right of a card, to drag it somewhere else in the deck.
struct CardHandle: View {
    let cardID: UUID
    let reorder: CardReorder
    let color: Color

    static let size: CGFloat = 44

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: Self.size, height: Self.size)
            .overlay { TouchArea(cardID: cardID, reorder: reorder) }
            // VoiceOver has Move Up and Move Down on the card instead.
            .accessibilityHidden(true)
    }

    private struct TouchArea: UIViewRepresentable {
        let cardID: UUID
        let reorder: CardReorder

        func makeUIView(context: Context) -> CardHandleView {
            let view = CardHandleView()
            view.reorder = reorder
            view.cardID = cardID
            return view
        }

        func updateUIView(_ view: CardHandleView, context: Context) {
            view.cardID = cardID
        }
    }
}

/// What the list looks for under a touch, to tell a drag from a scroll.
private final class CardHandleView: UIView {
    var cardID: UUID?
    weak var reorder: CardReorder?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        var view = superview
        while let current = view {
            if let list = current as? UICollectionView {
                reorder?.attach(to: list)
                return
            }
            view = current.superview
        }
    }
}

/// Draws the card being dragged under the finger. A view of its own, so only
/// it is redrawn as the finger moves.
struct DraggedCard<Card: View>: View {
    let reorder: CardReorder
    @ViewBuilder let card: (UUID) -> Card

    var body: some View {
        GeometryReader { geometry in
            if let id = reorder.draggedID {
                card(id)
                    .shadow(color: .black.opacity(0.2), radius: 16, y: 6)
                    .offset(y: reorder.top - geometry.frame(in: .global).minY)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
