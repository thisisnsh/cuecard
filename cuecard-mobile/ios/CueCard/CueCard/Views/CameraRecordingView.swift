import AVFoundation
import AVKit
import Observation
import SwiftUI

/// Keeps the reader full screen and shows the camera filling the screen
/// under the reader's words. The reader is never replaced, so its scroll
/// position and controls survive turning the camera on and off.
///
/// The reader draws the picture with `CameraBackground`, under everything
/// else, and hands its touches over to focus and zoom. It marks its area
/// below the header with `cameraArea()`, and the camera's buttons go in the
/// room it leaves with `CameraButtonRow`. The recording time and any note
/// go in the reader's own stack of controls, as `CameraRecorderStatus`.
///
/// The reader's Settings open from here too, so Show All Settings can show
/// the camera's for the camera on screen. The camera's own open from the
/// gear in its row.
struct CameraRecordingView<Content: View>: View {
    @Binding var isPresented: Bool
    let scriptID: UUID?
    /// The reader's Settings are open.
    @Binding var showingSettings: Bool
    /// Which reader's Settings they are.
    let settingsPage: SettingsPage
    /// The appearance the app is in. The reader turns dark over the camera,
    /// but its Settings stay like every other sheet.
    let settingsColorScheme: ColorScheme
    let walkthrough: Walkthrough?
    /// Opens the ruler for the reader's margins, in place of its Settings.
    let onAdjustMargins: () -> Void
    /// The ruler is open: the camera's buttons step aside, clear of its handles.
    let isAdjustingMargins: Bool
    /// Lets the reader start and pause the recording from its own buttons.
    let link: CameraLink?
    /// Called after the camera's record, pause or stop button is tapped.
    let onControl: (CameraLink.Control) -> Void
    /// A take is under way, paused or not: the reader hides its own buttons
    /// meanwhile.
    @Binding var isRecording: Bool
    /// How far the camera's buttons have dropped, into the place of
    /// the reader's own controls while those are hidden.
    let controlsDrop: CGFloat
    @ViewBuilder let content: () -> Content
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var recorder = CameraRecorder()
    @State private var area = CameraArea()
    @State private var fullScreen = FullScreenCamera()
    /// The script's takes are open: the camera rests meanwhile, so a take
    /// plays without it listening.
    @State private var showingTakes = false
    @State private var previousIdleTimerDisabled = false

    init(isPresented: Binding<Bool>, scriptID: UUID?,
         showingSettings: Binding<Bool>, settingsPage: SettingsPage, settingsColorScheme: ColorScheme,
         walkthrough: Walkthrough?,
         isAdjustingMargins: Bool, onAdjustMargins: @escaping () -> Void,
         link: CameraLink? = nil,
         isRecording: Binding<Bool> = .constant(false),
         controlsDrop: CGFloat = 0,
         onControl: @escaping (CameraLink.Control) -> Void = { _ in },
         @ViewBuilder content: @escaping () -> Content) {
        _isPresented = isPresented
        self.scriptID = scriptID
        _showingSettings = showingSettings
        self.settingsPage = settingsPage
        self.settingsColorScheme = settingsColorScheme
        self.walkthrough = walkthrough
        self.isAdjustingMargins = isAdjustingMargins
        self.onAdjustMargins = onAdjustMargins
        self.link = link
        _isRecording = isRecording
        self.controlsDrop = controlsDrop
        self.onControl = onControl
        self.content = content
    }

    private var marginsAdjuster: MarginsAdjuster? {
        guard case .reader(let mode) = settingsPage else { return nil }
        return MarginsAdjuster(mode: mode) {
            // First, so the reader knows why its Settings closed.
            onAdjustMargins()
            showingSettings = false
        }
    }

    /// The camera's own Settings, for this reader, or without one.
    private var cameraSettingsPage: SettingsPage {
        if case .reader(let mode) = settingsPage { return .camera(mode) }
        return .camera(nil)
    }

