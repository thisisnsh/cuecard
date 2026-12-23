import AVKit
import FirebaseAnalytics
import StoreKit
import SwiftUI

/// A script or deck to open in its reader, and what it opens doing. The
/// script is the one loaded in its mode's editor.
struct ReaderLaunch: Identifiable {
    enum Start {
        /// Ready to read.
        case read
        /// With the camera on, ready to record.
        case record
        /// On its way out over other apps.
        case float
    }

    let id = UUID()
    let note: SavedNote
    let start: Start
}

/// Opens readers from the Scripts list and from the editor, the same way
/// from both. Floating asks how the window should look first.
@MainActor @Observable
final class ReaderLauncher {
    fileprivate var reader: ReaderLaunch?
    fileprivate var floating: ReaderLaunch?
    /// Start Floating was tapped: the reader opens once its sheet has gone.
    @ObservationIgnored fileprivate var floatsNext: ReaderLaunch?

    /// This device can float a video window over other apps.
    static var canFloat: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    var isIdle: Bool { reader == nil && floating == nil }

    func open(_ note: SavedNote, _ start: ReaderLaunch.Start) {
        let launch = ReaderLaunch(note: note, start: start)
        if start == .float { floating = launch } else { reader = launch }
    }
}

extension View {
    /// Presents what `launcher` opens, and once it closes asks how Voice
    /// Control went, or for a review.
    func readers(_ launcher: ReaderLauncher, onClose: @escaping () -> Void) -> some View {
        modifier(ReaderPresenter(launcher: launcher, onClose: onClose))
    }
}

private struct ReaderPresenter: ViewModifier {
    @Bindable var launcher: ReaderLauncher
    let onClose: () -> Void

    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.requestReview) private var requestReview
    /// The mode last read, to know what closing it should ask.
    @State private var lastMode: ScriptMode?
    @State private var voiceSession: VoiceSessionMetrics?

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $launcher.reader, onDismiss: didClose) { launch in
                Group {
                    if launch.note.mode == .cards {
                        CueCardsView(cards: CueCards.cards(in: launch.note.content), title: launch.note.title,
                                     deckID: launch.note.id, startsRecording: launch.start == .record)
                    } else {
                        TeleprompterView(content: TeleprompterParser.parseNotes(launch.note.content),
                                         start: launch.start)
                    }
                }
                // Passed on by hand: as an iPad app on a Mac, a full screen
                // cover doesn't inherit environment objects.
                .environmentObject(settingsService)
                .onAppear { lastMode = launch.note.mode }
            }
            .sheet(item: $launcher.floating, onDismiss: {
                guard let next = launcher.floatsNext else { return }
                launcher.floatsNext = nil
                launcher.reader = next
            }) { launch in
                FloatSheet(content: launch.note.content) { launcher.floatsNext = launch }
                    .environmentObject(settingsService)
            }
            .sheet(isPresented: Binding(
                get: { voiceSession != nil },
                set: { if !$0 { voiceSession = nil } }
            )) {
                if let voiceSession {
                    AIFeedbackSheet(experience: .voice(voiceSession))
                }
            }
    }

    /// One question at a time: how Voice Control went, or else a review.
    private func didClose() {
        onClose()
        if let metrics = VoiceFeedback.shared.pending {
            VoiceFeedback.shared.pending = nil
            voiceSession = metrics
        } else if lastMode == .teleprompter {
            requestReviewIfEarned()
        }
    }

    /// Ask for a review once the teleprompter has closed and the user is back on a
    /// calm screen. The delay lets the full-screen dismissal finish first, so the
    /// system alert doesn't land on top of an animating view.
    private func requestReviewIfEarned() {
        guard ReviewPromptService.shared.shouldRequestReview else { return }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 800_000_000)
            ReviewPromptService.shared.logReviewRequested()
            requestReview()
        }
    }
}

// MARK: - Floating

