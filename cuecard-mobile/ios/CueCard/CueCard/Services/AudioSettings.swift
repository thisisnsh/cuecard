import AVFoundation

/// How the microphone records an audio take: its quality, and which
/// microphone. Chosen in the audio recorder's own Settings, for both modes.
struct AudioSettings: Codable, Equatable, Sendable {
    enum Quality: String, Codable, CaseIterable, Sendable {
        /// AAC in mono: small files, plenty for a voice note.
        case standard
        /// AAC at the encoder's best, in stereo from a microphone that has it.
        case high
        /// Apple Lossless: every detail the microphone hears, in big files.
        case lossless
    }

    var quality = Quality.high
    /// The chosen microphone's port ID, or nil for the one iOS picks: the
    /// one plugged in or connected last, else the iPhone's own.
    var microphoneID: String?

    init() {}

    /// A save from before a setting existed keeps its default for it.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        quality = (try? container.decodeIfPresent(Quality.self, forKey: .quality)) ?? .high
        microphoneID = try? container.decodeIfPresent(String.self, forKey: .microphoneID)
    }

    /// The recorder's settings for this quality, at the microphone's own
    /// rate and with up to as many channels as it has.
    func recorderSettings(sampleRate: Double, inputChannels: Int) -> [String: Any] {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        let channels = quality == .standard ? 1 : min(max(inputChannels, 1), 2)
        switch quality {
        case .standard, .high:
            return [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: channels,
                AVEncoderAudioQualityKey: (quality == .high ? AVAudioQuality.max : .medium).rawValue
            ]
        case .lossless:
            return [
                AVFormatIDKey: kAudioFormatAppleLossless,
                AVSampleRateKey: rate,
                AVNumberOfChannelsKey: channels,
                AVEncoderBitDepthHintKey: 24
            ]
        }
    }

    private static let key = "audioSettings"

    /// Posted when Settings saves a change, so an open recorder can follow it.
    static let didChange = Notification.Name("AudioSettings.didChange")

    static var saved: AudioSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(AudioSettings.self, from: data) else { return AudioSettings() }
        return settings
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}