    var body: some View {
        let isShown = isPresented && !area.rect.isEmpty
        content()
            .environment(\.reportCameraArea, CameraAreaReporter(area: { [area] in area.rect = $0 },
                                                                 row: { [area] in area.row = $0 }))
            .environment(\.fullScreenCamera, isShown ? fullScreen : nil)
            .overlay(alignment: .topLeading) {
                if isShown {
                    GeometryReader { geometry in
                        FullScreenCameraControls(recorder: recorder, camera: fullScreen, area: area,
                                                 drop: controlsDrop,
                                                 origin: geometry.frame(in: .global).origin,
                                                 scriptID: scriptID, showingTakes: $showingTakes,
                                                 showingSettings: showingSettings,
                                                 settingsPage: cameraSettingsPage,
                                                 settingsColorScheme: settingsColorScheme,
                                                 walkthrough: walkthrough,
                                                 onControl: onControl)
                    }
                    .fadedOut(isAdjustingMargins)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPresented)
            // Half height, over the reader and the live picture, so a change
            // shows as it's made.
            .sheet(isPresented: $showingSettings) {
                SettingsView(page: settingsPage, camera: isPresented ? recorder : nil,
                             walkthrough: walkthrough, appColorScheme: settingsColorScheme)
                    .presentationDetents([.medium, .large])
                    .environment(\.marginsAdjuster, marginsAdjuster)
                    // Passed on by hand: a reader's full screen cover may not.
                    .environmentObject(SettingsService.shared)
            }
            .onChange(of: recorder.isRecording, initial: true) { _, recording in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isRecording = recording }
            }
            .onChange(of: fullScreen.watchedTakeID) { _, id in
                if id != nil { showingTakes = true }
            }
            .onAppear {
                link?.recorder = recorder
                fullScreen.recorder = recorder
            }
            .task(id: isPresented) {
                if isPresented {
                    previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
                    UIApplication.shared.isIdleTimerDisabled = true
                    await recorder.prepare(scriptID: scriptID)
                } else {
                    showingTakes = false
                    recorder.suspend()
                }
            }
            .onChange(of: isPresented) { _, presented in
                if !presented {
                    UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
                }
            }
            .onChange(of: showingTakes) { _, showing in
                if !showing { fullScreen.watchedTakeID = nil }
                guard isPresented else { return }
                if showing {
                    recorder.suspend()
                } else {
                    Task {
                        guard isPresented, !showingTakes else { return }
                        await recorder.prepare(scriptID: scriptID)
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard isPresented, !showingTakes else { return }
                if phase == .background {
                    recorder.suspend()
                } else if phase == .active {
                    Task {
                        guard isPresented, !showingTakes else { return }
                        await recorder.prepare(scriptID: scriptID)
                    }
                }
            }
            .onDisappear {
                recorder.suspend()
                if isPresented {
                    UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
                }
            }
    }
}

/// Ties a reader's play and pause to the camera's recording. The reader
/// starts and pauses the camera through it; the camera's own buttons reach
/// the reader through `CameraRecordingView`'s `onControl`.
@MainActor
final class CameraLink {
    enum Control { case record, pause, stop }

    fileprivate weak var recorder: CameraRecorder?

    /// Starts a recording, or resumes a paused one.
    func record() { recorder?.record() }

    func pause() { recorder?.setPaused(true) }
}

extension View {
    /// A quiet, shared surface for controls over a live camera image.
    func cameraControlSurface<S: Shape>(in shape: S) -> some View {
        modifier(CameraControlSurface(shape: shape))
    }

    @ViewBuilder
    func readerControlSurface<S: Shape>(in shape: S, camera: Bool, filled: Bool = false) -> some View {
        if camera {
            if filled { self } else { cameraControlSurface(in: shape) }
        } else {
            glassedEffect(in: shape)
        }
    }

    /// Marks the reader below its header: where the camera's controls go.
    func cameraArea() -> some View { modifier(CameraAreaMarker(kind: .area)) }
}

/// Room a reader leaves for the camera's buttons, just above its own. There
/// only while the camera is on.
struct CameraButtonRow: View {
    var body: some View {
        // The record button, with the capsule's 6 points above and below.
        Color.clear
            .frame(height: 64)
            .modifier(CameraAreaMarker(kind: .row))
            .allowsHitTesting(false)
    }
}

/// The camera's recording time, with any note and what a touch held or let go
/// of above it, for just above Voice Control at the bottom of a reader. Takes
/// no room while there's nothing to show, and only Watch, on a take just
/// saved, takes touches.
struct CameraRecorderStatus: View {
    @Environment(\.fullScreenCamera) private var camera

    var body: some View {
        if let camera, let recorder = camera.recorder {
            CameraStatusStack(recorder: recorder, camera: camera)
        }
    }
}

private struct CameraStatusStack: View {
    /// What there is to show.
    private struct Shown: Equatable {
        var message: String?
        var savedTakeID: String?
        var needsMoreLight = false
        var focus: CameraCapture.Focus?
        var isRecording = false
    }

    @ObservedObject var recorder: CameraRecorder
    let camera: FullScreenCamera
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kept here so each change is animated for the whole reader, which makes
    /// room for it.
    @State private var shown = Shown()

    private var current: Shown {
        Shown(message: recorder.message, savedTakeID: recorder.savedTakeID, needsMoreLight: recorder.cinematicNeedsMoreLight,
              focus: camera.mark.flatMap { $0.focus == .point ? nil : $0.focus },
              isRecording: recorder.isRecording)
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let message = shown.message {
                    if let takeID = shown.savedTakeID {
                        watchButton(message, takeID: takeID)
                    } else {
                        CameraButtons.message(message, lineLimit: 4)
                            .frame(maxWidth: 320)
                    }
                }
                if shown.needsMoreLight {
                    CameraButtons.message(String(localized: "More light is needed for the Cinematic depth effect."), lineLimit: 3)
                        .frame(maxWidth: 320)
                }
                if let focus = shown.focus {
                    Text(focus == .locked ? "Focus Locked" : "Automatic Focus")
                        .font(.theme(.caption).weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.yellow, in: Capsule())
                }
                if shown.isRecording {
                    RecordingTime(isPaused: recorder.isPaused) { [recorder] in recorder.recordedDuration(at: $0) }
                }
            }
            .padding(.bottom, RecorderControls.stackSpacing)
            .transition(.opacity)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .allowsHitTesting(shown.savedTakeID != nil)
        .onChange(of: current, initial: true) { _, current in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { shown = current }
        }
    }

    /// That the take was saved, and a way to play it.
    private func watchButton(_ message: String, takeID: String) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_watch_take", screen: "camera")
            camera.watchedTakeID = takeID
        } label: {
            HStack(spacing: 10) {
                Text(message)
                Label("Watch", systemImage: "play.fill")
                    .fontWeight(.semibold)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white, in: Capsule())
            }
            .font(.theme(.footnote))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 6)
            .cameraControlSurface(in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

private struct CameraControlSurface<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.background {
            shape.fill(.black.opacity(reduceTransparency ? 1 : 0.56))
                .overlay(shape.stroke(.white.opacity(0.12), lineWidth: 0.5))
        }
    }
}

