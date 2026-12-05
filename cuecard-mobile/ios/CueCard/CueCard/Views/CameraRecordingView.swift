import AVFoundation
import AVKit
import Observation
import SwiftUI

/// Keeps the reader full screen and shows the camera filling the screen
/// under the reader's words. The reader is never replaced, so its scroll
/// position and controls survive turning the camera on and off.
///
/// The reader draws the picture with `CameraBackground`, under everything
/// else, and hands its touches over to focus and zoom. The camera's buttons
/// are in a column at the side of the area the reader marks with
/// `cameraArea()`, below its navigation bar. The recording time and any note
/// are centered at the bottom, above the controls the reader marks with
/// `cameraFooter()`.
struct CameraRecordingView<Content: View>: View {
    @Binding var isPresented: Bool
    let scriptID: UUID?
    /// Lets the reader start and pause the recording from its own buttons.
    let link: CameraLink?
    /// Called after the camera's record, pause or stop button is tapped.
    let onControl: (CameraLink.Control) -> Void
    /// A take is under way, paused or not: the reader hides its own buttons
    /// meanwhile.
    @Binding var isRecording: Bool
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

    init(isPresented: Binding<Bool>, scriptID: UUID?, link: CameraLink? = nil,
         isRecording: Binding<Bool> = .constant(false),
         onControl: @escaping (CameraLink.Control) -> Void = { _ in },
         @ViewBuilder content: @escaping () -> Content) {
        _isPresented = isPresented
        self.scriptID = scriptID
        self.link = link
        _isRecording = isRecording
        self.onControl = onControl
        self.content = content
    }

    var body: some View {
        let isShown = isPresented && !area.rect.isEmpty
        content()
            .environment(\.reportCameraArea, CameraAreaReporter(area: { [area] in area.rect = $0 },
                                                                 footer: { [area] in area.footer = $0 }))
            .environment(\.fullScreenCamera, isShown ? fullScreen : nil)
            .overlay(alignment: .topLeading) {
                if isShown {
                    GeometryReader { geometry in
                        FullScreenCameraControls(recorder: recorder, camera: fullScreen, area: area,
                                                 origin: geometry.frame(in: .global).origin,
                                                 scriptID: scriptID, showingTakes: $showingTakes,
                                                 onControl: onControl)
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPresented)
            .onChange(of: recorder.isRecording, initial: true) { _, recording in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { isRecording = recording }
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
    /// Marks the reader below its navigation bar: where the camera's buttons
    /// and notes go.
    func cameraArea() -> some View { modifier(CameraAreaMarker(isFooter: false)) }

    /// Marks the reader's own controls at the bottom: the camera's notes and
    /// recording time sit just above them.
    func cameraFooter() -> some View { modifier(CameraAreaMarker(isFooter: true)) }
}

private struct CameraAreaMarker: ViewModifier {
    let isFooter: Bool
    @Environment(\.reportCameraArea) private var report

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.frame(in: .global), initial: true) { _, frame in
                    if isFooter { report.footer(frame) } else { report.area(frame) }
                }
            }
        }
    }
}

/// The reader's area below its navigation bar, and its controls at the
/// bottom, in global coordinates. Read only by the camera's controls, so the
/// reader doesn't redraw when they move.
@MainActor @Observable
private final class CameraArea {
    var rect = CGRect.zero
    var footer = CGRect.zero
}

private struct CameraAreaReporter {
    var area: @MainActor (CGRect) -> Void = { _ in }
    var footer: @MainActor (CGRect) -> Void = { _ in }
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
    /// The zoom when a pinch began.
    @ObservationIgnored private var pinchStart: Double?
    fileprivate(set) var mark: Mark?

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
            withAnimation(.easeOut(duration: 0.15)) { mark = Mark(point: point, focus: focus) }
        }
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
        recorder?.resetFocus()
    }

    fileprivate func clear(_ mark: Mark) {
        guard self.mark == mark else { return }
        withAnimation(.easeOut(duration: 0.3)) { self.mark = nil }
    }

    fileprivate func clearMark() { mark = nil }
}

