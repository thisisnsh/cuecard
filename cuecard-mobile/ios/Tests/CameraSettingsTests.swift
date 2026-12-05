import Foundation

/// Runs against the production settings model without a simulator or camera.
/// xcrun swiftc CueCard/CueCard/Services/CameraSettings.swift Tests/CameraSettingsTests.swift -o /tmp/cuecard-camera-tests
/// /tmp/cuecard-camera-tests
@main
struct CameraSettingsTests {
    static func main() throws {
        let decoder = JSONDecoder()
        let defaults = CameraSettings()
        precondition(defaults.resolution == .uhd4K && defaults.dynamicRange == .hdr)
        precondition(defaults.codec == .hevc && defaults.frameRate == 30)
        precondition(defaults.stabilization == .automatic && defaults.autoFrameRate)
        precondition(!defaults.cinematic && defaults.cinematicAperture == nil)
        precondition(defaults.exposure == 0)

        // An existing install must retain every explicit choice, including SDR.
        let legacy = try decoder.decode(CameraSettings.self, from: Data(#"{"resolution":1080,"frameRate":60,"dynamicRange":"sdr","codec":"h264","stabilization":"standard","mirrorsFrontCamera":true,"cinematic":true}"#.utf8))
        precondition(legacy.resolution == .hd1080 && legacy.frameRate == 60)
        precondition(legacy.dynamicRange == .sdr && legacy.codec == .h264)
        precondition(legacy.stabilization == .standard && legacy.mirrorsFrontCamera && legacy.cinematic)
        precondition(legacy.autoFrameRate && legacy.cinematicAperture == nil && legacy.exposure == 0)

        // Missing, malformed or future settings must not discard other preferences.
        let partial = try decoder.decode(CameraSettings.self, from: Data(#"{"frameRate":25,"codec":"futureCodec","cinematicAperture":"invalid"}"#.utf8))
        precondition(partial.frameRate == 25 && partial.codec == .hevc && partial.cinematicAperture == nil)
        let empty = try decoder.decode(CameraSettings.self, from: Data("{}".utf8))
        precondition(empty == defaults)
        var cinematic = legacy
        cinematic.cinematicAperture = 2.8
        cinematic.autoFrameRate = false
        cinematic.stabilization = .enhanced
        cinematic.exposure = -0.7
        let roundTrip = try decoder.decode(CameraSettings.self, from: JSONEncoder().encode(cinematic))
        precondition(roundTrip == cinematic)

        // Only an exposure change skips reconfiguring the camera.
        var brighter = cinematic
        brighter.exposure = 1
        precondition(brighter.differsOnlyInExposure(from: cinematic))
        precondition(!cinematic.differsOnlyInExposure(from: cinematic))
        brighter.frameRate = 30
        precondition(!brighter.differsOnlyInExposure(from: cinematic))

        // Both sensor orientations, and the Center Stage square readouts.
        for (width, height, expected) in [(1280, 720, 720), (1920, 1080, 1080), (3840, 2160, 2160)] {
            precondition(CameraSettings.Resolution.matchingVideoDimensions(width: width, height: height, supportsDynamic16x9: false)?.rawValue == expected)
            precondition(CameraSettings.Resolution.matchingVideoDimensions(width: height, height: width, supportsDynamic16x9: false)?.rawValue == expected)
            precondition(CameraSettings.Resolution.matchingVideoDimensions(width: width, height: width, supportsDynamic16x9: true)?.rawValue == expected)
            precondition(CameraSettings.Resolution.matchingVideoDimensions(width: width, height: width, supportsDynamic16x9: false) == nil)
        }
        precondition(CameraSettings.Resolution.matchingVideoDimensions(width: 4032, height: 3024, supportsDynamic16x9: false) == nil)
        precondition(CameraSettings.Resolution.matchingVideoDimensions(width: 4032, height: 4032, supportsDynamic16x9: true) == nil)

        // Auto FPS must not override a 24/25/30 fps request with a 60 fps maximum.
        var timing = defaults
        precondition(timing.allowsAutoFrameRate(formatMaximum: 30, supported: true))
        precondition(!timing.allowsAutoFrameRate(formatMaximum: 60, supported: true))
        precondition(!timing.allowsAutoFrameRate(formatMaximum: 30, supported: false))
        for rate in [24, 25, 120] {
            timing.frameRate = rate
            precondition(!timing.allowsAutoFrameRate(formatMaximum: Double(rate), supported: true))
        }
        timing.frameRate = 60
        precondition(timing.allowsAutoFrameRate(formatMaximum: 60, supported: true))
        timing.cinematic = true
        precondition(!timing.allowsAutoFrameRate(formatMaximum: 60, supported: true))
        timing.cinematic = false
        for range in [CameraSettings.DynamicRange.appleLog, .appleLog2] {
            timing.dynamicRange = range
            precondition(!timing.allowsAutoFrameRate(formatMaximum: 60, supported: true))
        }
        print("PASS: settings migration, defaults, round-trip, exposure-only changes, sensor dimensions and Auto FPS constraints")
    }
}