private struct CameraAreaMarker: ViewModifier {
    enum Kind { case area, row }

    let kind: Kind
    @Environment(\.reportCameraArea) private var report

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.frame(in: .global), initial: true) { _, frame in
                    switch kind {
                    case .area: report.area(frame)
                    case .row: report.row(frame)
                    }
                }
            }
        }
        // The buttons go once the room for their row is gone.
        .onDisappear { if kind == .row { report.row(.zero) } }
    }
}

/// The reader's area below its header, in global coordinates. Read only by
/// the camera's controls, so the reader doesn't redraw when it moves.
@MainActor @Observable
private final class CameraArea {
    var rect = CGRect.zero
    /// Where the buttons go; empty until the reader has made room.
    var row = CGRect.zero
}

private struct CameraAreaReporter {
    var area: @MainActor (CGRect) -> Void = { _ in }
    var row: @MainActor (CGRect) -> Void = { _ in }
}

private struct CameraAreaKey: EnvironmentKey {
    static let defaultValue = CameraAreaReporter()
}

private struct FullScreenCameraKey: EnvironmentKey {
    static let defaultValue: FullScreenCamera? = nil
}

private extension EnvironmentValues {
    var reportCameraArea: CameraAreaReporter {
        get { self[CameraAreaKey.self] }
        set { self[CameraAreaKey.self] = newValue }
    }

    /// There only while the camera is on.
    var fullScreenCamera: FullScreenCamera? {
        get { self[FullScreenCameraKey.self] }
        set { self[FullScreenCameraKey.self] = newValue }
    }
}

/// The camera filling the screen, and what the reader's touches do to it: a
/// tap focuses there, touch and hold locks focus and brightness, and a pinch
/// zooms. Points are in global coordinates.
@MainActor @Observable
final class FullScreenCamera {
    /// Where the reader last focused, and what it did, for the square.
    struct Mark: Equatable {
        let id = UUID()
        let point: CGPoint
        let focus: CameraCapture.Focus
    }

    @ObservationIgnored fileprivate weak var recorder: CameraRecorder?
    /// The full-screen picture, to find the camera's point under a touch.
    @ObservationIgnored fileprivate weak var preview: UIView?
    /// Where the sun beside the square takes its drags.
    @ObservationIgnored fileprivate var sunFrame = CGRect.zero
    /// The zoom when a pinch began.
    @ObservationIgnored private var pinchStart: Double?
    /// The exposure when a drag on the sun began.
    @ObservationIgnored private var exposureStart: Float?
    fileprivate(set) var mark: Mark?
    /// Brighter or darker than the camera chooses, in stops, as the sun
    /// beside the square shows it.
    fileprivate(set) var exposure: Float = 0
    /// The sun is being dragged: the square stays until it's let go.
    fileprivate(set) var isAdjustingExposure = false
    /// Counts the drags on the sun, so the square fades only after the last.
    fileprivate(set) var exposureDrags = 0
    /// The take Watch was tapped for, until the takes have closed.
    fileprivate(set) var watchedTakeID: String?

    /// How far the sun moves for one stop of exposure.
    static let pointsPerStop: CGFloat = 40

    /// The sun is showing there, and the touch is its own.
    fileprivate func isOnSun(_ point: CGPoint) -> Bool {
        guard let mark, mark.focus != .automatic else { return false }
        return sunFrame.contains(point)
    }

    func focus(at point: CGPoint, locks: Bool) {
        guard let recorder, let preview, let layer = preview.layer as? AVCaptureVideoPreviewLayer else { return }
        let local = preview.convert(point, from: nil)
        // On the picture, not the dark space beside it.
        let picture = layer.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard picture.contains(local) else { return }
        // Turned and mirrored as the picture is.
        let cameraPoint = layer.captureDevicePointConverted(fromLayerPoint: local)
        AnalyticsEvents.logButtonClick(locks ? "camera_focus_lock" : "camera_focus", screen: "camera")
        Task {
            guard let focus = await recorder.focus(at: cameraPoint, locks: locks) else { return }
            exposure = recorder.exposure
            withAnimation(.easeOut(duration: 0.15)) { mark = Mark(point: point, focus: focus) }
        }
    }

