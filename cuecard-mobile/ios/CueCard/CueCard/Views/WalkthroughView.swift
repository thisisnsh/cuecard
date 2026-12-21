import FirebaseAnalytics
import Observation
import SwiftUI
import UIKit

/// The controls on one screen. UIKit markers also find buttons hosted in the
/// navigation bar, outside the SwiftUI layout that contains the tip.
@MainActor @Observable
final class Walkthrough {
    private let markers = NSHashTable<TipMarkerView>.weakObjects()
    @ObservationIgnored fileprivate weak var canvas: UIView?
    @ObservationIgnored private var swiftUIFrames: [UUID: (spot: WalkthroughSpot, frame: CGRect)] = [:]
    private(set) var replayRequested = false

    func requestReplay() {
        replayRequested = true
    }

    fileprivate func consumeReplay() {
        replayRequested = false
    }

    fileprivate func report(_ frame: CGRect, for spot: WalkthroughSpot, id: UUID) {
        swiftUIFrames[id] = (spot, frame)
    }

    fileprivate func removeFrame(id: UUID) {
        swiftUIFrames.removeValue(forKey: id)
    }

    fileprivate func register(_ marker: TipMarkerView) {
        markers.add(marker)
    }

    fileprivate func anchor(for spot: WalkthroughSpot, in viewport: CGRect) -> CGRect? {
        // Toolbar controls can be outside the content safe area.
        let above: CGFloat = spot.isInTopBar ? 88 : 0
        let below: CGFloat = spot == .status ? 32 : 0
        let visible = CGRect(x: 0, y: -above, width: viewport.width, height: viewport.height + above + below)

        let frames = markers.allObjects.filter { $0.spot == spot }
        let localFrames = frames.compactMap { marker -> CGRect? in
            guard let canvas, let window = canvas.window, marker.window === window,
                  let frame = marker.visibleFrame(in: window) else { return nil }
            return canvas.convert(frame, from: window)
        }

        func bestFrame(in frames: [CGRect]) -> CGRect? {
            frames.map { $0.intersection(visible) }
                .filter { !$0.isNull && $0.width > 4 && $0.height > 4 }
                .max { first, second in
                    let firstArea = first.width * first.height
                    let secondArea = second.width * second.height
                    return firstArea == secondArea ? first.minY > second.minY : firstArea < secondArea
                }
        }

        // SwiftUI can lay out a control before its UIKit marker attaches to
        // the window. Use its geometry until the UIKit measurement is ready.
        let swiftUIFrames = self.swiftUIFrames.values.filter { $0.spot == spot }.map {
            $0.frame.offsetBy(dx: -viewport.minX, dy: -viewport.minY)
        }
        guard var anchor = bestFrame(in: localFrames) ?? bestFrame(in: swiftUIFrames) else { return nil }
        if spot.isContentArea { anchor.size.height = min(anchor.height, 44) }
        return anchor.integral
    }
}

extension View {
    @ViewBuilder
    func walkthroughSpot(_ spot: WalkthroughSpot, in walkthrough: Walkthrough?) -> some View {
        if let walkthrough {
            modifier(TipTarget(spot: spot, walkthrough: walkthrough))
        } else {
            self
        }
    }

    func walkthroughTips(_ catalog: WalkthroughCatalog, in walkthrough: Walkthrough,
                         available: Bool, isWriting: Bool = false, allowsAutomatic: Bool = true) -> some View {
        modifier(AutomaticTips(catalog: catalog, walkthrough: walkthrough, available: available,
                               isWriting: isWriting, allowsAutomatic: allowsAutomatic))
    }
}

private struct TipTarget: ViewModifier {
    let spot: WalkthroughSpot
    let walkthrough: Walkthrough
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .background {
                TipMarker(spot: spot, walkthrough: walkthrough)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                walkthrough.report($0, for: spot, id: id)
            }
            .onDisappear { walkthrough.removeFrame(id: id) }
    }
}

/// A UIKit view covering the same bounds as the SwiftUI overlay. Using it as
/// the coordinate space also works when a target lives in the navigation bar.
private struct TipCanvas: UIViewRepresentable {
    let walkthrough: Walkthrough

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        walkthrough.canvas = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

private struct TipMarker: UIViewRepresentable {
    let spot: WalkthroughSpot
    let walkthrough: Walkthrough

    func makeUIView(context: Context) -> TipMarkerView {
        let view = TipMarkerView()
        view.isUserInteractionEnabled = false
        walkthrough.register(view)
        return view
    }

    func updateUIView(_ view: TipMarkerView, context: Context) {
        view.spot = spot
    }
}

private final class TipMarkerView: UIView {
    var spot: WalkthroughSpot?

