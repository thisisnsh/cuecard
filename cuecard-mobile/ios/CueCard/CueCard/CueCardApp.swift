import SwiftUI
import FirebaseCore
import FirebaseAnalytics
import FirebaseCrashlytics

@main
struct CueCardApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var settingsService = SettingsService.shared
    @StateObject private var notifications = RemoteNotificationService.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settingsService)
                .environmentObject(notifications)
                .preferredColorScheme(settingsService.settings.themePreference.colorScheme)
                .themedFont()
                .task {
                    await notifications.refresh()
                }
                .onChange(of: scenePhase) { _, phase in
                    // Coming back to the app is the natural moment to pick up a
                    // new notice. The service throttles itself, so this is cheap.
                    guard phase == .active else {
                        // A deletion doesn't wait for the app to come back.
                        if phase == .background { settingsService.finishDeleting() }
                        return
                    }
                    CueCardsSession.shared.refreshLockScreen()
                    // Notes in the notes folder may have been edited elsewhere.
                    settingsService.syncNotesFolder()
                    Task { await notifications.refresh() }
                }
        }
    }
}

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        FirebaseApp.configure()

        // Configure Crashlytics
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)

        // The language the app is showing, which can differ from the phone's.
        // One event per language, so the Events report counts each one's users
        // as it is. Event names can't hold a hyphen, so pt-BR becomes pt_br.
        let language = (Bundle.main.preferredLocalizations.first ?? "en").lowercased().replacingOccurrences(of: "-", with: "_")
        Analytics.logEvent("app_language_\(language)", parameters: nil)

        Analytics.logEvent(AnalyticsEventAppOpen, parameters: nil)

        // At launch, so a command from the watch that launched the app in the
        // background is heard.
        WatchSessionService.shared.activate()

        _ = CueCardsSession.shared.restoreIfNeeded()
        SettingsService.shared.removeUnusedImages()
        Task { await CueCardsLockScreen.removeLegacyNotifications() }
        return true
    }
}

// MARK: - Analytics Helper
struct AnalyticsEvents {
    static func logButtonClick(_ buttonName: String, screen: String, parameters: [String: Any]? = nil) {
        var params: [String: Any] = [
            "button_name": buttonName,
            "screen_name": screen
        ]
        if let additionalParams = parameters {
            params.merge(additionalParams) { _, new in new }
        }
        Analytics.logEvent("button_click", parameters: params)
        Crashlytics.crashlytics().log("Button clicked: \(buttonName) on \(screen)")
    }
}

extension Binding {
    /// The same value, logged as a click whenever a toggle or picker sets it.
    func loggingClicks(_ buttonName: String, screen: String) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { newValue in
                AnalyticsEvents.logButtonClick(buttonName, screen: screen)
                wrappedValue = newValue
            }
        )
    }
}

extension Binding where Value == Bool {
    /// The same switch, logged as a click whenever it's flipped, with which
    /// way it went.
    func loggingToggle(_ buttonName: String, screen: String) -> Binding<Bool> {
        Binding(
            get: { wrappedValue },
            set: { newValue in
                AnalyticsEvents.logButtonClick(buttonName, screen: screen, parameters: ["value": newValue ? "on" : "off"])
                wrappedValue = newValue
            }
        )
    }
}

extension Binding where Value == String {
    /// The same text, kept to the length a script's title is saved with.
    func limitedToTitle() -> Binding<String> {
        Binding(
            get: { wrappedValue },
            set: { wrappedValue = SavedNote.limitedTitle($0) }
        )
    }
}

// MARK: - External Links
enum AppLinks {
    static let sourceCode = URL(string: "https://github.com/thisisnsh/cuecard")!
    static let privacyPolicy = URL(string: "https://cuecard.dev/privacy/")!
    static let appStore = URL(string: "https://apps.apple.com/app/id6757321325")!
    static let supportEmail = URL(string: "mailto:support@cuecard.dev?subject=CueCard%20Feedback")!

