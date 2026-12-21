import SwiftUI

extension Image {
    /// The one size and weight for the symbols at the top of every screen.
    func headerSymbol() -> some View {
        font(.system(size: 16, weight: .semibold))
    }
}

/// The two actions that share a pill at the top of the Library, Editor and readers.
struct HeaderActions<MenuItems: View>: View {
    let colorScheme: ColorScheme
    let menuLabel: LocalizedStringKey
    let walkthrough: Walkthrough
    var buttonSize = CGSize(width: 34, height: 36)
    var onMenuTap: () -> Void = {}
    let onSettings: () -> Void
    @ViewBuilder let menuItems: MenuItems

    var body: some View {
        HStack(spacing: 0) {
            Menu {
                menuItems
            } label: {
                icon("ellipsis")
                    .walkthroughSpot(.options, in: walkthrough)
            }
            .accessibilityLabel(menuLabel)
            .simultaneousGesture(TapGesture().onEnded { onMenuTap() })

            Button(action: onSettings) {
                icon("gearshape")
                    .walkthroughSpot(.settings, in: walkthrough)
                    .walkthroughSpot(.replayTips, in: walkthrough)
            }
            .accessibilityLabel("Settings")
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .headerSymbol()
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .frame(width: buttonSize.width, height: buttonSize.height)
            .contentShape(Rectangle())
    }
}

/// The room under a reader's lowest controls, above the home bar. An iPhone
/// with a Home button has no bar there, and needs more to clear the edge.
func readerBottomPadding(safeArea: CGFloat) -> CGFloat {
    safeArea > 0 ? 8 : 16
}

/// How big the buttons at the top of a reader are.
let readerButtonSize: CGFloat = 44

/// How wide each of the two buttons in the shared pill is: narrower than
/// Close, so the ⋯ and the gear sit about as close as in the Library's bar.
private let readerPillButtonWidth: CGFloat = 40

/// Room between the pill's edge and its buttons, so it is as tall as Close
/// and its ends are as round.
private let readerPillInset: CGFloat = (readerButtonSize - readerPillButtonWidth) / 2

/// How wide the shared pill is, buttons and room around them.
private let readerPillWidth: CGFloat = 2 * readerPillButtonWidth + 2 * readerPillInset

/// How a reader's buttons, top and bottom, fade out and back in.
let controlsFade = Animation.easeInOut(duration: 0.3)

extension View {
    /// Fade controls out and back in, and take them out of reach of taps and
    /// VoiceOver while they're gone.
    func fadedOut(_ isHidden: Bool) -> some View {
        opacity(isHidden ? 0 : 1)
            .allowsHitTesting(!isHidden)
            .accessibilityHidden(isHidden)
            .animation(controlsFade, value: isHidden)
    }
}

/// The row at the top of the teleprompter and of the cards, the same in both:
/// Close and the timer on the left, recording options and Settings on the
/// right. The buttons fade in place. The timer stays up, and
/// moves to the middle of the row while they're gone.
struct ReaderHeader<TimerText: View>: View {
    let colorScheme: ColorScheme
    let showingMic: Bool
    let showingCamera: Bool
    /// The recorder's own bar has Stop while audio is recording.
    let isRecordingAudio: Bool
    let buttonsHidden: Bool
    let showsTimer: Bool
    /// The script runs up under the row, so it has no background of its own
    /// and the timer gets a surface to stay readable over the words.
    var isOverScript = false
    let onClose: () -> Void
    let onMic: () -> Void
    let onCamera: () -> Void
    let onSettings: () -> Void
    let walkthrough: Walkthrough
    @ViewBuilder let timer: TimerText

    private var timerHasSurface: Bool { showingCamera || isOverScript }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .headerSymbol()
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .frame(width: readerButtonSize, height: readerButtonSize)
                    .contentShape(Rectangle())
            }
            .readerControlSurface(in: Circle(), camera: showingCamera)
            .accessibilityLabel("Close")
            .fadedOut(buttonsHidden)

            Spacer(minLength: 0)

            HeaderActions(colorScheme: colorScheme, menuLabel: "Recording Options",
                          walkthrough: walkthrough,
                          buttonSize: CGSize(width: readerPillButtonWidth, height: readerButtonSize),
                          onSettings: onSettings) {
                Button(action: onCamera) {
                    Label(showingCamera ? "Close Camera" : "Record Video",
                          systemImage: showingCamera ? "camera.fill" : "camera")
                }
                .disabled(isRecordingAudio)

                Button(action: onMic) {
                    Label(showingMic ? "Close Audio Recorder" : "Record Audio",
                          systemImage: showingMic ? "mic.fill" : "mic")
                }
                .disabled(isRecordingAudio)
            }
            .padding(.horizontal, readerPillInset)
            .readerControlSurface(in: Capsule(), camera: showingCamera)
            .fadedOut(buttonsHidden)
        }
        // The navigation bar draws its symbols at the large scale, so the
        // reader's own row does too, to match the Library and the Editor.
        .imageScale(.large)
        .overlay {
            // Over the row rather than in it, so it can slide from beside
            // Close to the middle.
            if showsTimer {
                timer
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    // Match the quiet surface of the buttons beside it.
                    .padding(.horizontal, timerHasSurface ? 6 : 0)
                    .frame(height: timerHasSurface ? readerButtonSize : nil)
                    .background {
                        if timerHasSurface { Color.clear.readerControlSurface(in: Capsule(), camera: showingCamera) }
                    }
                    .frame(maxWidth: .infinity, alignment: buttonsHidden ? .center : .leading)
                    // Keep the timer between Close and the two trailing buttons.
                    .padding(.leading, buttonsHidden ? 0 : readerButtonSize + 8)
                    .padding(.trailing, buttonsHidden ? 0 : readerPillWidth + 8)
                    .animation(controlsFade, value: buttonsHidden)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        // Past the row, under the status bar. Clear over the full-screen
        // camera or the script, which run up under it.
        .background {
            AppColors.background(for: colorScheme)
                .opacity(timerHasSurface ? 0 : 1)
                .ignoresSafeArea(edges: .top)
                .animation(.easeInOut(duration: 0.2), value: showingCamera)
        }
    }
}
