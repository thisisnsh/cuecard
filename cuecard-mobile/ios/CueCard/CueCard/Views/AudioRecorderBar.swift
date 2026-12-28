import SwiftUI

/// The microphone button's controls in a reader, like the camera's: Record
/// and Stop between the recorder's Settings and the script's Takes, or while
/// recording, between Pause and how loud it is.
struct AudioRecorderBar: View {
    @ObservedObject var recorder: AudioRecorder
    /// Whose takes the Takes button shows.
    let scriptID: UUID
    /// Which reader it's in, for its Settings. Nil without a script.
    let mode: ScriptMode?
    /// The appearance the app is in, for the sheets opened from here.
    let settingsColorScheme: ColorScheme
    /// The reader's, so Tips in the recorder's Settings replays the reader's.
    let walkthrough: Walkthrough?
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingSettings = false
    @State private var showingTakes = false

    private var screen: String {
        switch mode {
        case .teleprompter: "teleprompter_audio"
        case .cards: "cards_audio"
        case nil: "audio_recorder"
        }
    }

    var body: some View {
        // Three places, recording or not, so the capsule keeps its size.
        HStack(spacing: 8) {
            if recorder.isRecording {
                pauseButton
                    .transition(.opacity)
            } else {
                settingsButton
                    .transition(.opacity)
            }
            recordOrStopButton
            if recorder.isRecording {
                level
                    .transition(.opacity)
            } else {
                takesButton
                    .transition(.opacity)
            }
        }
        .recorderCapsule()
        .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
        .sheet(isPresented: $showingSettings) {
            SettingsView(page: .audio(mode), walkthrough: walkthrough, appColorScheme: settingsColorScheme)
                .presentationDetents([.medium, .large])
                .environmentObject(SettingsService.shared)
        }
        // A take played there leaves the session set up to play only.
        .sheet(isPresented: $showingTakes, onDismiss: { Task { await recorder.refresh() } }) {
            ScriptTakesSheet(scriptID: scriptID)
                .environment(\.colorScheme, settingsColorScheme)
                .preferredColorScheme(settingsColorScheme)
        }
    }

    private var settingsButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("audio_settings", screen: screen)
            showingSettings = true
        } label: {
            RecorderControls.icon("gearshape")
        }
        .accessibilityLabel("Audio Settings")
    }

    private var takesButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("audio_takes", screen: screen)
            showingTakes = true
        } label: {
            RecorderControls.icon("film.stack")
        }
        .accessibilityLabel("Takes")
    }

    private var pauseButton: some View {
        Button {
            AnalyticsEvents.logButtonClick(recorder.isPaused ? "audio_resume" : "audio_pause", screen: screen)
            if recorder.isPaused { recorder.record() } else { recorder.pause() }
        } label: {
            RecorderControls.pauseIcon(isPaused: recorder.isPaused)
        }
        .accessibilityLabel(recorder.isPaused ? "Resume Recording" : "Pause Recording")
    }

    private var recordOrStopButton: some View {
        Button {
            if recorder.isRecording {
                AnalyticsEvents.logButtonClick("audio_stop", screen: screen)
                recorder.stop()
            } else {
                AnalyticsEvents.logButtonClick("audio_record", screen: screen)
                recorder.record()
            }
        } label: {
            RecordButtonLabel(isRecording: recorder.isRecording)
        }
        .disabled(!recorder.isReady && !recorder.isRecording)
        .accessibilityLabel(recorder.isRecording ? "Stop Recording" : "Record Audio")
    }

    /// How loud the microphone is: a waveform that fills, not a button.
    private var level: some View {
        Image(systemName: "waveform", variableValue: recorder.isPaused ? 0 : recorder.level)
            .foregroundStyle(AppColors.green(for: colorScheme))
            .frame(width: RecorderControls.buttonSize, height: RecorderControls.buttonSize)
            .accessibilityHidden(true)
    }
}

/// The audio recorder's time, with any note above it, for just above Voice
/// Control at the bottom of a reader, where the camera's go. Takes no room
/// while there's neither, and never takes touches.
struct AudioRecorderStatus: View {
    @ObservedObject var recorder: AudioRecorder
    /// Off where the time is shown elsewhere.
    var showsTime = true
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            if let message = recorder.message {
                Text(message)
                    .font(.theme(.caption2))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .glassedEffect(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(maxWidth: 320)
                    .padding(.horizontal, 12)
                    .padding(.bottom, RecorderControls.stackSpacing)
                    .accessibilityAddTraits(.updatesFrequently)
                    .transition(.opacity)
            }
            if showsTime, recorder.isRecording {
                RecordingTime(isPaused: recorder.isPaused) { [recorder] in recorder.recordedDuration(at: $0) }
                    .padding(.bottom, RecorderControls.stackSpacing)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .animation(.easeInOut(duration: 0.3), value: recorder.message)
        .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
        .allowsHitTesting(false)
    }
}
