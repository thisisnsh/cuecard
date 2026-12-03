import AVFoundation
import Observation
import SwiftUI

/// Keeps the reader full screen and shows the camera with it: filling the
/// screen under the reader's words, or floating above it in a window styled
/// like Picture in Picture, 9:16 or 16:9 to fit the picture, as chosen in
/// Settings. The reader is never replaced, so its scroll position and
/// controls survive turning the camera on and off.
///
/// Full screen, the reader draws the picture with `CameraBackground`, under
/// everything else, and hands its touches over to focus and zoom; the
/// camera's buttons are in a column at the side.
///
/// It wraps the reader's whole navigation stack so the window passes over the
/// navigation bar while dragged. It settles only inside the area the reader
/// marks with `cameraWindowArea()`, below that bar.
///
/// The window up here takes the gestures and draws the controls. With Text
/// Above Camera on, the picture itself is drawn by the reader with
/// `CameraBackdrop`, between its background and its text, so the script stays
/// in view over the camera. Off, it's drawn up here, over the script.
struct CameraRecordingView<Content: View>: View {
    @Binding var isPresented: Bool
    let scriptID: UUID?
    /// Lets the reader start and pause the recording from its own buttons.
    let link: CameraLink?
    /// Called after the camera's record, pause or stop button is tapped.
    let onControl: (CameraLink.Control) -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var settingsService: SettingsService
    @StateObject private var recorder = CameraRecorder()
    // Read here only for the reader's area, so the live drag and pinch
    // re-render the window and the picture but never the reader.
    @State private var placement = CameraWindowPlacement()
    @State private var fullScreen = FullScreenCamera()
    @State private var previousIdleTimerDisabled = false

    init(isPresented: Binding<Bool>, scriptID: UUID?, link: CameraLink? = nil,
         onControl: @escaping (CameraLink.Control) -> Void = { _ in },
         @ViewBuilder content: @escaping () -> Content) {
        _isPresented = isPresented
        self.scriptID = scriptID
        self.link = link
        self.onControl = onControl
        self.content = content
    }

