import SwiftUI

// The camera's and the audio recorder's controls, drawn the same in both: one
// capsule of glass with a symbol for each button, and the recording time above.

/// What a take is recorded with: the camera, or the microphone alone.
enum RecorderKind: String, Identifiable {
    case video, audio

    var id: String { rawValue }

    private static func key(for mode: ScriptMode) -> String { "reader_recorder_\(mode.rawValue)" }

    /// The one a reader was last left with, for it to open with again. Nil
    /// when it was left with neither.
    static func lastOpen(in mode: ScriptMode) -> RecorderKind? {
        UserDefaults.standard.string(forKey: key(for: mode)).flatMap(RecorderKind.init)
    }

    /// Keeps what was just opened in a reader, or nil once it's closed there.
    static func setLastOpen(_ kind: RecorderKind?, in mode: ScriptMode) {
        UserDefaults.standard.set(kind?.rawValue, forKey: key(for: mode))
    }
}

enum RecorderControls {
    static let buttonSize: CGFloat = 44
    static let recordButtonSize: CGFloat = 52
    /// Between the capsules stacked at the bottom of a reader: any note, the
    /// recording time, Voice Control, then the recorder's or camera's buttons.
    static let stackSpacing: CGFloat = 13

    /// A button's symbol, on the capsule's own surface, with a full tap target.
    static func icon(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: buttonSize, height: buttonSize)
            .contentShape(Circle())
    }

    /// Pause while recording, and play to pick a paused take up again.
    static func pauseIcon(isPaused: Bool) -> some View {
        icon(isPaused ? "play.fill" : "pause.fill")
    }
}

/// A red dot to record, which becomes a square to stop.
struct RecordButtonLabel: View {
    let isRecording: Bool
    /// The take is starting or being saved.
    var isBusy = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let diameter = RecorderControls.recordButtonSize
        let fill = isRecording ? diameter * 0.38 : diameter - 10
        ZStack {
            Circle().strokeBorder(AppColors.textPrimary(for: colorScheme).opacity(0.9), lineWidth: 2)
            if isBusy {
                ProgressView().tint(AppColors.textPrimary(for: colorScheme))
            } else {
                RoundedRectangle(cornerRadius: isRecording ? 5 : diameter / 2)
                    .fill(Color(red: 0.96, green: 0.28, blue: 0.28))
                    .frame(width: fill, height: fill)
            }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .opacity(isEnabled || isBusy ? 1 : 0.4)
    }
}

/// How long the take is so far, with a dot that's yellow while it's paused.
struct RecordingTime: View {
    let isPaused: Bool
    let duration: (Date) -> TimeInterval
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 7) {
                Circle().fill(isPaused ? .yellow : .red).frame(width: 6, height: 6)
                Text(TeleprompterParser.formatTime(Int(duration(context.date))))
                    .font(.theme(.caption).monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassedEffect(in: Capsule())
        }
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isPaused ? "Recording paused" : "Recording duration")
    }
}

/// The capsule of glass a recorder's buttons sit on.
private struct RecorderCapsule: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .tint(AppColors.textPrimary(for: colorScheme))
            .padding(.vertical, 6)
            .padding(.horizontal, 10)
            .glassedEffect(in: Capsule())
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .fixedSize()
    }
}

extension View {
    func recorderCapsule() -> some View { modifier(RecorderCapsule()) }
}
