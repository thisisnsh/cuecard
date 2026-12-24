import Foundation

// What the iOS files compiled in here expect from the rest of the iPhone app.
// The desktop reports its own analytics from the window, so these do nothing.

enum AnalyticsEvents {
    static func logButtonClick(_ name: String, screen: String, parameters: [String: Any] = [:]) {}
}

/// The window remembers problems for a report itself, from the events it gets.
enum SupportDetails {
    static func recordProblem(_ what: String, _ error: Error? = nil) {}
}

/// Listening here is `SpeechListener`'s.
enum VoiceFollower {
    @MainActor static func languageCode(of text: String) -> String {
        SpeechListener.languageCode(of: text)
    }
}
