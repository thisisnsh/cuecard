import AVFoundation
import Photos
import Speech
import UIKit

/// What a support email says about the app and the iPhone, under what the
/// sender writes. Always in English, for whoever reads it, and never with
/// anything from a script, a file's name or the name of a device.
enum SupportDetails {
    /// The app, the iPhone and the language, for every email.
    static var app: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let system = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        let device = ProcessInfo.processInfo.isiOSAppOnMac ? "Mac"
            : DeviceModel.name.map { "\($0) (\(DeviceModel.identifier))" } ?? DeviceModel.identifier
        let language = Bundle.main.preferredLocalizations.first ?? "en"
        return "CueCard \(version) (\(build)) · \(device) · \(system) · app in \(language)"
    }

    /// What CueCard has been allowed to use. Most things that don't work
    /// come down to one of these.
    static var permissions: String {
        let microphone = switch AVAudioApplication.shared.recordPermission {
        case .granted: "allowed"
        case .denied: "denied"
        case .undetermined: "not asked"
        @unknown default: "unknown"
        }
        let speech = switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked"
        @unknown default: "unknown"
        }
        let camera = switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked"
        @unknown default: "unknown"
        }
        let photos = switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
        case .authorized, .limited: "allowed"
        case .denied: "denied"
        case .restricted: "restricted"
        case .notDetermined: "not asked"
        @unknown default: "unknown"
        }
        return "Microphone \(microphone) · Speech \(speech) · Camera \(camera) · Photos \(photos)"
    }

    // MARK: Last Problem

    private static let problemKey = "support_last_problem"
    private static let problemDateKey = "support_last_problem_date"
    /// Older than this, a problem isn't likely to be what's being reported.
    private static let problemLifetime: TimeInterval = 24 * 60 * 60

    /// Remembers something that went wrong, for a bug report sent soon after,
    /// even if the app was closed in between. Of the error, only its domain and
    /// code are kept: the rest can name files. Called from any thread.
    static func recordProblem(_ what: String, _ error: Error? = nil) {
        var problem = what
        if let error = error as NSError? { problem += " (\(error.domain) \(error.code))" }
        UserDefaults.standard.set(problem, forKey: problemKey)
        UserDefaults.standard.set(Date(), forKey: problemDateKey)
    }

    /// The last thing that went wrong in the past day, and how long ago.
    static var lastProblem: String? {
        guard let problem = UserDefaults.standard.string(forKey: problemKey),
              let date = UserDefaults.standard.object(forKey: problemDateKey) as? Date else { return nil }
        let age = Date().timeIntervalSince(date)
        guard age >= 0, age < problemLifetime else { return nil }
        let minutes = Int(age / 60)
        return "Last error: \(problem), " + (minutes < 60 ? "\(minutes) min ago" : "\(minutes / 60) h ago")
    }
}