    var body: some View {
        let isShown = isPresented && !placement.area.isEmpty
        let fillsScreen = settingsService.settings.cameraView == .fullScreen
        // Full screen, the words are always over the picture.
        let textAbove = settingsService.settings.showsTextAboveCamera
        content()
            .environment(\.reportCameraWindowArea, CameraWindowAreaReporter { [placement] in placement.area = $0 })
            .environment(\.cameraBackdrop, isShown && !fillsScreen && textAbove
                         ? CameraBackdropSource(recorder: recorder, placement: placement) : nil)
            .environment(\.fullScreenCamera, isShown && fillsScreen ? fullScreen : nil)
            .overlay(alignment: .topLeading) {
                if isShown {
                    if fillsScreen {
                        GeometryReader { geometry in
                            FullScreenCameraControls(recorder: recorder, camera: fullScreen, placement: placement,
                                                     origin: geometry.frame(in: .global).origin,
                                                     onControl: onControl)
                        }
                        .transition(.opacity)
                    } else {
                        if !textAbove {
                            CameraBackdropPicture(recorder: recorder, placement: placement)
                                .transition(.opacity)
                        }
                        GeometryReader { geometry in
                            FloatingCameraWindow(recorder: recorder, placement: placement,
                                                 origin: geometry.frame(in: .global).origin,
                                                 onControl: onControl,
                                                 onClose: { isPresented = false })
                        }
                        .transition(.opacity)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPresented)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: fillsScreen)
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
                    recorder.suspend()
                }
            }
            .onChange(of: isPresented) { _, presented in
                if !presented {
                    UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard isPresented else { return }
                if phase == .background {
                    recorder.suspend()
                } else if phase == .active {
                    Task {
                        guard isPresented else { return }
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

/// Ties a reader's play and pause to the floating camera's recording. The
/// reader starts and pauses the camera through it; the camera's own buttons
/// reach the reader through `CameraRecordingView`'s `onControl`.
@MainActor
final class CameraLink {
    enum Control { case record, pause, stop }

    fileprivate weak var recorder: CameraRecorder?

    /// Starts a recording, or resumes a paused one.
    func record() { recorder?.record() }

    func pause() { recorder?.setPaused(true) }
}

extension View {
    /// Marks the reader below its navigation bar: where the floating camera
    /// window settles.
    func cameraWindowArea() -> some View { modifier(CameraWindowArea()) }
}

private struct CameraWindowArea: ViewModifier {
    @Environment(\.reportCameraWindowArea) private var report

    func body(content: Content) -> some View {
        content.background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.frame(in: .global), initial: true) { _, frame in
                    report.action(frame)
                }
            }
        }
    }
}

private struct CameraWindowAreaReporter {
    var action: @MainActor (CGRect) -> Void = { _ in }
}

private struct CameraWindowAreaKey: EnvironmentKey {
    static let defaultValue = CameraWindowAreaReporter()
}

/// What the reader's `CameraBackdrop` draws: there only while the camera is.
private struct CameraBackdropSource {
    let recorder: CameraRecorder
    let placement: CameraWindowPlacement
}

private struct CameraBackdropKey: EnvironmentKey {
    static let defaultValue: CameraBackdropSource? = nil
}

private struct FullScreenCameraKey: EnvironmentKey {
    static let defaultValue: FullScreenCamera? = nil
}

private extension EnvironmentValues {
    var reportCameraWindowArea: CameraWindowAreaReporter {
        get { self[CameraWindowAreaKey.self] }
        set { self[CameraWindowAreaKey.self] = newValue }
    }

    var cameraBackdrop: CameraBackdropSource? {
        get { self[CameraBackdropKey.self] }
        set { self[CameraBackdropKey.self] = newValue }
    }

    /// There only while the camera fills the screen.
    var fullScreenCamera: FullScreenCamera? {
        get { self[FullScreenCameraKey.self] }
        set { self[FullScreenCameraKey.self] = newValue }
    }
}

/// The floating camera's picture. The reader puts it between its background
/// and its text, so the words are drawn over the camera rather than under it.
/// It draws nothing while the camera is off, or with Text Above Camera off.
struct CameraBackdrop: View {
    @Environment(\.cameraBackdrop) private var source

    var body: some View {
        if let source {
            CameraBackdropPicture(recorder: source.recorder, placement: source.placement)
                .transition(.opacity)
        }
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
        guard preview.bounds.contains(local) else { return }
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
/// else, past the safe area. It draws nothing unless the camera is on and
/// set to fill the screen.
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

    var body: some View {
        CameraPreview(session: recorder.capture.session, device: recorder.device) { [camera] in camera.preview = $0 }
            .background(.black)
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

private struct CameraBackdropPicture: View {
    @ObservedObject var recorder: CameraRecorder
    let placement: CameraWindowPlacement

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            let frame = placement.frame
            let picture = placement.largestSize
            let shape = RoundedRectangle(cornerRadius: CameraWindowPlacement.cornerRadius, style: .continuous)
            CameraPreview(session: recorder.capture.session, device: recorder.device)
                .frame(width: picture.width, height: picture.height)
                .scaleEffect(frame.width / picture.width)
                .frame(width: frame.width, height: frame.height)
                .background(.black)
                .clipShape(shape)
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
                .offset(x: frame.minX - origin.x, y: frame.minY - origin.y)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private enum WindowCorner {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    init(leading: Bool, top: Bool) {
        switch (leading, top) {
        case (true, true): self = .topLeading
        case (false, true): self = .topTrailing
        case (true, false): self = .bottomLeading
        case (false, false): self = .bottomTrailing
        }
    }

    var isLeading: Bool { self == .topLeading || self == .bottomLeading }
    var isTop: Bool { self == .topLeading || self == .topTrailing }
}

/// Where the floating camera is, in global coordinates: shared by the window,
/// which takes the gestures and draws the controls, and the reader's
/// `CameraBackdrop`, which draws the picture.
@MainActor @Observable
private final class CameraWindowPlacement {
    /// The reader's area: where the window settles.
    var area = CGRect.zero
    var corner = WindowCorner.topTrailing
    var expanded = false
    var dragTranslation = CGSize.zero
    var pinchScale: CGFloat = 1

    static let margin: CGFloat = 16
    /// Space between the window and the navigation bar.
    static let topMargin: CGFloat = 24
    static let cornerRadius: CGFloat = 16
    /// The long side over the short one.
    static let aspect: CGFloat = 16 / 9

    /// Wide when the app is: the picture stays level with the horizon, so it's
    /// landscape on screen whenever the app is laid out in landscape.
    var isLandscape: Bool { area.width > area.height }

    private var small: CGFloat { min(min(area.width, area.height) * 0.36, 180) }
    private var large: CGFloat { min(min(area.width, area.height) * 0.6, 320) }

    /// Collapsed and expanded short sides, followed live while pinching and
    /// always kept small enough to fit the area.
    var size: CGSize {
        size(short: min(max((expanded ? large : small) * pinchScale, small * 0.8), large * 1.1))
    }

    /// The largest the window gets. The picture is laid out at this size and
    /// scaled down to the window: a preview layer resized mid-animation shows
    /// black until its video catches up, while a scaled one stays smooth.
    var largestSize: CGSize { size(short: large * 1.1) }

    private func size(short: CGFloat) -> CGSize {
        let height = area.height - Self.topMargin - Self.margin
        let width = area.width - 2 * Self.margin
        let fit = max(1, isLandscape ? min(height, width / Self.aspect) : min(width, height / Self.aspect))
        let short = min(short, fit)
        let long = short * Self.aspect
        return isLandscape ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
    }

    func origin(for corner: WindowCorner, size: CGSize) -> CGPoint {
        CGPoint(x: corner.isLeading ? area.minX + Self.margin : area.maxX - size.width - Self.margin,
                y: corner.isTop ? area.minY + Self.topMargin : area.maxY - size.height - Self.margin)
    }

    /// Where the window is drawn, following the finger while dragged.
    var frame: CGRect {
        let size = size
        let origin = origin(for: corner, size: size)
        return CGRect(origin: CGPoint(x: origin.x + dragTranslation.width, y: origin.y + dragTranslation.height),
                      size: size)
    }
}

/// The camera's controls, over the picture the reader draws. Drag to move it,
/// anywhere on screen, and it springs back into the nearest corner of the
/// reader's area; pinch or double-tap to change its size; tap to show or hide
/// the controls.
private struct FloatingCameraWindow: View {
    @ObservedObject var recorder: CameraRecorder
    let placement: CameraWindowPlacement
    /// The space it's drawn in, in global coordinates.
    let origin: CGPoint
    let onControl: (CameraLink.Control) -> Void
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsControls = true

    private var snap: Animation { reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.8) }

    var body: some View {
        let frame = placement.frame
        let compact = min(frame.width, frame.height) < 220
        let shape = RoundedRectangle(cornerRadius: CameraWindowPlacement.cornerRadius, style: .continuous)
        ZStack {
            if showsControls {
                controls(compact: compact)
                    .transition(.opacity)
            } else if recorder.isRecording {
                VStack {
                    CameraButtons(recorder: recorder, onControl: onControl).duration(compact: compact)
                    Spacer(minLength: 0)
                }
                .padding(8)
                .transition(.opacity)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .clipShape(shape)
        .contentShape(shape)
        .onTapGesture(count: 2) {
            AnalyticsEvents.logButtonClick(placement.expanded ? "camera_shrink" : "camera_expand", screen: "camera")
            withAnimation(snap) { placement.expanded.toggle() }
        }
        .onTapGesture {
            AnalyticsEvents.logButtonClick(showsControls ? "camera_hide_controls" : "camera_show_controls", screen: "camera")
            withAnimation(.easeInOut(duration: 0.2)) { showsControls.toggle() }
        }
        .gesture(drag.simultaneously(with: pinch))
        .offset(x: frame.minX - origin.x, y: frame.minY - origin.y)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera")
        .accessibilityAction(named: placement.expanded ? "Make Camera Smaller" : "Make Camera Larger") {
            withAnimation(snap) { placement.expanded.toggle() }
        }
        .accessibilityAction(named: "Move to Top") { placement.corner = WindowCorner(leading: placement.corner.isLeading, top: true) }
        .accessibilityAction(named: "Move to Bottom") { placement.corner = WindowCorner(leading: placement.corner.isLeading, top: false) }
        .accessibilityAction(named: "Move to Other Side") { placement.corner = WindowCorner(leading: !placement.corner.isLeading, top: placement.corner.isTop) }
    }

    private var drag: some Gesture {
        // Global space: the window's own space moves with it while dragging.
        DragGesture(coordinateSpace: .global)
            .onChanged { placement.dragTranslation = $0.translation }
            .onEnded { value in
                // Throwing the window carries it to the corner it is heading for.
                let size = placement.size
                let origin = placement.origin(for: placement.corner, size: size)
                let area = placement.area
                let x = origin.x + value.predictedEndTranslation.width + size.width / 2
                let y = origin.y + value.predictedEndTranslation.height + size.height / 2
                withAnimation(snap) {
                    placement.corner = WindowCorner(leading: x < area.midX, top: y < area.midY)
                    placement.dragTranslation = .zero
                }
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { placement.pinchScale = $0.magnification }
            .onEnded { value in
                withAnimation(snap) {
                    if value.magnification > 1.1 { placement.expanded = true }
                    else if value.magnification < 0.9 { placement.expanded = false }
                    placement.pinchScale = 1
                }
            }
    }

    private func controls(compact: Bool) -> some View {
        let icon: CGFloat = compact ? 15 : 18
        let buttons = CameraButtons(recorder: recorder, onControl: onControl)
        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                Button {
                    AnalyticsEvents.logButtonClick("camera_close", screen: "camera")
                    onClose()
                } label: {
                    CameraButtons.circledIcon("xmark", size: 32)
                }
                .accessibilityLabel("Close Camera")
                Spacer(minLength: 0)
                if recorder.isRecording { buttons.duration(compact: compact) }
                Spacer(minLength: 0)
                buttons.zoom(size: 32)
            }
            Spacer(minLength: 0)
            if let message = recorder.message {
                CameraButtons.message(message, lineLimit: compact ? 4 : 6)
            }
            HStack {
                buttons.flip(size: 36)
                Spacer(minLength: 0)
                buttons.record(diameter: compact ? 44 : 56)
                Spacer(minLength: 0)
                buttons.stop(size: 36)
            }
        }
        .font(.system(size: icon, weight: .semibold))
        .foregroundStyle(.white)
        .tint(.white)
        .padding(8)
        .background {
            // A light scrim, like the system player's, keeps white glyphs
            // readable over a bright picture.
            LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0.1), .black.opacity(0.1), .black.opacity(0.5)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// The camera's controls when it fills the screen: its buttons in a column
/// at the side of the reader's area, the recording time and any message
/// across the top, and a square where the reader last focused. The reader
/// takes every other touch.
private struct FullScreenCameraControls: View {
    @ObservedObject var recorder: CameraRecorder
    let camera: FullScreenCamera
    let placement: CameraWindowPlacement
    /// The space it's drawn in, in global coordinates.
    let origin: CGPoint
    let onControl: (CameraLink.Control) -> Void

    private static let margin: CGFloat = 12

    var body: some View {
        let area = placement.area.offsetBy(dx: -origin.x, dy: -origin.y)
        let buttons = CameraButtons(recorder: recorder, onControl: onControl)
        ZStack(alignment: .topLeading) {
            if let mark = camera.mark, mark.focus != .automatic {
                FocusSquare()
                    .id(mark.id)
                    .position(x: mark.point.x - origin.x, y: mark.point.y - origin.y)
                    .transition(.opacity)
            }

            status
                .frame(width: max(area.width - 2 * Self.margin, 0))
                .offset(x: area.minX + Self.margin, y: area.minY + 8)

            VStack(spacing: 16) {
                buttons.flip(size: 44)
                buttons.zoom(size: 44)
                buttons.record(diameter: 52)
                buttons.stop(size: 44)
            }
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .tint(.white)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .fixedSize()
            // Centered on the area's side, clear of its edge.
            .position(x: area.maxX - Self.margin - 29, y: area.midY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: camera.mark?.id) {
            // A square fades once it has shown where; a lock stays.
            guard let mark = camera.mark, mark.focus != .locked else { return }
            try? await Task.sleep(for: .seconds(1.5))
            camera.clear(mark)
        }
        // Focus starts over with each camera, and when the window takes over.
        .onAppear { camera.resetFocus() }
        .onDisappear { camera.resetFocus() }
        .onChange(of: recorder.device) { camera.clearMark() }
    }

    /// The recording time, what a touch held or let go of, and any message,
    /// across the top. They never take touches.
    private var status: some View {
        VStack(spacing: 6) {
            if recorder.isRecording {
                CameraButtons(recorder: recorder, onControl: onControl).duration(compact: false)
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
            if let message = recorder.message {
                CameraButtons.message(message, lineLimit: 4)
                    .foregroundStyle(.white)
                    .frame(maxWidth: 320)
            }
        }
        .allowsHitTesting(false)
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

/// The camera's buttons, the same in the floating window and full screen.
/// Built afresh by views that observe the recorder.
@MainActor
private struct CameraButtons {
    let recorder: CameraRecorder
    let onControl: (CameraLink.Control) -> Void

    /// A glyph on the same dark disc as the zoom button, so it stays readable
    /// over a bright picture.
    static func circledIcon(_ name: String, size: CGFloat) -> some View {
        Image(systemName: name)
            .frame(width: size - 4, height: size - 4)
            .background(.black.opacity(0.5), in: Circle())
            .frame(width: size, height: size)
    }

    static func message(_ message: String, lineLimit: Int) -> some View {
        Text(message)
            .font(.caption2)
            .multilineTextAlignment(.center)
            .lineLimit(lineLimit)
            .minimumScaleFactor(0.8)
            .padding(6)
            .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityAddTraits(.updatesFrequently)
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

    func stop(size: CGFloat) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("camera_stop", screen: "camera")
            recorder.stop()
            onControl(.stop)
        } label: {
            Self.circledIcon("stop.fill", size: size)
        }
        .accessibilityLabel("Stop Recording")
        .disabled(!recorder.isRecording || recorder.isBusy)
    }

    func record(diameter: CGFloat) -> some View {
        Button {
            AnalyticsEvents.logButtonClick(
                recorder.isRecording ? (recorder.isPaused ? "camera_resume" : "camera_pause") : "camera_record",
                screen: "camera"
            )
            let control: CameraLink.Control = recorder.isRecording && !recorder.isPaused ? .pause : .record
            if recorder.isRecording { recorder.togglePause() }
            else { recorder.start() }
            onControl(control)
        } label: {
            ZStack {
                Circle().fill(.red).frame(width: diameter, height: diameter)
                Circle().stroke(.white, lineWidth: 2).frame(width: diameter + 6, height: diameter + 6)
                if recorder.isBusy { ProgressView().tint(.white) }
                else { Image(systemName: recorder.isRecording && !recorder.isPaused ? "pause.fill" : "play.fill") }
            }
        }
        .accessibilityLabel(recorder.isRecording ? (recorder.isPaused ? "Resume Recording" : "Pause Recording") : "Record Video")
        .disabled(recorder.isBusy || (!recorder.isRecording && !recorder.isReady))
    }

    func duration(compact: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { [recorder] context in
            HStack(spacing: 4) {
                Circle().fill(recorder.isPaused ? .yellow : .red).frame(width: 6, height: 6)
                Text(TeleprompterParser.formatTime(Int(recorder.recordedDuration(at: context.date))))
                    .font((compact ? Font.caption2 : .caption).monospacedDigit().weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.5), in: Capsule())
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
            recorder.setZoom(next)
        } label: {
            Text(verbatim: recorder.zoom.formatted(.number.precision(.fractionLength(0...1))) + "×")
                .font(.caption2.monospacedDigit().weight(.bold))
                .frame(width: size - 4, height: size - 4)
                .background(.black.opacity(0.5), in: Circle())
                .frame(width: size, height: size)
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
        .opacity(steps.count > 1 ? 1 : 0)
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
        // The window turns to match the picture, so this only trims rounding.
        // Full screen, the picture is cropped to fill it.
        view.previewLayer.videoGravity = .resizeAspectFill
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