/// How the window over other apps will look, with a way to start it.
private struct FloatSheet: View {
    let content: String
    let onStart: () -> Void

    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private static let screen = "float"

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    FloatingWindowPreview(content: content)
                        .padding(.vertical, 8)
                        .bareRow()
                }
                Section {
                    FloatingShapePicker(screen: Self.screen)
                    TextSizeSlider(value: $settingsService.settings.pipFontSize,
                                   range: TeleprompterSettings.pipFontSizeRange,
                                   logName: "float_text_size", screen: Self.screen)
                } footer: {
                    Text("Your script stays on top of any app you open.")
                }
            }
            .listSectionSpacing(.compact)
            .safeAreaInset(edge: .bottom) {
                PrimaryButton("Start Floating") {
                    AnalyticsEvents.logButtonClick("start_floating", screen: Self.screen)
                    onStart()
                    dismiss()
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .themedNavigationTitle("Float")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        AnalyticsEvents.logButtonClick("float_cancel", screen: Self.screen)
                        dismiss()
                    }
                }
            }
        }
        .themedSheet()
        .presentationDetents([.fraction(0.72), .large])
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "FloatSheet"
            ])
        }
    }
}

/// The floating window in the theme, at its shape and text size.
struct FloatingWindowPreview: View {
    let content: String

    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let settings = settingsService.settings
        ReaderPreview(content: content, fontSize: CGFloat(settings.pipFontSize), alignment: settings.textAlignment)
            .aspectRatio(settings.overlayAspectRatio.ratio, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 190)
            .animation(.default, value: settings.overlayAspectRatio)
    }
}

/// The start of a script as a reader draws it, in the theme.
struct ReaderPreview: View {
    let content: String
    let fontSize: CGFloat
    var alignment: TeleprompterTextAlignment = .left

    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = settingsService.settings.theme
        let palette = theme.shown(in: colorScheme)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Color.clear
            .overlay(alignment: .top) {
                LibraryText.opening(of: content.isEmpty ? String(localized: "Your script shows here.") : content)
                    .text(primary: palette.text.color, cue: palette.cue.color,
                          cueFont: .system(size: fontSize * 0.85, weight: .semibold).width(.condensed),
                          scriptFont: { Font(theme.font.script(ofSize: fontSize, style: $0)) })
                    .multilineTextAlignment(alignment.multilineAlignment)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: alignment.frameAlignment)
                    .padding(16)
            }
            .background(palette.background.color)
            .clipShape(shape)
            .overlay(shape.strokeBorder(palette.secondaryText.color.opacity(0.25), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// The floating window's shape, side by side.
struct FloatingShapePicker: View {
    let screen: String
    @EnvironmentObject private var settingsService: SettingsService

    var body: some View {
        Picker("Shape", selection: $settingsService.settings.overlayAspectRatio
            .loggingClicks("settings_floating_layout", screen: screen)) {
            Text("Wide").tag(OverlayAspectRatio.ratio16x9)
            Text("Standard").tag(OverlayAspectRatio.ratio4x3)
            Text("Square").tag(OverlayAspectRatio.ratio1x1)
        }
        .pickerStyle(.segmented)
    }
}

/// A text size set by dragging, between a small A and a large one.
struct TextSizeSlider: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let logName: String
    let screen: String

    var body: some View {
        Slider(value: Binding(get: { Double(value) }, set: { value = Int($0.rounded()) }),
               in: Double(range.lowerBound)...Double(range.upperBound)) {
            Text("Text Size")
        } minimumValueLabel: {
            Image(systemName: "textformat.size.smaller")
        } maximumValueLabel: {
            Image(systemName: "textformat.size.larger")
        } onEditingChanged: { editing in
            guard !editing else { return }
            AnalyticsEvents.logButtonClick(logName, screen: screen, parameters: ["value": "\(value)"])
        }
        .foregroundStyle(.secondary)
        .accessibilityValue("\(value)")
    }
}

extension TeleprompterTextAlignment {
    var multilineAlignment: TextAlignment {
        switch self {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }

    var frameAlignment: Alignment {
        switch self {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }

    var systemImage: String {
        switch self {
        case .left: "text.alignleft"
        case .center: "text.aligncenter"
        case .right: "text.alignright"
        }
    }
}
