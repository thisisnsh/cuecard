import SwiftUI

extension Image {
    /// The one size and weight for the symbols at the top of every screen.
    func headerSymbol() -> some View {
        font(.system(size: 16, weight: .semibold))
    }
}

/// The room under a reader's lowest controls, above the home bar. An iPhone
/// with a Home button has no bar there, and needs more to clear the edge.
func readerBottomPadding(safeArea: CGFloat) -> CGFloat {
    safeArea > 0 ? 8 : 16
}

/// How big the buttons at the top of a reader are.
let readerButtonSize: CGFloat = 44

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
/// Close on the left, the timer in the middle, and Text and Display on the
/// right. The buttons fade in place. The timer stays up.
struct ReaderHeader<TimerText: View>: View {
    let colorScheme: ColorScheme
    let showingCamera: Bool
    let buttonsHidden: Bool
    let showsTimer: Bool
    let onClose: () -> Void
    let onDisplay: () -> Void
    @ViewBuilder let timer: TimerText

    var body: some View {
        HStack(spacing: 8) {
            button("xmark", label: "Close", action: onClose)
            Spacer(minLength: 0)
            button("textformat.size", label: "Text and Display", action: onDisplay)
        }
        .imageScale(.large)
        .overlay {
            if showsTimer {
                timer
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 10)
                    .frame(height: readerButtonSize)
                    .readerControlSurface(in: Capsule(), camera: showingCamera)
                    .padding(.horizontal, readerButtonSize + 8)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    private func button(_ systemImage: String, label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .headerSymbol()
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                .frame(width: readerButtonSize, height: readerButtonSize)
                .contentShape(Rectangle())
        }
        .readerControlSurface(in: Circle(), camera: showingCamera)
        .accessibilityLabel(label)
        .fadedOut(buttonsHidden)
    }
}