    /// Follows a drag on the sun beside the square, as in the Camera app:
    /// up is brighter, down darker. `translation` is how far it has moved
    /// down since it began.
    func adjustExposure(by translation: CGFloat, ended: Bool) {
        guard let recorder else { return }
        let start = exposureStart ?? recorder.exposure
        exposureStart = ended ? nil : start
        let range = CameraSettings.exposureRange
        // In tenths of a stop, so exactly zero can be found again.
        let stops = ((start - Float(translation / Self.pointsPerStop)) * 10).rounded() / 10
        exposure = min(max(stops, range.lowerBound), range.upperBound)
        if ended {
            finishExposureDrag()
        } else {
            recorder.setExposure(exposure, saves: false)
            isAdjustingExposure = true
        }
    }

    /// The sun was let go, or its drag was cut short: keep where it is.
    func finishExposureDrag() {
        guard isAdjustingExposure || exposureStart != nil else { return }
        exposureStart = nil
        isAdjustingExposure = false
        exposureDrags += 1
        recorder?.setExposure(exposure, saves: true)
        AnalyticsEvents.logButtonClick("camera_exposure", screen: "camera", parameters: ["value": "\(exposure)"])
    }

    /// One step brighter or darker, for VoiceOver.
    func stepExposure(by stops: Float) {
        guard let recorder else { return }
        let range = CameraSettings.exposureRange
        exposure = min(max(((recorder.exposure + stops) * 10).rounded() / 10, range.lowerBound), range.upperBound)
        recorder.setExposure(exposure, saves: true)
        exposureDrags += 1
    }

    /// Follows a pinch: `scale` is how far it has spread since it began.
    func zoom(by scale: CGFloat, ended: Bool) {
        guard let recorder else { return }
        let start = pinchStart ?? recorder.zoom
        pinchStart = ended ? nil : start
        recorder.setZoom(start * Double(scale))
        if ended { AnalyticsEvents.logButtonClick("camera_pinch_zoom", screen: "camera") }
    }

    fileprivate func resetFocus() {
        mark = nil
        isAdjustingExposure = false
        exposureStart = nil
        recorder?.resetFocus()
    }

    fileprivate func clear(_ mark: Mark) {
        guard self.mark == mark else { return }
        withAnimation(.easeOut(duration: 0.3)) { self.mark = nil }
    }

    fileprivate func clearMark() {
        mark = nil
        isAdjustingExposure = false
        exposureStart = nil
    }
}

/// The camera filling the screen, for the reader to draw under everything
/// else, past the safe area. It draws nothing while the camera is off.
struct CameraBackground: View {
    /// Dimmed behind the words as far as Camera Visibility says.
    var isDimmed = true
    @Environment(\.fullScreenCamera) private var camera

    var body: some View {
        if let camera, let recorder = camera.recorder {
            FullScreenCameraPicture(recorder: recorder, camera: camera, isDimmed: isDimmed)
                .transition(.opacity)
        }
    }
}

private struct FullScreenCameraPicture: View {
    @ObservedObject var recorder: CameraRecorder
    let camera: FullScreenCamera
    let isDimmed: Bool
    @EnvironmentObject private var settingsService: SettingsService

