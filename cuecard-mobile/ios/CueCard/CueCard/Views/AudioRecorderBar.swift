import SwiftUI

/// The microphone button's controls in a reader: Record and Stop, Pause while
/// recording, how long and how loud, which microphone, and before a take the
/// recorder's Settings and the script's Takes.
struct AudioRecorderBar: View {
    @ObservedObject var recorder: AudioRecorder
    /// Whose takes the Takes button shows.
    let scriptID: UUID
    /// Which reader it's in, for its Settings.
    let mode: ScriptMode
    /// The appearance the app is in, for the sheets opened from here.
    let settingsColorScheme: ColorScheme
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingSettings = false
    @State private var showingTakes = false

    private static let size: CGFloat = 44
    private var screen: String { mode == .cards ? "cards_audio" : "teleprompter_audio" }

    var body: some View {
        VStack(spacing: 8) {
            if let message = recorder.message {
                Text(message)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .readerControlSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous), camera: false)
                    .frame(maxWidth: 320)
                    .accessibilityAddTraits(.updatesFrequently)
                    .transition(.opacity)
            }

            HStack(spacing: 8) {
                if recorder.isRecording {
                    pauseButton
                        .transition(.opacity)
                } else {
                    settingsButton
                        .transition(.opacity)
                }
                recordOrStopButton
                status
                if !recorder.isRecording {
                    takesButton
                        .transition(.opacity)
                }
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
            .readerControlSurface(in: Capsule(), camera: false)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .fixedSize()
            .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
        }
        .animation(.easeInOut(duration: 0.3), value: recorder.message)
        .sheet(isPresented: $showingSettings) {
            SettingsView(page: .audio(mode))
                .presentationDetents([.medium, .large])
                .environmentObject(SettingsService.shared)
                .environment(\.colorScheme, settingsColorScheme)
                .preferredColorScheme(settingsColorScheme)
        }
        // A take played there leaves the session set up to play only.
        .sheet(isPresented: $showingTakes, onDismiss: { Task { await recorder.refresh() } }) {
            ScriptTakesSheet(scriptID: scriptID)
        }
    }

    private var settingsButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("audio_settings", screen: screen)
            showingSettings = true
        } label: {
            icon("gearshape")
        }
        .accessibilityLabel("Audio Settings")
    }

    private var takesButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("audio_takes", screen: screen)
            showingTakes = true
        } label: {
            icon("film.stack")
        }
        .accessibilityLabel("Takes")
    }

    private var pauseButton: some View {
        Button {
            AnalyticsEvents.logButtonClick(recorder.isPaused ? "audio_resume" : "audio_pause", screen: screen)
            if recorder.isPaused { recorder.record() } else { recorder.pause() }
        } label: {
            icon(recorder.isPaused ? "record.circle" : "pause.fill")
        }
        .accessibilityLabel(recorder.isPaused ? "Resume Recording" : "Pause Recording")
    }

    /// Red, like the camera's: a dot to record, a square to stop.
    private var recordOrStopButton: some View {
        let diameter = Self.size + 4
        return Button {
            if recorder.isRecording {
                AnalyticsEvents.logButtonClick("audio_stop", screen: screen)
                recorder.stop()
            } else {
                AnalyticsEvents.logButtonClick("audio_record", screen: screen)
                recorder.record()
            }
        } label: {
            ZStack {
                Circle().strokeBorder(AppColors.textPrimary(for: colorScheme).opacity(0.85), lineWidth: 2)
                RoundedRectangle(cornerRadius: recorder.isRecording ? 5 : diameter / 2)
                    .fill(Color(red: 0.96, green: 0.28, blue: 0.28))
                    .frame(width: recorder.isRecording ? diameter * 0.38 : diameter - 10,
                           height: recorder.isRecording ? diameter * 0.38 : diameter - 10)
            }
            .frame(width: diameter, height: diameter)
            .contentShape(Circle())
            .animation(.easeInOut(duration: 0.15), value: recorder.isRecording)
        }
        .disabled(!recorder.isReady && !recorder.isRecording)
        .opacity(recorder.isReady || recorder.isRecording ? 1 : 0.4)
        .accessibilityLabel(recorder.isRecording ? "Stop Recording" : "Record Audio")
    }

    /// The time and level while recording; which microphone before.
    private var status: some View {
        VStack(alignment: .leading, spacing: 2) {
            if recorder.isRecording {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(recorder.isPaused ? .yellow : .red)
                            .frame(width: 6, height: 6)
                        Text(TeleprompterParser.formatTime(Int(recorder.recordedDuration(at: context.date))))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                    }
                }
                LevelMeter(level: recorder.level)
                    .frame(width: 64, height: 6)
                    .accessibilityHidden(true)
            } else {
                Text("Audio Only")
                    .font(.subheadline.weight(.semibold))
            }
            if let name = recorder.microphoneName, !recorder.isRecording {
                Text(verbatim: name)
                    .font(.caption2)
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .lineLimit(1)
            }
        }
        .frame(minWidth: 72, maxWidth: 140, alignment: .leading)
        .padding(.trailing, recorder.isRecording ? 8 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(recorder.isRecording
                            ? (recorder.isPaused ? "Recording paused" : "Recording duration")
                            : "Audio Only")
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: Self.size, height: Self.size)
            .contentShape(Circle())
    }
}

/// How loud the microphone is, as a bar that fills.
private struct LevelMeter: View {
    let level: Double
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(AppColors.textSecondary(for: colorScheme).opacity(0.25))
                Capsule()
                    .fill(AppColors.green(for: colorScheme))
                    .frame(width: geometry.size.width * level)
                    .animation(.linear(duration: 0.08), value: level)
            }
        }
    }
}
