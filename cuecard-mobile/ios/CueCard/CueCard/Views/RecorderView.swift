import FirebaseAnalytics
import SwiftUI

/// Records a video with no script, opened from the library. The camera, its
/// controls and its Settings are the readers' own; there are only no words
/// over them. Its takes are filed together, under `TakeStore.noScriptID`.
struct RecorderView: View {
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
                RecorderHeader(isRecording: isRecording) {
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

/// Close, where a reader has it. Gone during a take, so a tap can't end one.
private struct RecorderHeader: View {
    let isRecording: Bool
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
            .readerControlSurface(in: Circle(), camera: true)
            .accessibilityLabel("Close")
            .fadedOut(isRecording)

            Spacer(minLength: 0)
        }
        .imageScale(.large)
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }
}
