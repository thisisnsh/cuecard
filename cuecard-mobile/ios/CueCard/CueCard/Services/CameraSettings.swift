import Foundation

/// How the camera records: what the sensor captures and how it's encoded, as
/// in the Camera app's video settings. Chosen in Settings, for both modes.
/// Cinematic aperture also controls the recorded depth-of-field effect.
struct CameraSettings: Codable, Equatable, Sendable {
    enum Resolution: Int, Codable, CaseIterable, Sendable {
        case hd720 = 720, hd1080 = 1080, uhd4K = 2160

        static func matchingVideoDimensions(width: Int, height: Int, supportsDynamic16x9: Bool) -> Self? {
            let longSide = max(width, height)
            let shortSide = min(width, height)
            if longSide == shortSide, supportsDynamic16x9 {
                return allCases.first { $0.rawValue * 16 / 9 == longSide }
            }
            guard longSide * 9 == shortSide * 16 else { return nil }
            return Self(rawValue: shortSide)
        }
    }

    enum DynamicRange: String, Codable, CaseIterable, Sendable {
        case sdr, hdr, appleLog, appleLog2

        var isLog: Bool { self == .appleLog || self == .appleLog2 }
    }

    enum Codec: String, Codable, CaseIterable, Sendable {
        case hevc, h264, proRes
    }

    enum Stabilization: String, Codable, CaseIterable, Sendable {
        case off, standard, cinematic, extended, enhanced, automatic
    }

    // Prefer detail and highlight latitude on new installs. Saved choices
    // remain intact; unsupported combinations are resolved per camera.
    var resolution = Resolution.uhd4K
    var frameRate = 30
    var dynamicRange = DynamicRange.hdr
    var codec = Codec.hevc
    var stabilization = Stabilization.automatic
    var autoFrameRate = true
    /// Nil uses the active format's default aperture.
    var cinematicAperture: Float? = nil
    /// Records the front camera as the preview shows it, like a mirror.
    var mirrorsFrontCamera = false
    /// The Camera app's Cinematic mode: the subject stays sharp and the
    /// background blurs, following whoever is in frame. It records only some
    /// sizes and frame rates, so the other choices move to the nearest of those.
    var cinematic = false
    /// Saves depth with an ordinary video, so its background can be blurred
    /// when it's edited. Cinematic mode always saves its own.
    var savesDepth = false
    /// Brighter or darker than the camera would choose, in stops, like the
    /// Camera app's exposure control. Zero leaves it to the camera. It works
    /// in Cinematic mode too, and changes without starting the camera over.
    var exposure: Float = 0

    /// The stops the exposure can move, as in the Camera app.
    static let exposureRange: ClosedRange<Float> = -2...2

    init() {}

    /// A save from before a setting existed keeps its default for it, and the
    /// rest of the reader's choices.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, or fallback: T) -> T {
            (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        resolution = value(.resolution, or: resolution)
        frameRate = value(.frameRate, or: frameRate)
        dynamicRange = value(.dynamicRange, or: dynamicRange)
        codec = value(.codec, or: codec)
        stabilization = value(.stabilization, or: stabilization)
        mirrorsFrontCamera = value(.mirrorsFrontCamera, or: mirrorsFrontCamera)
        cinematic = value(.cinematic, or: cinematic)
        savesDepth = value(.savesDepth, or: savesDepth)
        autoFrameRate = value(.autoFrameRate, or: autoFrameRate)
        cinematicAperture = value(.cinematicAperture, or: cinematicAperture)
        exposure = value(.exposure, or: exposure)
    }

    /// Everything but the exposure matches, so only the exposure needs to change.
    func differsOnlyInExposure(from other: CameraSettings) -> Bool {
        var same = self
        same.exposure = other.exposure
        return same == other && exposure != other.exposure
    }

    /// Capture frame rates. High frame rates play at real speed unless retimed later.
    static let frameRates = [24, 25, 30, 60, 120]

    /// Auto FPS owns frame timing and uses the format's maximum. Enabling it
    /// on a 60 fps format would override a requested 30 fps limit.
    func allowsAutoFrameRate(formatMaximum: Double, supported: Bool) -> Bool {
        supported && !cinematic && !dynamicRange.isLog && [30, 60].contains(frameRate)
            && formatMaximum == Double(frameRate)
    }

    private static let key = "cameraSettings"

    /// Posted when Settings saves a change, so an open camera can follow it.
    static let didChange = Notification.Name("CameraSettings.didChange")

    static var saved: CameraSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(CameraSettings.self, from: data) else { return CameraSettings() }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