    var body: some View {
        CameraPreview(session: recorder.capture.session, device: recorder.device,
                      isSwitching: recorder.isSwitchingCamera) { [camera] in camera.preview = $0 }
            .background(.black)
            // Dimmed only as far as the reader chose in the camera's
            // settings: at full visibility, the picture as it's recorded.
            // This affects only the preview, not the take.
            .overlay(.black.opacity(isDimmed ? 1 - settingsService.settings.cameraVisibility : 0))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Hands the full-screen camera, while it's on, to a view the reader builds
/// in its own body, which can't read the environment the camera sets.
struct WithFullScreenCamera<Content: View>: View {
    @Environment(\.fullScreenCamera) private var camera
    @ViewBuilder let content: (FullScreenCamera?) -> Content

    var body: some View { content(camera) }
}

extension View {
    /// While the camera fills the screen, a tap here focuses it, touch and
    /// hold locks focus and brightness, and a pinch zooms, as they do over
    /// the teleprompter's script. For a reader drawn in SwiftUI, over a part
    /// of it with no buttons, and off while there are any. `isPinching` is
    /// true while a pinch is under way.
    func fullScreenCameraGestures(isPinching: Binding<Bool>, isEnabled: Bool = true) -> some View {
        modifier(FullScreenCameraGestures(isPinching: isPinching, isEnabled: isEnabled))
    }
}

private struct FullScreenCameraGestures: ViewModifier {
    @Binding var isPinching: Bool
    let isEnabled: Bool
    @Environment(\.fullScreenCamera) private var camera

    func body(content: Content) -> some View {
        content.background {
            CameraTouchArea(camera: isEnabled ? camera : nil) { isPinching = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Follows touches that land within it, whatever is drawn over it. SwiftUI's
/// own gestures lose a tap to the reader's scroll views and swipes, so these
/// are UIKit's, on the reader's whole view, and recognized alongside them.
private struct CameraTouchArea: UIViewRepresentable {
    let camera: FullScreenCamera?
    let onPinching: (Bool) -> Void

    func makeUIView(context: Context) -> AreaView { AreaView() }

    func updateUIView(_ view: AreaView, context: Context) {
        view.onPinching = onPinching
        view.camera = camera
    }

    static func dismantleUIView(_ view: AreaView, coordinator: ()) {
        view.detach()
    }

    final class AreaView: UIView, UIGestureRecognizerDelegate {
        var onPinching: (Bool) -> Void = { _ in }
        /// There only while the camera is on.
        var camera: FullScreenCamera? {
            didSet { gestures.forEach { $0.isEnabled = camera != nil } }
        }
        private var gestures: [UIGestureRecognizer] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            gestures = [
                UITapGestureRecognizer(target: self, action: #selector(handleTap(_:))),
                UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:))),
                UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
            ]
            for gesture in gestures {
                gesture.cancelsTouchesInView = false
                gesture.isEnabled = false
                gesture.delegate = self
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            // The reader's own view, not the window, so a sheet over the
            // reader keeps its touches.
            let controller = sequence(first: self as UIResponder, next: \.next).lazy
                .compactMap { $0 as? UIViewController }.first
            guard let reader = controller?.view else { return }
            gestures.forEach(reader.addGestureRecognizer)
        }

        func detach() {
            for gesture in gestures { gesture.view?.removeGestureRecognizer(gesture) }
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            bounds.contains(touch.location(in: self)) && camera?.isOnSun(touch.location(in: nil)) == false
        }

        /// Alongside the reader's own gestures, but one of these at a time.
        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !gestures.contains(other)
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            camera?.focus(at: gesture.location(in: nil), locks: false)
        }

        @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began else { return }
            camera?.focus(at: gesture.location(in: nil), locks: true)
        }

        @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
            switch gesture.state {
            case .began:
                onPinching(true)
            case .changed:
                camera?.zoom(by: gesture.scale, ended: false)
            case .ended, .cancelled, .failed:
                camera?.zoom(by: gesture.scale, ended: true)
                onPinching(false)
            default:
                break
            }
        }
    }
}

/// The camera's controls: its buttons in the row the reader left for them,
/// and a square where the reader last focused. The reader takes every other
/// touch.
private struct FullScreenCameraControls: View {
    @ObservedObject var recorder: CameraRecorder
    let camera: FullScreenCamera
    let area: CameraArea
    /// How far below their place the buttons are drawn.
    let drop: CGFloat
    /// The space it's drawn in, in global coordinates.
    let origin: CGPoint
    /// Whose takes the Takes button shows; none without a script.
    let scriptID: UUID?
    @Binding var showingTakes: Bool
    /// The reader's Settings are open over the camera.
    let showingSettings: Bool
    /// The camera's own Settings, opened from its gear.
    let settingsPage: SettingsPage
    let settingsColorScheme: ColorScheme
    /// The reader's, so Tips in the camera's Settings replays the reader's.
    let walkthrough: Walkthrough?
    let onControl: (CameraLink.Control) -> Void
    @State private var showingCameraSettings = false

    var body: some View {
        let row = area.row.offsetBy(dx: -origin.x, dy: -origin.y)
        let area = area.rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let buttons = CameraButtons(recorder: recorder, onControl: onControl)
        ZStack(alignment: .topLeading) {
            if let mark = camera.mark, mark.focus != .automatic {
                let point = CGPoint(x: mark.point.x - origin.x, y: mark.point.y - origin.y)
                FocusSquare()
                    .id(mark.id)
                    .position(point)
                    .transition(.opacity)
                ExposureSun(camera: camera)
                    .position(x: sunX(beside: point.x, in: area), y: point.y)
                    .transition(.opacity)
            }

            // Not recording: settings and flip before record, zoom and takes
            // after. Recording, only what works then: pause before and zoom
            // after. Zoom is always there, at 1× for a camera with no other
            // stops, so the capsule keeps its size.
            if !row.isEmpty {
                HStack(spacing: 8) {
                    if recorder.isRecording {
                        buttons.pause()
                            .transition(.opacity)
                    } else {
                        settingsButton
                            .transition(.opacity)
                        buttons.flip()
                            .transition(.opacity)
                    }
                    buttons.recordOrStop()
                    buttons.zoom()
                    if !recorder.isRecording {
                        takesButton
                            .transition(.opacity)
                    }
                }
                .recorderCapsule()
                .position(x: row.midX, y: row.midY)
                .offset(y: drop)
                // After the capsule and its place, so it grows and shrinks with
                // the buttons coming and going rather than jumping ahead of them.
                .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Not over Settings or Takes, where a press would act out of sight.
        .background {
            CaptureButtons(isEnabled: recorder.isReady && !showingSettings && !showingCameraSettings && !showingTakes,
                           onPress: buttons.pressedCaptureButton)
        }
        .task(id: SquareFade(mark: camera.mark?.id, adjusting: camera.isAdjustingExposure,
                             drags: camera.exposureDrags)) {
            // A square fades once it has shown where, and left time to drag
            // the sun beside it; a lock stays, and so does a square whose sun
            // is held.
            guard let mark = camera.mark, mark.focus != .locked, !camera.isAdjustingExposure else { return }
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            camera.clear(mark)
        }
        // Focus starts over with each camera, and each time it's turned on.
        .onAppear { camera.resetFocus() }
        .onDisappear { camera.resetFocus() }
        .onChange(of: recorder.device) { camera.clearMark() }
        .onChange(of: recorder.activeSettings) { camera.clearMark() }
        // Over the live picture, so a change shows as it's made, in the
        // app's theme rather than the reader's dark over the camera.
        .sheet(isPresented: $showingCameraSettings) {
            SettingsView(page: settingsPage, camera: recorder, walkthrough: walkthrough,
                         appColorScheme: settingsColorScheme)
                .presentationDetents([.medium, .large])
                .environmentObject(SettingsService.shared)
        }
        .sheet(isPresented: $showingTakes) {
            if let scriptID {
                ScriptTakesSheet(scriptID: scriptID, playing: camera.watchedTakeID)
                    .environment(\.colorScheme, settingsColorScheme)
                    .preferredColorScheme(settingsColorScheme)
            }
        }
    }

    /// What restarts the square's fade: a new square, or the sun picked up
    /// or let go.
    private struct SquareFade: Equatable {
        let mark: UUID?
        let adjusting: Bool
        let drags: Int
    }

    /// Where the sun goes beside a square at `x`: to its right, as in the
    /// Camera app, unless that's off the screen, then to its left.
    private func sunX(beside x: CGFloat, in area: CGRect) -> CGFloat {
        let distance = FocusSquare.size / 2 + 26
        let right = x + distance
        return right + 22 <= area.maxX ? right : x - distance
    }

    /// How the camera records, and whether the teleprompter follows it.
    /// Hidden mid-take: a new format would end it.
    private var settingsButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_settings", screen: "camera")
            showingCameraSettings = true
        } label: {
            RecorderControls.icon("gearshape")
        }
        .accessibilityLabel("Camera Settings")
    }

