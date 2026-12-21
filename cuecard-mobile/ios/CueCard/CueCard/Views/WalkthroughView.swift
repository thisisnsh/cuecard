import FirebaseAnalytics
import SwiftUI
import UIKit

/// The controls on one screen. UIKit markers also find buttons hosted in the
/// navigation bar, outside the SwiftUI layout that contains the tip.
@MainActor
final class Walkthrough {
    private let markers = NSHashTable<TipMarkerView>.weakObjects()

    fileprivate func register(_ marker: TipMarkerView) {
        markers.add(marker)
    }

    fileprivate func frame(for spot: WalkthroughSpot) -> CGRect? {
        markers.allObjects
            .filter { $0.spot == spot }
            .compactMap(\.visibleFrame)
            .max { $0.width * $0.height < $1.width * $1.height }
    }
}

extension View {
    func walkthroughSpot(_ spot: WalkthroughSpot, in walkthrough: Walkthrough?) -> some View {
        background {
            if let walkthrough {
                TipMarker(spot: spot, walkthrough: walkthrough)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    func walkthroughTips(_ catalog: WalkthroughCatalog, in walkthrough: Walkthrough,
                         available: Bool) -> some View {
        modifier(AutomaticTips(catalog: catalog, walkthrough: walkthrough, available: available))
    }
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

    var visibleFrame: CGRect? {
        guard let window, !bounds.isEmpty else { return nil }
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

    @AppStorage(WalkthroughProgress.automaticTipsKey) private var enabled = true
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var whatsNew = WhatsNewService.shared
    @State private var shownPage: HelpPage?
    @State private var currentTip: WalkthroughStep?

    private var eligiblePage: HelpPage? {
        available && enabled && scenePhase == .active && !whatsNew.isShowing ? catalog.page : nil
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if let eligiblePage, eligiblePage == shownPage, let currentTip {
                    TipOverlay(step: currentTip, walkthrough: walkthrough,
                               showsSettingsHint: currentTip.id == catalog.steps.first?.id,
                               next: WalkthroughProgress.shared.next(in: catalog, after: currentTip) != nil ? showNext : nil,
                               close: close)
                    .id(currentTip.id)
                    .onAppear {
                        if WalkthroughProgress.shared.didShow(currentTip, in: catalog) {
                            Analytics.logEvent("walkthrough_tip_shown", parameters: [
                                AnalyticsParameterScreenName: catalog.page.rawValue,
                                "tip": currentTip.spot.rawValue
                            ])
                        }
                    }
                }
            }
            .task(id: eligiblePage == nil ? nil : catalog) {
                guard let eligiblePage, shownPage != eligiblePage else { return }
                // Wait for the screen's own navigation or presentation to settle.
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled else { return }
                currentTip = WalkthroughProgress.shared.next(in: catalog)
                if currentTip != nil { shownPage = eligiblePage }
            }
            .onChange(of: eligiblePage) { _, page in
                if page != shownPage { currentTip = nil }
            }
            .onChange(of: catalog.steps.map(\.id)) { _, spots in
                if let currentTip, !spots.contains(currentTip.id) { self.currentTip = nil }
            }
            .onDisappear {
                shownPage = nil
                currentTip = nil
            }
    }

    private func showNext() {
        AnalyticsEvents.logButtonClick("walkthrough_next", screen: catalog.page.rawValue)
        currentTip = WalkthroughProgress.shared.next(in: catalog, after: currentTip)
    }

    private func close() {
        AnalyticsEvents.logButtonClick("walkthrough_close", screen: catalog.page.rawValue)
        currentTip = nil
    }
}

private struct TipOverlay: View {
    let step: WalkthroughStep
    let walkthrough: Walkthrough
    let showsSettingsHint: Bool
    let next: (() -> Void)?
    let close: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var target: CGRect?
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.frame(in: .global)
            let width = max(0, min(340, room.width - 28))
            let height = min(measuredHeight, max(0, room.height - 24))
            let anchor = target?.offsetBy(dx: -room.minX, dy: -room.minY)
            let pointsDown = anchor.map { $0.minY > room.height / 2 } ?? false
            let leading = min(max(14, (anchor?.midX ?? room.width / 2) - width / 2), room.width - width - 14)
            let preferredY = anchor.map { pointsDown ? $0.minY - height - 9 : $0.maxY + 9 } ?? 12
            let top = min(max(12, preferredY), max(12, room.height - height - 12))
            let isNearTarget = abs(top - preferredY) < 32

            card
                .frame(width: width)
                .frame(maxHeight: max(0, room.height - 24))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measuredHeight = $0 }
                .background {
                    if let anchor, isNearTarget {
                        let x = min(max(20, anchor.midX - leading), max(20, width - 20))
                        Rectangle()
                            .fill(AppColors.card(for: colorScheme))
                            .frame(width: 12, height: 12)
                            .rotationEffect(.degrees(45))
                            .position(x: x, y: pointsDown ? height : 0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .offset(x: leading, y: top)
                .opacity(measuredHeight > 0 ? 1 : 0)
        }
        .task {
            while !Task.isCancelled {
                let frame = walkthrough.frame(for: step.spot)
                if target != frame { target = frame }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .accessibilityAction(.escape, close)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "lightbulb")
                    .foregroundStyle(AppColors.green(for: colorScheme))
                    .accessibilityHidden(true)
                Text(verbatim: step.title)
                    .font(.theme(.headline))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Tip")
            }
            .padding(.leading, 16)
            ViewThatFits(in: .vertical) {
                explanation
                ScrollView { explanation }
            }
            if let next {
                Button(action: next) {
                    Text("Next Tip")
                        .font(.theme(.subheadline).weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppColors.green(for: colorScheme))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 16)
            } else {
                Spacer().frame(height: 14)
            }
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(AppColors.card(for: colorScheme))
                .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.16), radius: 12, y: 4)
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 8) {
            TipExplanation(step: step)
            if showsSettingsHint {
                Text("Manage and revisit tips in Settings → Tips.")
                    .font(.theme(.caption))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
        }
        .padding(.horizontal, 16)
    }
}

private struct TipExplanation: View {
    let step: WalkthroughStep
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: step.detail)
                .font(.theme(.subheadline))
            if !step.settings.isEmpty {
                let names = step.settings.map { String(localized: $0.title) }.formatted(.list(type: .and))
                Label("In Settings, look for \(names).", systemImage: "gearshape")
                    .font(.theme(.caption))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct WalkthroughTipsList: View {
    let catalog: WalkthroughCatalog
    @AppStorage(WalkthroughProgress.automaticTipsKey) private var enabled = true

    var body: some View {
        ThemedList {
            Section {
                Toggle("Show Tips Automatically", isOn: $enabled)
            }
            Section {
                ForEach(catalog.steps) { step in
                    NavigationLink {
                        ThemedList {
                            TipExplanation(step: step)
                                .padding(.vertical, 8)
                        }
                        .themedNavigationTitle(Text(verbatim: step.title))
                        .onAppear { WalkthroughProgress.shared.didShow(step, in: catalog) }
                    } label: {
                        Text(verbatim: step.title)
                    }
                }
            }
        }
        .themedNavigationTitle("Tips")
    }
}