    func visibleFrame(in window: UIWindow) -> CGRect? {
        guard !bounds.isEmpty else { return nil }
        var frame = convert(bounds, to: window).intersection(window.bounds)
        for view in sequence(first: self as UIView, next: \.superview) {
            if view.isHidden || view.alpha < 0.05 { return nil }
            if view.clipsToBounds {
                frame = frame.intersection(view.convert(view.bounds, to: window))
            }
        }
        guard frame.width > 4, frame.height > 4 else { return nil }
        return frame.integral
    }
}

private struct AutomaticTips: ViewModifier {
    let catalog: WalkthroughCatalog
    let walkthrough: Walkthrough
    let available: Bool
    let isWriting: Bool
    let allowsAutomatic: Bool

    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var whatsNew = WhatsNewService.shared
    @State private var shownVisits: Set<Visit> = []
    /// Kept while a sheet, the keyboard or another app covers the screen,
    /// so its tips go on where they stopped once it's back.
    @State private var queues: [Visit: Queue] = [:]

    private struct Visit: Hashable {
        let page: HelpPage
        let isWriting: Bool
    }

    private struct Queue {
        var steps: [WalkthroughStep]
        var index = 0
    }

    private struct Presentation: Equatable {
        let visit: Visit
        let catalog: WalkthroughCatalog
        let replay: Bool
    }

    private var visit: Visit? {
        guard available, scenePhase != .background, !whatsNew.isShowing else { return nil }
        return Visit(page: catalog.page, isWriting: isWriting)
    }

    private var presentation: Presentation? {
        guard let visit else { return nil }
        if walkthrough.replayRequested { return Presentation(visit: visit, catalog: catalog, replay: true) }
        guard allowsAutomatic, !shownVisits.contains(visit) else { return nil }
        return Presentation(visit: visit, catalog: catalog, replay: false)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if let visit, let queue = queues[visit], queue.steps.indices.contains(queue.index) {
                    let step = queue.steps[queue.index]
                    GeometryReader { geometry in
                        ZStack(alignment: .topLeading) {
                            TipCanvas(walkthrough: walkthrough)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                            TipOverlay(step: step, walkthrough: walkthrough, viewport: geometry.frame(in: .global),
                                       number: queue.index + 1, count: queue.steps.count,
                                       previous: queue.index > 0 ? { showPrevious(in: visit) } : nil,
                                       next: queue.index + 1 < queue.steps.count ? { showNext(in: visit) } : nil,
                                       close: { close(visit) })
                                .id(step.id)
                                // Outside .id, onAppear runs only for the first tip;
                                // a task keyed on the tip also runs after Next or Previous.
                                .task(id: step.id) { didShow(step) }
                        }
                    }
                }
            }
            .task(id: presentation) {
                guard let presentation else { return }
                // Let navigation, the keyboard or a dismissing sheet finish.
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled else { return }
                let steps = presentation.replay ? catalog.steps : catalog.steps.filter { step in
                    step.spot.isOnCueBar == isWriting && !WalkthroughProgress.shared.hasSeen(step, in: catalog)
                }
                queues[presentation.visit] = Queue(steps: steps)
                shownVisits.insert(presentation.visit)
                if presentation.replay { walkthrough.consumeReplay() }
            }
            .onDisappear {
                shownVisits.removeAll()
                queues.removeAll()
            }
    }

    private func didShow(_ step: WalkthroughStep) {
        if WalkthroughProgress.shared.didShow(step, in: catalog) {
            Analytics.logEvent("walkthrough_tip_shown", parameters: [
                AnalyticsParameterScreenName: catalog.page.rawValue,
                "tip": step.spot.rawValue
            ])
        }
    }

    private func showPrevious(in visit: Visit) {
        AnalyticsEvents.logButtonClick("walkthrough_previous", screen: catalog.page.rawValue)
        queues[visit]?.index -= 1
    }

    private func showNext(in visit: Visit) {
        AnalyticsEvents.logButtonClick("walkthrough_next", screen: catalog.page.rawValue)
        queues[visit]?.index += 1
    }

    private func close(_ visit: Visit) {
        AnalyticsEvents.logButtonClick("walkthrough_close", screen: catalog.page.rawValue)
        queues[visit] = nil
    }
}

/// Positions the card using its actual SwiftUI layout size. Presentation does
/// not depend on a geometry callback or on finding a visible control.
private struct TipPlacement: Layout {
    private static let inset: CGFloat = 12
    private static let gap: CGFloat = 13
    static let arrowHeight: CGFloat = 10

    let room: CGSize
    let anchor: CGRect?

