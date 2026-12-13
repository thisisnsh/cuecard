import SwiftUI

extension Image {
    /// The one size and weight for the symbols at the top of every screen.
    func headerSymbol() -> some View {
        font(.system(size: 16, weight: .semibold))
    }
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
/// Close and the timer on the left, the microphone, the camera and Settings on
/// the right. The buttons fade in place. The timer stays up, and moves to the
/// middle of the row while they're gone.
struct ReaderHeader<TimerText: View>: View {
    let colorScheme: ColorScheme
    let showingMic: Bool
    let showingCamera: Bool
    /// While audio records, neither the microphone nor the camera can be
    /// switched: Stop is on the recorder's own bar.
    let isRecordingAudio: Bool
    let buttonsHidden: Bool
    let showsTimer: Bool
    let onClose: () -> Void
    let onMic: () -> Void
    let onCamera: () -> Void
    let onSettings: () -> Void
    @ViewBuilder let timer: TimerText

    // Computed, as a generic type can't store a static.
    private static var buttonSize: CGFloat { 44 }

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
                    button(showingMic ? "mic.fill" : "mic",
                           tint: isRecordingAudio ? AppColors.red(for: colorScheme) : nil, action: onMic)
                        .disabled(isRecordingAudio)
                        .accessibilityLabel(showingMic ? "Close Audio Recorder" : "Record Audio")

                    button(showingCamera ? "camera.fill" : "camera", action: onCamera)
                        .disabled(isRecordingAudio)
                        .accessibilityLabel(showingCamera ? "Close Camera" : "Record Video")
                }
                .readerControlSurface(in: Capsule(), camera: showingCamera)

                button("gearshape", action: onSettings)
                    .readerControlSurface(in: Circle(), camera: showingCamera)
                    .accessibilityLabel("Settings")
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
                    .padding(.horizontal, showingCamera ? 6 : 0)
                    .frame(height: showingCamera ? Self.buttonSize : nil)
                    .background {
                        if showingCamera { Color.clear.cameraControlSurface(in: Capsule()) }
                    }
                    .padding(.leading, buttonsHidden ? 0 : Self.buttonSize + 8)
                    .frame(maxWidth: .infinity, alignment: buttonsHidden ? .center : .leading)
                    .animation(controlsFade, value: buttonsHidden)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
        // Past the row, under the status bar. Clear over the full-screen
        // camera, which runs up under it.
        .background {
            AppColors.background(for: colorScheme)
                .opacity(showingCamera ? 0 : 1)
                .ignoresSafeArea(edges: .top)
                .animation(.easeInOut(duration: 0.2), value: showingCamera)
        }
    }

    private func button(_ systemImage: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .headerSymbol()
                .foregroundStyle(tint ?? AppColors.textPrimary(for: colorScheme))
                .frame(width: Self.buttonSize, height: Self.buttonSize)
                .contentShape(Rectangle())
        }
    }
}