    /// The videos recorded with this script, in Photos.
    private var takesButton: some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_takes", screen: "camera")
            showingTakes = true
        } label: {
            RecorderControls.icon("film.stack")
        }
        .accessibilityLabel("Takes")
        .disabled(scriptID == nil)
    }
}

/// Starts and stops a take when a volume button is pressed, or the remote on
/// AirPods, wired headphones or a Bluetooth mic, as the Camera app does.
/// While it's off, those buttons do what they usually do.
private struct CaptureButtons: UIViewRepresentable {
    let isEnabled: Bool
    /// True when a take started, false when one ended, nil for neither.
    let onPress: () -> Bool?

    final class Coordinator {
        var onPress: () -> Bool? = { nil }
        var interaction: UIInteraction?
    }

    /// Lets every touch through to the camera and the reader below.
    final class PassThroughView: UIView {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = PassThroughView()
        view.isAccessibilityElement = false
        guard #available(iOS 17.2, *) else { return view }
        // AirPods would sound a photo's shutter; a video starts and ends with
        // its own sounds instead.
        if #available(iOS 26.0, *) { AVCaptureEventInteraction.defaultCaptureSoundDisabled = true }
        let coordinator = context.coordinator
        // Held weakly: the coordinator keeps the interaction, and through
        // `onPress` the recorder, so holding it here would keep the camera
        // around for good once the reader has closed.
        let interaction = AVCaptureEventInteraction { [weak coordinator] event in
            guard event.phase == .ended, let started = coordinator?.onPress() else { return }
            if #available(iOS 26.0, *), event.shouldPlaySound {
                event.play(started ? .beginVideoRecording : .endVideoRecording)
            }
        }
        view.addInteraction(interaction)
        coordinator.interaction = interaction
        update(context.coordinator)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        update(context.coordinator)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.onPress = { nil }
        if let interaction = coordinator.interaction { view.removeInteraction(interaction) }
        coordinator.interaction = nil
    }

    private func update(_ coordinator: Coordinator) {
        coordinator.onPress = onPress
        if #available(iOS 17.2, *), let interaction = coordinator.interaction as? AVCaptureEventInteraction {
            interaction.isEnabled = isEnabled
        }
    }
}

