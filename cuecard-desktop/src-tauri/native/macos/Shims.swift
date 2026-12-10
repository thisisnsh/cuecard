import Foundation

// What the iOS files compiled in here expect from the rest of the iPhone app.
// The desktop reports its own analytics from the window, so these do nothing.

enum AnalyticsEvents {
    static func logButtonClick(_ name: String, screen: String, parameters: [String: Any] = [:]) {}
}
