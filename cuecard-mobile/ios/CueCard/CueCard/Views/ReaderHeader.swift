import SwiftUI

extension Image {
    /// The one size and weight for the symbols at the top of every screen.
    func headerSymbol() -> some View {
        font(.system(size: 16, weight: .semibold))
    }
}

// The sizes at the top of every screen, taken from the library's bar.

/// A button's own size, with its symbol in the middle.
let headerButtonWidth: CGFloat = 34
let headerButtonHeight: CGFloat = 36
/// How tall the glass around the buttons is, as the bar draws it: a circle
/// round one button, a capsule round a group.
let headerGlassSize: CGFloat = 44
/// From the screen's edge to the first button, as in the bar.
let headerMargin: CGFloat = 16

extension View {
    /// A button's size at the top of a screen.
    func headerButtonFrame() -> some View {
        frame(width: headerButtonWidth, height: headerButtonHeight)
    }

    /// Room around a button for the glass, where the app draws it rather
    /// than the bar. Only on the sides given: a button in a group shares the
    /// glass with the ones beside it.
    func headerGlassPadding(_ sides: Edge.Set = .all) -> some View {
        padding(sides.intersection(.horizontal), (headerGlassSize - headerButtonWidth) / 2)
            .padding(sides.intersection(.vertical), (headerGlassSize - headerButtonHeight) / 2)
    }
}

/// The room under a reader's lowest controls, above the home bar. An iPhone
/// with a Home button has no bar there, and needs more to clear the edge.
func readerBottomPadding(safeArea: CGFloat) -> CGFloat {
    safeArea > 0 ? 8 : 16
}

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
/// Close and the timer on the left, the microphone, the camera, Settings and
/// the ? on the right. The buttons fade in place. The timer stays up, and
/// moves to the middle of the row while they're gone.
struct ReaderHeader<TimerText: View>: View {
    let colorScheme: ColorScheme
    let showingMic: Bool
    let showingCamera: Bool
    /// While audio records, neither the microphone nor the camera can be
    /// switched: Stop is on the recorder's own bar.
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
    /// Walks through the reader.
    let help: WalkthroughButton
    @ViewBuilder let timer: TimerText

    /// The narrowest screens have no room for the ? and the timer.
    @State private var hasRoomForHelp = true

    private var timerHasSurface: Bool { showingCamera || isOverScript }

    var body: some View {
        HStack(spacing: 8) {
            button("xmark", action: onClose)
                .readerControlSurface(in: Circle(), camera: showingCamera)
                .accessibilityLabel("Close")
                .fadedOut(buttonsHidden)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                // The microphone and the camera share one surface; Settings
                // has its own.
                HStack(spacing: 0) {
                    button(showingMic ? "mic.fill" : "mic", glassSides: [.leading, .vertical],
                           tint: isRecordingAudio ? AppColors.red(for: colorScheme) : nil, action: onMic)
                        .disabled(isRecordingAudio)
                        .accessibilityLabel(showingMic ? "Close Audio Recorder" : "Record Audio")
                        .walkthroughSpot(.microphone, in: help.walkthrough)

                    button(showingCamera ? "camera.fill" : "camera", glassSides: [.trailing, .vertical], action: onCamera)
                        .disabled(isRecordingAudio)
                        .accessibilityLabel(showingCamera ? "Close Camera" : "Record Video")
                        .walkthroughSpot(.camera, in: help.walkthrough)
                }
                .readerControlSurface(in: Capsule(), camera: showingCamera)

                button("gearshape", action: onSettings)
                    .readerControlSurface(in: Circle(), camera: showingCamera)
                    .accessibilityLabel("Settings")
                    .walkthroughSpot(.settings, in: help.walkthrough)

                if hasRoomForHelp || !showsTimer {
                    help
                        .readerControlSurface(in: Circle(), camera: showingCamera)
                }
            }
            .fadedOut(buttonsHidden)
        }
        .overlay {
            // Over the row rather than in it, so it can slide from beside
            // Close to the middle.
            if showsTimer {
                timer
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .fixedSize()
                    // Match the quiet surface of the buttons beside it.
                    .padding(.horizontal, timerHasSurface ? 6 : 0)
                    .frame(height: timerHasSurface ? headerGlassSize : nil)
                    .background {
                        if timerHasSurface { Color.clear.readerControlSurface(in: Capsule(), camera: showingCamera) }
                    }
                    .walkthroughSpot(.readerTimer, in: help.walkthrough)
                    .padding(.leading, buttonsHidden ? 0 : headerGlassSize + 8)
                    .frame(maxWidth: .infinity, alignment: buttonsHidden ? .center : .leading)
                    .animation(controlsFade, value: buttonsHidden)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 320 } action: { hasRoomForHelp = $0 }
        .padding(.horizontal, headerMargin)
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

    /// The glass's room is inside the button, so all of the glass takes taps.
    private func button(_ systemImage: String, glassSides: Edge.Set = .all, tint: Color? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .headerSymbol()
                .foregroundStyle(tint ?? AppColors.textPrimary(for: colorScheme))
                .headerButtonFrame()
                .headerGlassPadding(glassSides)
                .contentShape(Rectangle())
        }
    }
}