/// Where the camera focused, as in the Camera app.
private struct FocusSquare: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false

    static let size: CGFloat = 76

    var body: some View {
        Rectangle()
            .stroke(.yellow, lineWidth: 1.5)
            .frame(width: Self.size, height: Self.size)
            .scaleEffect(settled || reduceMotion ? 1 : 1.35)
            .onAppear {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { settled = true }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The Camera app's sun beside the focus square: drag it up to brighten the
/// picture, down to darken it. Its line shows while it's held.
private struct ExposureSun: View {
    let camera: FullScreenCamera
    /// Resets on its own when a drag is cut short, which skips its end.
    @GestureState private var isDragging = false

    var body: some View {
        let range = CameraSettings.exposureRange
        let track = CGFloat(range.upperBound - range.lowerBound) * FullScreenCamera.pointsPerStop
        let value = camera.exposure.formatted(.number.precision(.fractionLength(1)).sign(strategy: .always(includingZero: false)))
        ZStack {
            Capsule()
                .fill(.yellow)
                .frame(width: 1, height: track)
                .opacity(camera.isAdjustingExposure ? 1 : 0)
            Image(systemName: "sun.max.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.yellow)
                .shadow(color: .black.opacity(0.4), radius: 2)
                .offset(y: -CGFloat(camera.exposure) * FullScreenCamera.pointsPerStop)
        }
        .animation(.easeOut(duration: 0.15), value: camera.isAdjustingExposure)
        // The whole of the sun's travel takes the drag.
        .frame(width: 44, height: track + 44)
        .contentShape(Rectangle())
        .background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.frame(in: .global), initial: true) { _, frame in
                    camera.sunFrame = frame
                }
            }
        }
        .gesture(DragGesture(minimumDistance: 0)
            .updating($isDragging) { _, dragging, _ in dragging = true }
            .onChanged { camera.adjustExposure(by: $0.translation.height, ended: false) }
            .onEnded { camera.adjustExposure(by: $0.translation.height, ended: true) })
        .onChange(of: isDragging) { _, dragging in
            if !dragging { camera.finishExposureDrag() }
        }
        .accessibilityElement()
        .accessibilityLabel("Exposure")
        .accessibilityValue(Text(verbatim: value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: camera.stepExposure(by: 0.5)
            case .decrement: camera.stepExposure(by: -0.5)
            @unknown default: break
            }
        }
    }
}

/// The camera's buttons. Built afresh by views that observe the recorder.
@MainActor
private struct CameraButtons {
    let recorder: CameraRecorder
    let onControl: (CameraLink.Control) -> Void

    static func message(_ message: String, lineLimit: Int) -> some View {
        Text(message)
            .font(.theme(.caption2))
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .cameraControlSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityAddTraits(.updatesFrequently)
    }

