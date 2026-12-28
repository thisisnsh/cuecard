import FirebaseAnalytics
import SwiftUI

/// Records a video or audio with no script, opened from the library. The
/// camera and the microphone, their controls and their Settings are the
/// readers' own; there are only no words over them. Its takes are filed
/// together, under `TakeStore.noScriptID`.
struct RecorderView: View {
    let kind: RecorderKind

    var body: some View {
        switch kind {
        case .video: VideoRecorderView()
        case .audio: AudioRecorderView()
        }
    }
}

private struct VideoRecorderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var deviceColorScheme
    /// Turned on once the screen is up, as a reader turns it on.
    @State private var showingCamera = false
    /// A take is under way, paused or not.
    @State private var isRecording = false

    var body: some View {
        CameraRecordingView(isPresented: $showingCamera, scriptID: TakeStore.noScriptID,
                            // Its only Settings are the camera's, from its gear.
                            showingSettings: .constant(false), settingsPage: .camera(nil),
                            settingsColorScheme: deviceColorScheme, walkthrough: nil,
                            isAdjustingMargins: false, onAdjustMargins: {},
                            isRecording: $isRecording) {
            GeometryReader { geometry in
                ZStack {
                    AppColors.background(for: .dark)
                        .ignoresSafeArea()

                    // There are no words to dim it for.
                    CameraBackground(isDimmed: false)

                    VStack(spacing: 0) {
                        Color.clear
                            .contentShape(Rectangle())
                            .fullScreenCameraGestures(isPinching: .constant(false))
                        CameraRecorderStatus()
                        CameraButtonRow()
                    }
                    .padding(.bottom, readerBottomPadding(safeArea: geometry.safeAreaInsets.bottom))
                }
            }
            .cameraArea()
            .safeAreaInset(edge: .top, spacing: 0) {
                RecorderHeader(isRecording: isRecording, overCamera: true) {
                    AnalyticsEvents.logButtonClick("recorder_close", screen: "video_recorder")
                    dismiss()
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            showingCamera = true
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: "video_recorder",
                AnalyticsParameterScreenClass: "RecorderView"
            ])
        }
    }
}

private struct AudioRecorderView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var recorder = AudioRecorder()

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                time
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                AudioRecorderStatus(recorder: recorder, showsTime: false)
                AudioRecorderBar(recorder: recorder, scriptID: TakeStore.noScriptID, mode: nil,
                                 settingsColorScheme: colorScheme, walkthrough: nil)
                    .padding(.horizontal, 20)
            }
            .padding(.bottom, readerBottomPadding(safeArea: geometry.safeAreaInsets.bottom))
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            RecorderHeader(isRecording: recorder.isRecording, overCamera: false) {
                AnalyticsEvents.logButtonClick("recorder_close", screen: "audio_recorder")
                dismiss()
            }
        }
        .background(AppColors.background(for: colorScheme).ignoresSafeArea())
        .task { await recorder.prepare(scriptID: TakeStore.noScriptID, title: "") }
        .onAppear {
            // Recording is a stretch without touching the screen.
            UIApplication.shared.isIdleTimerDisabled = true
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: "audio_recorder",
                AnalyticsParameterScreenClass: "RecorderView"
            ])
        }
        .onDisappear {
            recorder.close()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    /// How long the take is so far, in the middle of the screen, where a
    /// reader has its script.
    private var time: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Text(TeleprompterParser.formatTime(Int(recorder.recordedDuration(at: context.date))))
                .font(.system(size: 64, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(recorder.isRecording && !recorder.isPaused
                                 ? AppColors.textPrimary(for: colorScheme)
                                 : AppColors.textSecondary(for: colorScheme))
                .padding(.horizontal, 20)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(recorder.isPaused ? "Recording paused" : "Recording duration")
    }
}

/// Close, where a reader has it. Gone during a take, so a tap can't end one.
private struct RecorderHeader: View {
    let isRecording: Bool
    let overCamera: Bool
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .headerSymbol()
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .frame(width: readerButtonSize, height: readerButtonSize)
                    .contentShape(Rectangle())
            }
            .readerControlSurface(in: Circle(), camera: overCamera)
            .accessibilityLabel("Close")
            .fadedOut(isRecording)

            Spacer(minLength: 0)
        }
        .imageScale(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }
}