    private var above: CGFloat { min(room.height - Self.inset, (anchor?.minY ?? 0) - Self.gap) }
    private var below: CGFloat { max(Self.inset, (anchor?.maxY ?? 0) + Self.gap) }
    var pointsDown: Bool { anchor != nil && above > room.height - below }
    var maxHeight: CGFloat {
        anchor == nil ? max(0, room.height - 2 * Self.inset) : max(0, above - Self.inset, room.height - below - Self.inset)
    }
    private var width: CGFloat { max(0, min(288, room.width - 2 * Self.inset)) }
    private var leading: CGFloat {
        guard let anchor else { return Self.inset }
        return min(max(Self.inset, anchor.midX - width / 2), room.width - width - Self.inset)
    }
    var arrowX: CGFloat? {
        anchor.map { min(max(18, $0.midX - leading), width - 18) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        room
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let card = subviews.first else { return }
        let ideal = card.sizeThatFits(ProposedViewSize(width: width, height: nil))
        let height = min(ideal.height, maxHeight)
        var top = Self.inset
        if anchor != nil { top = pointsDown ? above - height : below }
        card.place(at: CGPoint(x: bounds.minX + leading, y: bounds.minY + top), anchor: .topLeading,
                   proposal: ProposedViewSize(width: width, height: height))
    }
}

private struct TipBubble: Shape {
    let arrowX: CGFloat?
    let pointsDown: Bool

    func path(in rect: CGRect) -> Path {
        var path = RoundedRectangle(cornerRadius: 18).path(in: rect)
        guard let arrowX else { return path }
        let edge = pointsDown ? rect.maxY : rect.minY
        let point = edge + (pointsDown ? TipPlacement.arrowHeight : -TipPlacement.arrowHeight)
        // Overlap the body by a point so the filled arrow and body share a seam.
        let base = edge + (pointsDown ? -1.0 : 1.0)
        let halfWidth: CGFloat = pointsDown ? 9 : -9
        path.move(to: CGPoint(x: arrowX - halfWidth, y: base))
        path.addLine(to: CGPoint(x: arrowX + halfWidth, y: base))
        path.addLine(to: CGPoint(x: arrowX, y: point))
        path.closeSubpath()
        return path
    }
}

private struct TipOverlay: View {
    let step: WalkthroughStep
    let walkthrough: Walkthrough
    let viewport: CGRect
    /// Which tip this is, of how many on this screen.
    let number: Int
    let count: Int
    let previous: (() -> Void)?
    let next: (() -> Void)?
    let close: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var target: CGRect?

    var body: some View {
        let position = TipPlacement(room: viewport.size, anchor: target)
        position {
            card
                .frame(maxWidth: .infinity)
                .background {
                    TipBubble(arrowX: position.arrowX, pointsDown: position.pointsDown)
                        .fill(AppColors.card(for: colorScheme))
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.20), radius: 9, y: 3)
                }
                .accessibilityAction(.escape, close)
        }
        .task(id: viewport) {
            while !Task.isCancelled {
                let anchor = walkthrough.anchor(for: step.spot, in: viewport)
                let position = TipPlacement(room: viewport.size, anchor: anchor)
                let frame = position.maxHeight >= 110 ? anchor : nil
                if target != frame { target = frame }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A long title wraps under itself, clear of the close button.
            Text(verbatim: step.title)
                .font(.theme(.headline))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 14)
                .padding(.leading, 16)
                .padding(.trailing, 48)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .vertical) {
                explanation
                ScrollView { explanation }
            }
            .padding(.top, 6)
            if count > 1 {
                // The count on the left, then the arrows on the right. Both
                // arrows stay, dimmed at either end, so neither moves.
                HStack(spacing: 0) {
                    Text(verbatim: "\(number)/\(count)")
                        .font(.theme(.caption).monospacedDigit())
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .accessibilityLabel(Text("Tip \(number) of \(count)"))
                    Spacer(minLength: 8)
                    arrow("chevron.left", label: "Previous Tip", action: previous)
                    arrow("chevron.right", label: "Next Tip", action: next)
                }
                .padding(.leading, 16)
                .padding(.trailing, 4)
            } else {
                Spacer().frame(height: 14)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .padding(.trailing, 4)
            .accessibilityLabel("Dismiss Tip")
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
    }

    private var explanation: some View {
        TipExplanation(step: step)
            .padding(.horizontal, 16)
    }

    private func arrow(_ symbol: String, label: LocalizedStringKey, action: (() -> Void)?) -> some View {
        Button {
            action?()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(AppColors.green(for: colorScheme))
        .disabled(action == nil)
        .opacity(action == nil ? 0.3 : 1)
        .accessibilityLabel(label)
    }
}

private struct TipExplanation: View {
    let step: WalkthroughStep
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: step.detail)
                .font(.theme(.subheadline))
            if !step.settings.isEmpty {
                let names = step.settings.map { String(localized: $0.title) }.formatted(.list(type: .and))
                Text("In Settings, look for \(names).")
                    .font(.theme(.caption))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