    func flip() -> some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_flip", screen: "camera")
            Task { await recorder.switchCamera() }
        } label: {
            RecorderControls.icon("arrow.triangle.2.circlepath.camera")
        }
        .accessibilityLabel("Flip Camera")
        .disabled(!recorder.isReady || recorder.isBusy || recorder.isRecording)
    }

    /// A familiar red shutter becomes a stop square during a take.
    func recordOrStop() -> some View {
        Button {
            if recorder.isRecording {
                AnalyticsEvents.logButtonClick("camera_stop", screen: "camera")
                stopRecording()
            } else {
                AnalyticsEvents.logButtonClick("camera_record", screen: "camera")
                startRecording()
            }
        } label: {
            RecordButtonLabel(isRecording: recorder.isRecording, isBusy: recorder.isBusy)
        }
        .accessibilityLabel(recorder.isRecording ? "Stop Recording" : "Record Video")
        .disabled(recorder.isBusy || (!recorder.isRecording && !recorder.isReady))
    }

    private func startRecording() {
        recorder.start()
        onControl(.record)
    }

    private func stopRecording() {
        recorder.stop()
        onControl(.stop)
    }

    /// What the record button does, from a volume button or a remote:
    /// true when a take started, false when one ended, nil when neither
    /// could.
    func pressedCaptureButton() -> Bool? {
        guard !recorder.isBusy else { return nil }
        if recorder.isRecording {
            AnalyticsEvents.logButtonClick("camera_stop_hardware", screen: "camera")
            stopRecording()
            return false
        }
        guard recorder.isReady else { return nil }
        AnalyticsEvents.logButtonClick("camera_record_hardware", screen: "camera")
        startRecording()
        return true
    }

    /// Pauses the recording under way, or picks it up again.
    func pause() -> some View {
        Button {
            AnalyticsEvents.logButtonClick(recorder.isPaused ? "camera_resume" : "camera_pause", screen: "camera")
            let control: CameraLink.Control = recorder.isPaused ? .record : .pause
            recorder.togglePause()
            onControl(control)
        } label: {
            RecorderControls.pauseIcon(isPaused: recorder.isPaused)
        }
        .accessibilityLabel(recorder.isPaused ? "Resume Recording" : "Pause Recording")
        .disabled(recorder.isBusy)
    }

    /// Steps through the Camera app's stops this camera has, such as 0.5×, 1×,
    /// 2× and 5×, switching lenses on the way. A camera with no other stops,
    /// or one not ready yet, shows 1× and can't be tapped.
    func zoom() -> some View {
        let steps = recorder.zoomSteps
        let canZoom = recorder.isReady && steps.count > 1
        let shown = canZoom ? recorder.zoom : 1
        let next = steps.first { $0 > recorder.zoom + 0.05 } ?? steps[0]
        return Button {
            AnalyticsEvents.logButtonClick("camera_zoom", screen: "camera")
            recorder.setZoom(next, smoothly: true)
        } label: {
            Text(verbatim: shown.formatted(.number.precision(.fractionLength(0...1))) + "×")
                .font(.theme(.caption).monospacedDigit().weight(.bold))
                // Grayed when there's nothing to zoom to; the capsule's own
                // color would otherwise hide that it can't be tapped.
                .foregroundStyle(canZoom ? .primary : .tertiary)
                .frame(width: RecorderControls.buttonSize, height: RecorderControls.buttonSize)
                .contentShape(Circle())
        }
        .accessibilityLabel("Camera Zoom")
        .accessibilityValue(String(format: "%.1f×", shown))
        .accessibilityAdjustableAction { [recorder] direction in
            switch direction {
            case .increment: recorder.setZoom(recorder.zoom + 0.5)
            case .decrement: recorder.setZoom(recorder.zoom - 0.5)
            @unknown default: break
            }
        }
        .disabled(!canZoom)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
    /// Holds the last picture, blurred, while the camera flips.
    var isSwitching = false
    /// Hands over the view drawing the picture, to map touches onto it.
    var onView: ((UIView) -> Void)? = nil

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        // The whole of what's recorded, as in the Camera app, with dark
        // space where the screen's shape differs from the video's.
        view.previewLayer.videoGravity = .resizeAspect
        onView?(view)
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.update(device: device)
        view.update(isSwitching: isSwitching)
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var device: AVCaptureDevice?
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var observation: NSKeyValueObservation?
        /// Fades the picture into the dark space beside it, rather than
        /// stopping at a hard line.
        private let edgeFade = CAGradientLayer()
        private static let fadeLength: CGFloat = 48
        /// The last picture before a flip, blurred, over the new camera
        /// until it's turned and mirrored as it should be.
        private var cover: UIView?
        private var isSwitching = false
        private var reveal: DispatchWorkItem?

        override init(frame: CGRect) {
            super.init(frame: frame)
            // The picture's shape changes with the camera, its format and
            // the phone's rotation.
            NotificationCenter.default.addObserver(self, selector: #selector(formatChanged),
                                                   name: AVCaptureInput.Port.formatDescriptionDidChangeNotification,
                                                   object: nil)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateEdgeFade()
        }

        @objc private func formatChanged() {
            DispatchQueue.main.async { [weak self] in self?.updateEdgeFade() }
        }

        /// Only the edges that meet the dark space fade: top and bottom with
        /// bars above and below, the sides with bars beside.
        private func updateEdgeFade() {
            let size = bounds.size
            let picture = previewLayer.layerRectConverted(fromMetadataOutputRect: CGRect(x: 0, y: 0, width: 1, height: 1))
            let vertical = size.height - picture.height > 1
            let horizontal = size.width - picture.width > 1
            guard size.width > 0, size.height > 0, picture.width > 0, picture.height > 0,
                  picture.minX.isFinite, picture.minY.isFinite, vertical || horizontal else {
                layer.mask = nil
                return
            }
            let length = vertical ? size.height : size.width
            let start = vertical ? picture.minY : picture.minX
            let end = vertical ? picture.maxY : picture.maxX
            let fade = min(Self.fadeLength, (end - start) / 4)
            let clear = UIColor.clear.cgColor
            let solid = UIColor.black.cgColor
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeFade.frame = bounds
            edgeFade.startPoint = vertical ? CGPoint(x: 0.5, y: 0) : CGPoint(x: 0, y: 0.5)
            edgeFade.endPoint = vertical ? CGPoint(x: 0.5, y: 1) : CGPoint(x: 1, y: 0.5)
            edgeFade.colors = [clear, solid, solid, clear]
            edgeFade.locations = [start, start + fade, end - fade, end].map { NSNumber(value: Double(max(0, min(1, $0 / length)))) }
            layer.mask = edgeFade
            CATransaction.commit()
        }

        func update(device: AVCaptureDevice?) {
            guard self.device != device else { return }
            self.device = device
            observation = nil
            guard let device else { rotation = nil; return }
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            rotation = coordinator
            observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async { self?.apply(angle: angle) }
            }
        }

        func update(isSwitching: Bool) {
            guard self.isSwitching != isSwitching else { return }
            self.isSwitching = isSwitching
            if isSwitching { freeze() } else { scheduleReveal() }
        }

        private func freeze() {
            reveal?.cancel()
            reveal = nil
            guard cover == nil, let snapshot = snapshotView(afterScreenUpdates: false) else { return }
            let cover = UIView(frame: bounds)
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cover.backgroundColor = .black
            snapshot.frame = cover.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            let blur = UIVisualEffectView(effect: nil)
            blur.frame = cover.bounds
            blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cover.addSubview(snapshot)
            cover.addSubview(blur)
            addSubview(cover)
            self.cover = cover
            UIView.animate(withDuration: 0.2) { blur.effect = UIBlurEffect(style: .dark) }
        }

        /// Waits for the new camera's first frames, turned and mirrored,
        /// before the cover lifts. Each late turn starts the wait again.
        private func scheduleReveal() {
            guard cover != nil, !isSwitching else { return }
            reveal?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, let cover = self.cover else { return }
                self.cover = nil
                self.reveal = nil
                UIView.animate(withDuration: 0.25, animations: { cover.alpha = 0 }) { _ in cover.removeFromSuperview() }
            }
            reveal = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }

        private func apply(angle: CGFloat) {
            guard let connection = previewLayer.connection else { return }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device?.position == .front
            }
            updateEdgeFade()
            scheduleReveal()
        }
    }
}
