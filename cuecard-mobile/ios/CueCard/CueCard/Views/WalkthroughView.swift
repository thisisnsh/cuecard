import Observation
import SwiftUI
import UIKit

// MARK: - Walkthrough

/// One screen's walkthrough, opened with its ?. The screen dims and everything
/// with something to say lights up: tap any of it to see what it does, or go
/// through it all. A step with settings leads to them, and the walkthrough
/// carries on from there once Settings closes.
///
/// When the screen has something new, and it's been opened there before, it
/// goes straight to what's new instead.
///
/// It's drawn in a window of its own, so it covers bars and sheets too. What
/// it lights up is found through the `walkthroughSpot(_:in:)` on each view.
@MainActor @Observable
final class Walkthrough {
    enum Stage: Equatable {
        /// Everything lit up, waiting for a tap.
        case overview
        case step(WalkthroughSpot)
    }

    /// Where a step sends people.
    enum Link {
        /// Settings, open at `settingsToShow`.
        case settings
        case help
    }

    /// The one showing, or waiting for Settings to close.
    private(set) static weak var current: Walkthrough?

    private(set) var steps: [WalkthroughStep] = []
    private(set) var stage: Stage?
    private(set) var isVisible = false
    /// Out of the way while Settings is open from it.
    private(set) var isPaused = false
    /// The steps with something new in them, and what that is.
    private(set) var newSteps: Set<WalkthroughSpot> = []
    private(set) var newFeatures: Set<WalkthroughSpot> = []
    /// Going through what's new, rather than everything.
    private(set) var showsOnlyNew = false
    /// Going from one step to the next, rather than looking one up.
    private(set) var isWalking = false
    /// What Settings opens at, from a step's link.
    private(set) var settingsToShow: [SettingsItem] = []

    /// Where everything lit up is, in the window.
    private(set) var frames: [WalkthroughSpot: CGRect] = [:]
    /// Where the step being shown is. None when it isn't on screen.
    private(set) var spotlight: CGRect?

    @ObservationIgnored private var page = ""
    @ObservationIgnored private var onLink: (Link) -> Void = { _ in }
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private let markers = NSHashTable<SpotMarkerView>.weakObjects()

    /// What's being explained now, for a screen that has to bring it into view.
    var spot: WalkthroughSpot? {
        guard isVisible, case .step(let spot) = stage else { return nil }
        return spot
    }

    var isActive: Bool { isVisible || isPaused }

    /// The steps Next goes through.
    var walked: [WalkthroughStep] {
        showsOnlyNew ? steps.filter { newSteps.contains($0.spot) } : steps
    }

    // MARK: Starting and ending

    /// `intro` is what's remembered as opened: the first time opens on
    /// everything, and later on what's new, if anything is.
    func start(_ steps: [WalkthroughStep], page: String, intro: String, onLink: @escaping (Link) -> Void) {
        guard !steps.isEmpty, !isVisible else { return }
        if let current = Self.current, current !== self, current.isVisible { current.end() }

        let progress = WalkthroughProgress.shared
        let isFirst = !progress.opened.contains(intro)
        let new = progress.newSteps(in: steps, on: page)
        self.steps = steps
        self.page = page
        self.onLink = onLink
        newSteps = Set(new.map(\.spot))
        newFeatures = Set(steps.flatMap { progress.newFeatures(in: $0, on: page) })
        showsOnlyNew = !isFirst && !new.isEmpty
        isWalking = showsOnlyNew
        isPaused = false
        settingsToShow = []
        frames = [:]
        spotlight = nil
        stage = showsOnlyNew ? .step(new[0].spot) : .overview
        progress.didOpen(page, intro: intro, showing: steps)
        present()
        if showsOnlyNew { bringIntoView(new[0].spot) }
    }

    func end() {
        isPaused = false
        settingsToShow = []
        // Hiding lets go of it once it's done. Waiting on Settings, it's
        // already hidden.
        if !isVisible { onLink = { _ in } }
        hide()
    }

    /// Settings closed. Carry on, if a step is what opened it.
    func resume() {
        guard isPaused else { return }
        isPaused = false
        settingsToShow = []
        spotlight = nil
        present()
    }