    /// An email to support about a translation, with the language's code.
    static func translationReport(language: String) -> URL {
        supportEmail(
            subject: "CueCard Translation Mistake (\(language))",
            body: String(localized: "Where in the app:\n\nWhat it says:\n\nWhat it should say:\n")
        )
    }

    /// An email to support about something that's broken, with what CueCard
    /// is allowed to use and the last thing that went wrong.
    static var bugReport: URL {
        supportEmail(
            subject: "CueCard Bug Report",
            body: String(localized: "What happened:\n\nWhat you expected:\n\nSteps to reproduce:\n"),
            details: [SupportDetails.permissions, SupportDetails.lastProblem]
        )
    }

    /// An email to support about Voice Control, with how the session went.
    static func followVoiceReport(metrics: VoiceSessionMetrics, stars: Int) -> URL {
        supportEmail(
            subject: "CueCard Voice Control Issue",
            body: String(localized: "What happened:\n\nWhat you expected:\n"),
            details: [
                "Voice Control · \(metrics.mode.rawValue) · \(Int(metrics.listenedSeconds))s listened · "
                    + "\(Int((metrics.progress * 100).rounded()))% of script" + rating(stars),
                "Script in \(metrics.scriptLanguage ?? "?") · listening in \(metrics.listeningLanguage ?? "?")",
                "Microphone \(metrics.microphone ?? "?") · "
                    + (metrics.usedRecorder ? "camera or audio recorder open" : "camera and audio recorder closed"),
                "Most words heard at once \(metrics.wordsHeard) · script moved \(metrics.moves) times",
                metrics.problems.isEmpty ? nil : "Stopped by: \(metrics.problems.joined(separator: ", "))"
            ]
        )
    }

    /// An email to support about Suggestions AI, with how the review went.
    static func suggestionsReport(metrics: SuggestionsMetrics, stars: Int) -> URL {
        supportEmail(
            subject: "CueCard Suggestions AI Issue",
            body: String(localized: "What happened:\n\nWhat you expected:\n"),
            details: [
                "Suggestions AI · \(metrics.isDeck ? "cards" : "teleprompter") · "
                    + "\(metrics.found) found · \(metrics.accepted) accepted · \(metrics.rejected) rejected" + rating(stars),
                "Script in \(metrics.scriptLanguage ?? "?")",
                SupportDetails.lastProblem
            ]
        )
    }

    /// An email to support about Help AI, with the last question asked and its
    /// answer. The sender sees both in the email, and can take them out.
    static func helpAIReport(metrics: HelpChatMetrics, stars: Int) -> URL {
        supportEmail(
            subject: "CueCard Help AI Issue",
            body: String(localized: "What happened:\n\nWhat you expected:\n"),
            details: [
                "Help AI · \(metrics.questions) asked · \(metrics.failed) failed" + rating(stars),
                metrics.lastQuestion.map { "Last question: \($0.prefix(500))" },
                metrics.lastAnswer.map { "Answer: \($0.prefix(1000))" },
                SupportDetails.lastProblem
            ]
        )
    }

    /// An email to support asking for something new.
    static var featureRequest: URL {
        supportEmail(
            subject: "CueCard Feature Request",
            body: String(localized: "What would you like CueCard to do?\n")
        )
    }

    /// The stars given, to end a line with, if any were.
    private static func rating(_ stars: Int) -> String {
        stars > 0 ? " · \(stars)/5" : ""
    }

    /// An email to support, with the details a line each under what the sender
    /// writes. The subject stays English so emails sort together whatever the
    /// language.
    private static func supportEmail(subject: String, body: String, details: [String?] = []) -> URL {
        let footer = (details.compactMap { $0 } + [SupportDetails.app]).joined(separator: "\n")
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "support@cuecard.dev"
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body + "\n\n—\n" + footer)
        ]
        return components.url ?? supportEmail
    }

    /// What goes out when someone shares the app.
    static let shareMessage = String(localized: "Check out \(appStore.absoluteString)", comment: "Shared with a link to CueCard on the App Store")
}