/// The camera filling the screen, for the reader to draw under everything
/// else, past the safe area. It draws nothing while the camera is off.
struct CameraBackground: View {
    @Environment(\.fullScreenCamera) private var camera

    var body: some View {
        if let camera, let recorder = camera.recorder {
            FullScreenCameraPicture(recorder: recorder, camera: camera)
                .transition(.opacity)
        }
    }
}

private struct FullScreenCameraPicture: View {
    @ObservedObject var recorder: CameraRecorder
    let camera: FullScreenCamera
    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let background = AppColors.background(for: colorScheme)
        CameraPreview(session: recorder.capture.session, device: recorder.device) { [camera] in camera.preview = $0 }
            // Faded into the reader's background as far as the reader chose
            // in the camera's settings.
            .overlay(background.opacity(1 - settingsService.settings.cameraVisibility))
            // Around the picture, the reader's own background, so its words
            // stay readable there in either appearance.
            .background(background)
            .overlay {
                GeometryReader { geometry in
                    PictureEdges(size: geometry.size, color: background)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Softens where the picture meets the space around it: the picture fades
/// into the background over its first stretch, rather than stopping at a
/// line. The picture is 16:9, level with the horizon, so it's wide when the
/// screen is.
private struct PictureEdges: View {
    let size: CGSize
    let color: Color

    private static let fade: CGFloat = 56

    var body: some View {
        let landscape = size.width > size.height
        // Width over height.
        let aspect: CGFloat = landscape ? 16 / 9 : 9 / 16
        let picture = size.width / max(size.height, 1) > aspect
            ? CGSize(width: size.height * aspect, height: size.height)
            : CGSize(width: size.width, height: size.width / aspect)
        let fade = min(Self.fade, (landscape ? picture.width : picture.height) / 4)
        let solid = color
        let clear = color.opacity(0)
        Group {
            if landscape, size.width - picture.width > 1 {
                HStack(spacing: 0) {
                    LinearGradient(colors: [solid, clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [clear, solid], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fade)
                }
                .frame(width: picture.width)
            } else if !landscape, size.height - picture.height > 1 {
                VStack(spacing: 0) {
                    LinearGradient(colors: [solid, clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: fade)
                    Spacer(minLength: 0)
                    LinearGradient(colors: [clear, solid], startPoint: .top, endPoint: .bottom)
                        .frame(height: fade)
                }
                .frame(height: picture.height)
            }
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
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
    /// hold locks focus and brightness, and a pinch zooms. Buttons inside
    /// keep their own taps. For a reader drawn in SwiftUI.
    func fullScreenCameraGestures() -> some View { modifier(FullScreenCameraGestures()) }
}

private struct FullScreenCameraGestures: ViewModifier {
    @Environment(\.fullScreenCamera) private var camera
    /// Where the finger is, for touch and hold, which doesn't say.
    @State private var touch: CGPoint?

    func body(content: Content) -> some View {
        // Always attached, only switched on, so turning the camera on and off
        // keeps the reader's own state.
        let mask: GestureMask = camera == nil ? .subviews : .all
        let lock = LongPressGesture(minimumDuration: 0.5)
            .onEnded { _ in if let touch { camera?.focus(at: touch, locks: true) } }
        let tap = SpatialTapGesture(coordinateSpace: .global)
            .onEnded { camera?.focus(at: $0.location, locks: false) }
        content
            .simultaneousGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { touch = $0.location }, including: mask)
            .gesture(lock.exclusively(before: tap), including: mask)
            .simultaneousGesture(MagnifyGesture()
                .onChanged { camera?.zoom(by: $0.magnification, ended: false) }
                .onEnded { camera?.zoom(by: $0.magnification, ended: true) }, including: mask)
    }
}

/// The camera's controls: its buttons in a column at the side of the
/// reader's area, the recording time and any note centered at the bottom,
/// and a square where the reader last focused. The reader takes every other
/// touch.
private struct FullScreenCameraControls: View {
    @ObservedObject var recorder: CameraRecorder
    let camera: FullScreenCamera
    let area: CameraArea
    /// The space it's drawn in, in global coordinates.
    let origin: CGPoint
    /// Whose takes the Takes button shows; none without a script.
    let scriptID: UUID?
    @Binding var showingTakes: Bool
    let onControl: (CameraLink.Control) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingSettings = false

    private static let margin: CGFloat = 12

    var body: some View {
        let footer = area.footer.offsetBy(dx: -origin.x, dy: -origin.y)
        let area = area.rect.offsetBy(dx: -origin.x, dy: -origin.y)
        // Just above the reader's controls at the bottom.
        let bottom = footer.isEmpty ? area.maxY : min(area.maxY, footer.minY)
        // Closer together when the phone lies on its side, to fit.
        let compact = area.height < 420
        let size: CGFloat = compact ? 40 : 44
        let buttons = CameraButtons(recorder: recorder, onControl: onControl)
        ZStack(alignment: .topLeading) {
            if let mark = camera.mark, mark.focus != .automatic {
                FocusSquare()
                    .id(mark.id)
                    .position(x: mark.point.x - origin.x, y: mark.point.y - origin.y)
                    .transition(.opacity)
            }

            status(buttons: buttons)
                .frame(width: max(area.width - 2 * Self.margin, 0),
                       height: max(bottom - area.minY - 20, 0), alignment: .bottom)
                .offset(x: area.minX + Self.margin, y: area.minY + 8)

            // Not recording: settings, Cinematic and flip above record, zoom
            // and takes below. Recording, only what works then: pause above
            // and zoom below. Cinematic is there only for a camera that has
            // it, and zoom only for one that has stops; the rest close up
            // around them.
            let gap: CGFloat = compact ? 8 : 16
            VStack(spacing: gap) {
                if recorder.isRecording {
                    buttons.pause(size: size)
                        .transition(.opacity)
                } else {
                    settingsButton(size: size)
                        .transition(.opacity)
                    if recorder.offersCinematic {
                        buttons.cinematic(size: size)
                            .transition(.opacity)
                    }
                    buttons.flip(size: size)
                        .transition(.opacity)
                }
                buttons.recordOrStop(diameter: size + 8, colorScheme: colorScheme)
                if recorder.isReady, recorder.zoomSteps.count > 1 {
                    buttons.zoom(size: size)
                        .transition(.opacity)
                }
                if !recorder.isRecording {
                    takesButton(size: size)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
            .animation(.easeInOut(duration: 0.2), value: recorder.isReady && recorder.zoomSteps.count > 1)
            .animation(.easeInOut(duration: 0.2), value: recorder.offersCinematic)
            .font(.system(size: compact ? 16 : 18, weight: .semibold))
            // On glass, like the reader's own buttons.
            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            .tint(AppColors.textPrimary(for: colorScheme))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .fixedSize()
            .position(x: area.maxX - Self.margin - (size + 8) / 2, y: area.midY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Not over Settings or Takes, where a press would act out of sight.
        .background {
            CaptureButtons(isEnabled: recorder.isReady && !showingSettings && !showingTakes,
                           onPress: buttons.pressedCaptureButton)
        }
        .task(id: camera.mark?.id) {
            // A square fades once it has shown where; a lock stays.
            guard let mark = camera.mark, mark.focus != .locked else { return }
            try? await Task.sleep(for: .seconds(1.5))
            camera.clear(mark)
        }
        // Focus starts over with each camera, and each time it's turned on.
        .onAppear { camera.resetFocus() }
        .onDisappear { camera.resetFocus() }
        .onChange(of: recorder.device) { camera.clearMark() }
        .onChange(of: recorder.activeSettings) { camera.clearMark() }
        // Over the live picture, so a change shows as it's made.
        .sheet(isPresented: $showingSettings) {
            CameraSettingsView(cameraPosition: recorder.device?.position,
                               recording: recorder.isReady ? recorder.activeSettings : nil)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showingTakes) {
            if let scriptID { ScriptTakesSheet(scriptID: scriptID) }
        }
    }

    /// Any note, what a touch held or let go of, and the recording time,
    /// centered at the bottom. They never take touches.
    private func status(buttons: CameraButtons) -> some View {
        VStack(spacing: 6) {
            if let message = recorder.message {
                CameraButtons.message(message, lineLimit: 4)
                    .frame(maxWidth: 320)
                    .transition(.opacity)
            }
            if recorder.cinematicNeedsMoreLight {
                CameraButtons.message(String(localized: "More light is needed for the Cinematic depth effect."), lineLimit: 3)
                    .frame(maxWidth: 320)
            }
            if let mark = camera.mark, mark.focus != .point {
                Text(mark.focus == .locked ? "Focus Locked" : "Automatic Focus")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.yellow, in: Capsule())
                    .transition(.opacity)
            }
            if recorder.isRecording {
                buttons.duration()
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: recorder.message)
        .animation(.easeInOut(duration: 0.2), value: recorder.isRecording)
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .allowsHitTesting(false)
    }

    /// How the camera records, and whether the teleprompter follows it.
    /// Hidden mid-take: a new format would end it.
    private func settingsButton(size: CGFloat) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_settings", screen: "camera")
            showingSettings = true
        } label: {
            CameraButtons.circledIcon("gearshape", size: size)
        }
        .accessibilityLabel("Camera Settings")
    }

    /// The videos recorded with this script, in Photos.
    private func takesButton(size: CGFloat) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_takes", screen: "camera")
            showingTakes = true
        } label: {
            CameraButtons.circledIcon("film.stack", size: size)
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
        let interaction = AVCaptureEventInteraction { event in
            guard event.phase == .ended, let started = coordinator.onPress() else { return }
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

    var body: some View {
        Rectangle()
            .stroke(.yellow, lineWidth: 1.5)
            .frame(width: 76, height: 76)
            .scaleEffect(settled || reduceMotion ? 1 : 1.35)
            .onAppear {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { settled = true }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The camera's buttons. Built afresh by views that observe the recorder.
@MainActor
private struct CameraButtons {
    let recorder: CameraRecorder
    let onControl: (CameraLink.Control) -> Void

    /// A glyph on glass, like the reader's own buttons.
    static func circledIcon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .frame(width: size, height: size)
            .glassedEffect(in: Circle())
    }

    static func message(_ message: String, lineLimit: Int) -> some View {
        Text(message)
            .font(.caption2)
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassedEffect(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityAddTraits(.updatesFrequently)
    }

    /// Turns Cinematic mode on and off: the camera follows the reader's face,
    /// keeps them in focus and blurs the background. Filled yellow while
    /// it's on, so it shows at a glance.
    func cinematic(size: CGFloat) -> some View {
        let isOn = recorder.activeSettings.cinematic
        return Button {
            AnalyticsEvents.logButtonClick("camera_cinematic", screen: "camera",
                                           parameters: ["value": "\(!isOn)"])
            recorder.setCinematic(!isOn)
        } label: {
            Image(systemName: "person.and.background.dotted")
                .foregroundStyle(isOn ? AnyShapeStyle(.black) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                .frame(width: size, height: size)
                .background(Circle().fill(isOn ? Color.yellow : .clear))
                .glassedEffect(in: Circle())
        }
        .accessibilityLabel("Cinematic Mode")
        .accessibilityValue(isOn ? Text("On") : Text("Off"))
        .accessibilityHint("Follows your face, keeps you in focus and blurs the background.")
        .disabled(!recorder.isReady || recorder.isBusy || recorder.isRecording)
    }

    func flip(size: CGFloat) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_flip", screen: "camera")
            Task { await recorder.switchCamera() }
        } label: {
            Self.circledIcon("arrow.triangle.2.circlepath.camera", size: size)
        }
        .accessibilityLabel("Flip Camera")
        .disabled(!recorder.isReady || recorder.isBusy || recorder.isRecording)
    }

    /// Starts a recording; while one runs, paused or not, ends it. Solid,
    /// like the reader's Play button.
    func recordOrStop(diameter: CGFloat, colorScheme: ColorScheme) -> some View {
        Button {
            if recorder.isRecording {
                AnalyticsEvents.logButtonClick("camera_stop", screen: "camera")
                stopRecording()
            } else {
                AnalyticsEvents.logButtonClick("camera_record", screen: "camera")
                startRecording()
            }
        } label: {
            ZStack {
                if recorder.isBusy { ProgressView() }
                else { Image(systemName: recorder.isRecording ? "stop.fill" : "play.fill") }
            }
            .foregroundStyle(colorScheme == .dark ? .black : .white)
            .tint(colorScheme == .dark ? .black : .white)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(AppColors.red(for: colorScheme)))
            .glassedEffect(in: Circle())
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
    func pause(size: CGFloat) -> some View {
        Button {
            AnalyticsEvents.logButtonClick(recorder.isPaused ? "camera_resume" : "camera_pause", screen: "camera")
            let control: CameraLink.Control = recorder.isPaused ? .record : .pause
            recorder.togglePause()
            onControl(control)
        } label: {
            Self.circledIcon(recorder.isPaused ? "play.fill" : "pause.fill", size: size)
        }
        .accessibilityLabel(recorder.isPaused ? "Resume Recording" : "Pause Recording")
        .disabled(recorder.isBusy)
    }

    func duration() -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { [recorder] context in
            HStack(spacing: 4) {
                Circle().fill(recorder.isPaused ? .yellow : .red).frame(width: 6, height: 6)
                Text(TeleprompterParser.formatTime(Int(recorder.recordedDuration(at: context.date))))
                    .font(Font.caption.monospacedDigit().weight(.semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glassedEffect(in: Capsule())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(recorder.isPaused ? "Recording paused" : "Recording duration")
    }

    /// Steps through the Camera app's stops this camera has, such as 0.5×, 1×,
    /// 2× and 5×, switching lenses on the way.
    func zoom(size: CGFloat) -> some View {
        let steps = recorder.zoomSteps
        let next = steps.first { $0 > recorder.zoom + 0.05 } ?? steps[0]
        return Button {
            AnalyticsEvents.logButtonClick("camera_zoom", screen: "camera")
            recorder.setZoom(next, smoothly: true)
        } label: {
            Text(verbatim: recorder.zoom.formatted(.number.precision(.fractionLength(0...1))) + "×")
                .font(.caption.monospacedDigit().weight(.bold))
                .frame(width: size, height: size)
                .glassedEffect(in: Circle())
        }
        .accessibilityLabel("Camera Zoom")
        .accessibilityValue(String(format: "%.1f×", recorder.zoom))
        .accessibilityAdjustableAction { [recorder] direction in
            switch direction {
            case .increment: recorder.setZoom(recorder.zoom + 0.5)
            case .decrement: recorder.setZoom(recorder.zoom - 0.5)
            @unknown default: break
            }
        }
        .disabled(!recorder.isReady || steps.count < 2)
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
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

    func updateUIView(_ view: PreviewView, context: Context) { view.update(device: device) }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        private var device: AVCaptureDevice?
        private var rotation: AVCaptureDevice.RotationCoordinator?
        private var observation: NSKeyValueObservation?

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

        private func apply(angle: CGFloat) {
            guard let connection = previewLayer.connection else { return }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = device?.position == .front
            }
        }
    }
}