    private func present() {
        closing?.cancel()
        closing = nil
        window?.isHidden = true
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = markers.allObjects.lazy.compactMap({ $0.window?.windowScene }).first
                ?? scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else {
            isVisible = false
            return
        }

        Self.current = self
        isVisible = true
        let host = UIHostingController(rootView: WalkthroughView(walkthrough: self)
            // A window of its own doesn't inherit the theme set on the app's.
            .preferredColorScheme(SettingsService.shared.settings.themePreference.colorScheme))
        host.view.backgroundColor = .clear

        let window = UIWindow(windowScene: scene)
        // Over the app and its sheets, and under What's New.
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.rootViewController = host
        window.accessibilityViewIsModal = true
        // Shown without becoming the key window, which the app's stays.
        window.isHidden = false
        self.window = window
    }

    /// Let it fade out before the window it's in goes.
    private func hide() {
        guard isVisible else { return }
        isVisible = false
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            window?.isHidden = true
            window = nil
            if !isPaused { onLink = { _ in } }
        }
    }

    // MARK: Moving around

    /// One thing, picked from the overview.
    func look(at spot: WalkthroughSpot) {
        log("walkthrough_item", spot: spot)
        isWalking = false
        showsOnlyNew = false
        show(spot)
    }

    func walk(onlyNew: Bool) {
        log(onlyNew ? "walkthrough_new" : "walkthrough_all")
        showsOnlyNew = onlyNew
        isWalking = true
        guard let first = walked.first else { return end() }
        show(first.spot)
    }

    func showOverview() {
        log("walkthrough_overview")
        showsOnlyNew = false
        isWalking = false
        frames = [:]
        spotlight = nil
        stage = .overview
    }

    func next() {
        guard let index = walkedIndex else { return }
        guard index + 1 < walked.count else {
            log("walkthrough_done")
            return end()
        }
        log("walkthrough_next", spot: walked[index + 1].spot)
        show(walked[index + 1].spot)
    }

    func back() {
        guard let index = walkedIndex, index > 0 else { return }
        log("walkthrough_back", spot: walked[index - 1].spot)
        show(walked[index - 1].spot)
    }

    func close() {
        log("walkthrough_close")
        end()
    }

    /// A tap on the dimmed screen: on to the next step, or back to the others
    /// from one that was looked up.
    func tappedOutside() {
        guard case .step = stage else { return }
        if isWalking { next() } else { showOverview() }
    }

    /// Opens what a step links to. Settings brings the walkthrough back when
    /// it closes. Help is the end of it.
    func follow(_ step: WalkthroughStep) {
        let onLink = onLink
        if step.opensHelp {
            log("walkthrough_help", spot: step.spot)
            end()
            onLink(.help)
        } else {
            log("walkthrough_settings", spot: step.spot)
            settingsToShow = step.settings
            isPaused = true
            hide()
            onLink(.settings)
        }
    }

    var walkedIndex: Int? {
        guard case .step(let spot) = stage else { return nil }
        return walked.firstIndex { $0.spot == spot }
    }

    private func show(_ spot: WalkthroughSpot) {
        // From the overview, it's lit where it already is.
        if stage == .overview { spotlight = frame(of: spot) }
        stage = .step(spot)
        bringIntoView(spot)
    }

    private func log(_ button: String, spot: WalkthroughSpot? = nil) {
        AnalyticsEvents.logButtonClick(button, screen: page, parameters: spot.map { ["item": $0.name] })
    }

    // MARK: Finding what's on screen

    fileprivate func register(_ marker: SpotMarkerView) {
        markers.add(marker)
    }

    /// Follows what's lit up for as long as the walkthrough is on screen, as
    /// lists scroll and buttons come and go under it.
    func track() async {
        var followed = stage
        var lastFound = ContinuousClock.now
        while isVisible, !Task.isCancelled {
            if followed != stage {
                followed = stage
                lastFound = .now
            }
            switch stage {
            case .overview:
                var found: [WalkthroughSpot: CGRect] = [:]
                for step in steps { found[step.spot] = frame(of: step.spot) }
                if found != frames { frames = found }
            case .step(let spot):
                if let frame = frame(of: spot) {
                    lastFound = .now
                    if frame != spotlight { spotlight = frame }
                } else if spotlight != nil, lastFound.duration(to: .now) > .milliseconds(900) {
                    // It had time to come into view. The step goes on without it.
                    spotlight = nil
                }
            case nil:
                break
            }
            try? await Task.sleep(for: .milliseconds(33))
        }
    }

    /// The biggest place it shows: a list has a row for every script.
    private func frame(of spot: WalkthroughSpot) -> CGRect? {
        markers.allObjects
            .filter { $0.spot == spot }
            .compactMap(\.visibleFrame)
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    /// The list under the walkthrough, if the screen is one.
    private var list: UIScrollView? {
        markers.allObjects.lazy.compactMap(\.list).first
    }

    private func bringIntoView(_ spot: WalkthroughSpot) {
        // Settings scrolls to its own rows.
        if case .setting = spot { return }
        guard let list, frame(of: spot) == nil else { return }
        let range = Self.offsets(of: list)
        switch spot {
        case .newCard: list.setContentOffset(CGPoint(x: 0, y: range.upperBound), animated: true)
        case .card, .cardHandle, .scripts, .storageTip:
            list.setContentOffset(CGPoint(x: 0, y: range.lowerBound), animated: true)
        default: break
        }
    }

    /// Scrolls the list under the overview, so what's further down can be
    /// tapped too. `isThrown` lets it run on, as a flick does.
    func scroll(by distance: CGFloat, isThrown: Bool = false) {
        guard stage == .overview, let list else { return }
        let range = Self.offsets(of: list)
        let offset = min(max(list.contentOffset.y - distance, range.lowerBound), range.upperBound)
        list.setContentOffset(CGPoint(x: list.contentOffset.x, y: offset), animated: isThrown)
    }

    private static func offsets(of list: UIScrollView) -> ClosedRange<CGFloat> {
        let top = -list.adjustedContentInset.top
        return top...max(top, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
    }
}

// MARK: - Markers

extension View {
    /// Something on a screen its walkthrough can light up.
    func walkthroughSpot(_ spot: WalkthroughSpot, in walkthrough: Walkthrough?) -> some View {
        background {
            if let walkthrough {
                SpotMarker(spot: spot, walkthrough: walkthrough)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A UIKit view rather than geometry from SwiftUI, which doesn't say where a
/// bar's buttons are, nor when a list or sheet moves them.
private struct SpotMarker: UIViewRepresentable {
    let spot: WalkthroughSpot
    let walkthrough: Walkthrough

    func makeUIView(context: Context) -> SpotMarkerView {
        let view = SpotMarkerView()
        view.spot = spot
        walkthrough.register(view)
        return view
    }

    func updateUIView(_ view: SpotMarkerView, context: Context) {
        // A list can hand a row's views on to another.
        view.spot = spot
    }
}

private final class SpotMarkerView: UIView {
    var spot: WalkthroughSpot?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    var list: UIScrollView? {
        guard window != nil else { return nil }
        return sequence(first: self as UIView, next: \.superview).lazy.compactMap { $0 as? UICollectionView }.first
    }

    /// What can be seen of it, in the window. A setting is its whole row.
    var visibleFrame: CGRect? {
        guard let window, !bounds.isEmpty else { return nil }
        var target: UIView = self
        var clip = window.bounds
        for view in sequence(first: self as UIView, next: \.superview) {
            if view.isHidden || view.alpha < 0.05 { return nil }
            if case .setting = spot, view is UICollectionViewCell { target = view }
            if view is UICollectionView { clip = clip.intersection(view.convert(view.bounds, to: nil)) }
        }
        let frame = target.convert(target.bounds, to: nil).intersection(clip)
        guard !frame.isNull, frame.width > 4, frame.height > 4 else { return nil }
        // Whole points, so it isn't redrawn for nothing.
        return frame.integral
    }
}

// MARK: - Help Button

/// The ? at the top of a screen, which opens its walkthrough. It hops until
/// it's been opened once, and again whenever the screen has something new.
struct WalkthroughButton: View {
    let walkthrough: Walkthrough
    /// Names the screen, for what's been seen on it and in analytics.
    let page: String
    /// What's remembered as opened, when that's shared between screens.
    var intro: String?
    /// How big its tap target is, where the bar doesn't make one.
    var size: CGFloat?
    let steps: () -> [WalkthroughStep]
    /// Gets the screen ready, before anything is lit up.
    var onStart: () -> Void = {}
    let onLink: (Walkthrough.Link) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var callsAttention = false

    /// What the button has to look again for.
    private struct Trigger: Equatable {
        let page: String
        let opened: Int
        let seen: Int
    }

    var body: some View {
        let progress = WalkthroughProgress.shared
        Button {
            let steps = steps()
            AnalyticsEvents.logButtonClick("help_\(page)", screen: page,
                                           parameters: ["new": progress.newSteps(in: steps, on: page).count])
            onStart()
            walkthrough.start(steps, page: page, intro: intro ?? page, onLink: onLink)
        } label: {
            Image(systemName: "questionmark")
                .headerSymbol()
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .modifier(Hop(isOn: callsAttention))
                .overlay(alignment: .topTrailing) {
                    if callsAttention {
                        Circle()
                            .fill(AppColors.green(for: colorScheme))
                            .frame(width: 7, height: 7)
                            .offset(x: 7, y: -3)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("What's on This Screen")
        .accessibilityValue(callsAttention ? Text("New") : Text(verbatim: ""))
        .walkthroughSpot(.walkthrough, in: walkthrough)
        .animation(.easeInOut(duration: 0.2), value: callsAttention)
        .onChange(of: Trigger(page: page, opened: progress.opened.count, seen: progress.seen.count), initial: true) {
            callsAttention = !progress.opened.contains(intro ?? page)
                || !progress.newSteps(in: steps(), on: page).isEmpty
        }
    }
}

/// `WalkthroughButton` at the top right of a page, in a glass of its own
/// rather than grouped with the buttons beside it. Put last among the page's
/// trailing items, so it sits at the edge.
struct WalkthroughToolbarItem: ToolbarContent {
    let button: WalkthroughButton

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
        }
        ToolbarItem(placement: .topBarTrailing) { button }
    }
}

/// A hop and a shake of the head every few seconds, then a rest. Still where
/// motion is reduced: the dot beside it says enough.
private struct Hop: ViewModifier {
    let isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Phase: CaseIterable {
        case rest, crouch, up, land, left, right

        var scale: CGSize {
            switch self {
            case .crouch: CGSize(width: 1.12, height: 0.82)
            case .up: CGSize(width: 0.94, height: 1.1)
            case .land: CGSize(width: 1.1, height: 0.86)
            default: CGSize(width: 1, height: 1)
            }
        }

        var lift: CGFloat { self == .up ? -7 : 0 }

        var angle: Angle {
            switch self {
            case .left: .degrees(-15)
            case .right: .degrees(15)
            default: .zero
            }
        }

        var animation: Animation {
            switch self {
            case .rest: .spring(response: 0.35, dampingFraction: 0.45)
            case .crouch: .easeOut(duration: 0.14).delay(2.2)
            case .up: .easeOut(duration: 0.2)
            case .land: .easeIn(duration: 0.16)
            case .left: .easeOut(duration: 0.1)
            case .right: .easeInOut(duration: 0.14)
            }
        }
    }

    func body(content: Content) -> some View {
        if isOn && !reduceMotion {
            content.phaseAnimator(Phase.allCases) { view, phase in
                view
                    .scaleEffect(phase.scale, anchor: .bottom)
                    .rotationEffect(phase.angle, anchor: .bottom)
                    .offset(y: phase.lift)
            } animation: { $0.animation }
        } else {
            content
        }
    }
}

/// Says something is new, in the app's green.
struct NewTag: View {
    let colorScheme: ColorScheme

    var body: some View {
        Text("New")
            .font(.caption2.weight(.bold))
            .foregroundStyle(colorScheme == .dark ? .black : .white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(AppColors.green(for: colorScheme), in: Capsule())
            .fixedSize()
    }
}

// MARK: - Overlay

/// The dimmed screen, what's lit up on it, and the card that explains it.
private struct WalkthroughView: View {
    let walkthrough: Walkthrough

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowing = false
    @State private var cardHeight: CGFloat = 0
    /// Where the overview's card is. Kept while the list under it scrolls.
    @State private var overviewY: CGFloat?
    /// The overview's card shows even if nothing was found to place it by.
    @State private var hasWaited = false
    /// How far a drag has scrolled the list so far.
    @State private var dragged: CGFloat = 0
    @AccessibilityFocusState private var isTitleFocused: Bool

    private static let cardMargin: CGFloat = 16
    private static let cardGap: CGFloat = 16

    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.86) }
    private var isOverview: Bool { walkthrough.stage == .overview }
    private var primary: Color { AppColors.textPrimary(for: colorScheme) }
    private var secondary: Color { AppColors.textSecondary(for: colorScheme) }

    private var step: WalkthroughStep? {
        guard case .step(let spot) = walkthrough.stage else { return nil }
        return walkthrough.steps.first { $0.spot == spot }
    }

    /// What the overview's card has to find its place again for.
    private struct OverviewRoom: Equatable {
        let isOverview: Bool
        let cardHeight: CGFloat
        let size: CGSize
        let lit: Int
    }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let origin = CGPoint(x: geometry.safeAreaInsets.leading, y: geometry.safeAreaInsets.top)
            let width = min(size.width - 2 * Self.cardMargin, 380)
            ZStack(alignment: .topLeading) {
                // Past the safe area, so its points are the window's.
                ZStack {
                    lights
                    rings
                }
                .ignoresSafeArea()
                .simultaneousGesture(scrolling)

                card
                    .frame(width: width)
                    .floatingCard(cornerRadius: 28, backing: 0.82)
                    .overlay(alignment: .topTrailing) { closeButton }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
                    .offset(cardOffset(width: width, in: size, origin: origin))
                    .opacity(cardHeight > 0 && (!isOverview || overviewY != nil || hasWaited) ? 1 : 0)
                    .gesture(swiping)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .animation(motion, value: walkthrough.spotlight)
            .animation(motion, value: walkthrough.stage)
            .animation(motion, value: cardHeight)
            .onChange(of: OverviewRoom(isOverview: isOverview, cardHeight: cardHeight, size: size,
                                       lit: walkthrough.frames.isEmpty ? 0 : 1), initial: true) { _, room in
                guard room.isOverview, room.cardHeight > 0, room.lit > 0 else { return }
                overviewY = clearestY(width: width, in: size, origin: origin)
            }
        }
        .ignoresSafeArea(.keyboard)
        .opacity(isShowing && walkthrough.isVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.22), value: isShowing && walkthrough.isVisible)
        .sensoryFeedback(.selection, trigger: walkthrough.stage)
        .onAppear { isShowing = true }
        .task { await walkthrough.track() }
        .task(id: walkthrough.stage) {
            // Once the card has changed, so it's what VoiceOver reads next.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            hasWaited = true
            isTitleFocused = true
        }
        .accessibilityAction(.escape) { walkthrough.close() }
    }

    // MARK: Lights

    /// The screen dimmed, with a hole over whatever is lit up.
    private var lights: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.72 : 0.6)
            if isOverview {
                ForEach(litSteps) { step in
                    if let frame = walkthrough.frames[step.spot] {
                        hole(around: frame, of: step.spot, spread: 2)
                            .blendMode(.destinationOut)
                    }
                }
            } else if let spotlight = walkthrough.spotlight, let step {
                hole(around: spotlight, of: step.spot, spread: 6)
                    .blendMode(.destinationOut)
            }
        }
        .compositingGroup()
        .contentShape(Rectangle())
        .onTapGesture { walkthrough.tappedOutside() }
        .accessibilityHidden(true)
    }

    /// Bigger first, so the small ones on top of them take their own taps.
    private var litSteps: [WalkthroughStep] {
        func area(_ step: WalkthroughStep) -> CGFloat {
            walkthrough.frames[step.spot].map { $0.width * $0.height } ?? 0
        }
        return walkthrough.steps.filter { walkthrough.frames[$0.spot] != nil }.sorted { area($0) > area($1) }
    }

    /// An outline around each thing lit up, which is what's tapped.
    @ViewBuilder
    private var rings: some View {
        if isOverview {
            ForEach(litSteps) { step in
                if let frame = walkthrough.frames[step.spot] {
                    overviewRing(step, frame: rect(around: frame, of: step.spot, spread: 2))
                }
            }
        } else if let spotlight = walkthrough.spotlight, let step {
            let frame = rect(around: spotlight, of: step.spot, spread: 6)
            shape(of: frame)
                .strokeBorder(.white.opacity(0.9), lineWidth: 1.5)
                .frame(width: frame.width, height: frame.height)
                .position(x: frame.midX, y: frame.midY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func overviewRing(_ step: WalkthroughStep, frame: CGRect) -> some View {
        let isNew = walkthrough.newSteps.contains(step.spot)
        let isWide = frame.width > 120
        return shape(of: frame)
            // Over the dimmed screen, so the dark theme's green in either.
            .strokeBorder(isNew ? AppColors.Dark.green : .white.opacity(0.55), lineWidth: isNew ? 2 : 1)
            .contentShape(shape(of: frame))
            .overlay(alignment: .topTrailing) {
                if isNew {
                    NewTag(colorScheme: .dark)
                        .offset(x: isWide ? -14 : 10, y: -9)
                }
            }
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
            // Not a button, which would take the drag that scrolls the list.
            .onTapGesture { walkthrough.look(at: step.spot) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(step.title)
            .accessibilityValue(isNew ? Text("New") : Text(verbatim: ""))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { walkthrough.look(at: step.spot) }
            .transition(.opacity)
    }

    private func hole(around frame: CGRect, of spot: WalkthroughSpot, spread: CGFloat) -> some View {
        let frame = rect(around: frame, of: spot, spread: spread)
        return shape(of: frame)
            .fill(.black)
            .frame(width: frame.width, height: frame.height)
            .position(x: frame.midX, y: frame.midY)
    }

    /// A little past what it's around, and never too small to see or tap. A
    /// row of Settings already has its own edges.
    private func rect(around frame: CGRect, of spot: WalkthroughSpot, spread: CGFloat) -> CGRect {
        if case .setting = spot { return frame.insetBy(dx: 1, dy: 1) }
        let least: CGFloat = 40
        return frame.insetBy(dx: min(-spread, (frame.width - least) / 2), dy: min(-spread, (frame.height - least) / 2))
    }

    private func shape(of frame: CGRect) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: min(min(frame.width, frame.height) / 2, 22), style: .continuous)
    }

    /// Scrolls the list under the overview.
    private var scrolling: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { drag in
                walkthrough.scroll(by: drag.translation.height - dragged)
                dragged = drag.translation.height
            }
            .onEnded { drag in
                walkthrough.scroll(by: drag.predictedEndTranslation.height - dragged, isThrown: true)
                dragged = 0
            }
    }

    // MARK: Card

    /// Beside what's lit up: below it if there's room, or above it.
    private func cardOffset(width: CGFloat, in size: CGSize, origin: CGPoint) -> CGSize {
        let middle = (size.width - width) / 2
        let lowest = max(size.height - cardHeight - Self.cardMargin, 0)
        if isOverview { return CGSize(width: middle, height: overviewY ?? lowest) }
        guard let spotlight = walkthrough.spotlight, let step else {
            return CGSize(width: middle, height: max((size.height - cardHeight) / 2, 0))
        }

        let target = rect(around: spotlight, of: step.spot, spread: 6).offsetBy(dx: -origin.x, dy: -origin.y)
        let x = min(max(target.midX - width / 2, Self.cardMargin), size.width - width - Self.cardMargin)
        let below = target.maxY + Self.cardGap
        let above = target.minY - Self.cardGap - cardHeight
        let y = below <= lowest ? below : above >= 0 ? above : lowest
        return CGSize(width: x, height: max(y, 0))
    }

    /// Where the overview's card covers the least of what's lit up, and as
    /// low as that allows, in reach of a thumb.
    private func clearestY(width: CGFloat, in size: CGSize, origin: CGPoint) -> CGFloat {
        let lowest = max(size.height - cardHeight - Self.cardMargin, 0)
        let x = (size.width - width) / 2
        let lit = walkthrough.frames.values.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        func covered(at y: CGFloat) -> CGFloat {
            let card = CGRect(x: x, y: y, width: width, height: cardHeight).insetBy(dx: 0, dy: -8)
            return lit.reduce(0) { total, frame in
                let shared = card.intersection(frame)
                return shared.isNull ? total : total + shared.width * shared.height
            }
        }
        return stride(from: lowest, through: 0, by: -16).min { covered(at: $0) < covered(at: $1) } ?? lowest
    }

    private var card: some View {
        // As tall as what's in it, and scrolling only once that outgrows the
        // screen, as the largest text sizes do.
        ViewThatFits(in: .vertical) {
            cardContent
            ScrollView(showsIndicators: false) { cardContent }
                .scrollEdgeFade(length: 24, insetContent: false)
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        Group {
            if let step {
                stepContent(step)
            } else {
                overviewContent
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var closeButton: some View {
        Button { walkthrough.close() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(primary)
                .frame(width: 30, height: 30)
                .background(primary.opacity(0.08), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(6)
        .accessibilityLabel("Close")
    }

    private func heading(_ title: Text, _ detail: Text) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title
                .font(.title3.bold())
                .foregroundStyle(primary)
                // Clear of Close.
                .padding(.trailing, 28)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($isTitleFocused)
            detail
                .font(.subheadline)
                .foregroundStyle(secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var overviewContent: some View {
        let hasNew = !walkthrough.newSteps.isEmpty
        return VStack(alignment: .leading, spacing: 18) {
            heading(Text("Tap anything that's lit up"),
                    Text("You'll see what it does, and where to change it."))
            VStack(spacing: 10) {
                if hasNew {
                    Button { walkthrough.walk(onlyNew: true) } label: {
                        wideLabel(Label("See What's New", systemImage: "sparkles"), isFilled: true)
                    }
                }
                Button { walkthrough.walk(onlyNew: false) } label: {
                    wideLabel(Label("Walk Through It All", systemImage: "figure.walk"), isFilled: !hasNew)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func wideLabel(_ label: Label<Text, Image>, isFilled: Bool) -> some View {
        label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(isFilled ? AppColors.background(for: colorScheme) : primary)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(isFilled ? primary : primary.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
    }

    private func stepContent(_ step: WalkthroughStep) -> some View {
        let count = walkthrough.walked.count
        let index = walkthrough.walkedIndex ?? 0
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if walkthrough.newFeatures.contains(step.spot) { NewTag(colorScheme: colorScheme) }
                    if count > 1 {
                        Text("\(index + 1) of \(count)")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(secondary)
                    }
                }
                heading(Text(verbatim: step.title), Text(verbatim: step.detail))
            }

            if !step.settings.isEmpty || step.opensHelp {
                linkRow(step)
            }

            HStack(spacing: 10) {
                Button { walkthrough.showOverview() } label: {
                    Text("Show All")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(secondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                Spacer(minLength: 0)
                if index > 0 {
                    Button { walkthrough.back() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(primary)
                            .frame(width: 44, height: 44)
                            .background(primary.opacity(0.08), in: Circle())
                            .contentShape(Circle())
                    }
                    .accessibilityLabel("Back")
                }
                Button { walkthrough.next() } label: {
                    Text(index + 1 < count ? "Next" : "Done")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppColors.background(for: colorScheme))
                        .padding(.horizontal, 22)
                        .frame(minHeight: 44)
                        .background(primary, in: Capsule())
                        .contentShape(Capsule())
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// The way to a step's settings, with their names, new ones in green, or
    /// to Help.
    private func linkRow(_ step: WalkthroughStep) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let hasNew = step.settings.contains { walkthrough.newFeatures.contains(.setting($0)) }
        return Button { walkthrough.follow(step) } label: {
            HStack(spacing: 12) {
                Image(systemName: step.opensHelp ? "book" : "gearshape")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(primary)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(step.opensHelp ? "Open Help" : "Change in Settings")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(primary)
                        if hasNew { NewTag(colorScheme: colorScheme) }
                    }
                    if !step.settings.isEmpty {
                        settingNames(step.settings)
                            .font(.footnote)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(shape.fill(.white.opacity(colorScheme == .dark ? 0.06 : 0.45)))
            .overlay(shape.stroke(.white.opacity(colorScheme == .dark ? 0.1 : 0.7), lineWidth: 0.7))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func settingNames(_ items: [SettingsItem]) -> Text {
        items.enumerated().reduce(Text(verbatim: "")) { names, item in
            let isNew = walkthrough.newFeatures.contains(.setting(item.element))
            let name = Text(item.element.title)
                .foregroundStyle(isNew ? AppColors.green(for: colorScheme) : secondary)
                .fontWeight(isNew ? .semibold : .regular)
            return names + Text(verbatim: item.offset > 0 ? " · " : "").foregroundStyle(secondary) + name
        }
    }

    /// Left for the next step, right for the one before.
    private var swiping: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { drag in
                guard !isOverview, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                if drag.translation.width < -50 {
                    // Not off the end: that's for Done.
                    if (walkthrough.walkedIndex ?? 0) + 1 < walkthrough.walked.count { walkthrough.next() }
                } else if drag.translation.width > 50 {
                    walkthrough.back()
                }
            }
    }
}
