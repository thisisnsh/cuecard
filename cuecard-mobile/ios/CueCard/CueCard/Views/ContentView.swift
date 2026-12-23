import SwiftUI

/// The app's tabs.
enum AppTab: String {
    case scripts, takes, settings
}

/// The welcome a new install opens on, then the app's tabs.
struct ContentView: View {
    @EnvironmentObject var settingsService: SettingsService
    @ObservedObject private var whatsNew = WhatsNewService.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if settingsService.hasSeenWelcome {
                MainTabs()
                    .transition(.opacity)
            } else {
                WelcomeView()
                    .transition(.opacity)
            }
        }
        .tint(AppColors.accent(for: colorScheme))
        .animation(.easeInOut(duration: 0.3), value: settingsService.hasSeenWelcome)
        .task {
            // Let the first screen settle before floating anything over it.
            try? await Task.sleep(nanoseconds: 500_000_000)
            whatsNew.presentIfUnseen(hasSeenWelcome: settingsService.hasSeenWelcome)
        }
    }
}

/// Scripts, takes and settings. The app opens on Scripts.
private struct MainTabs: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var cardsSession = CueCardsSession.shared
    @State private var tab = AppTab.scripts
    /// A deck opened from the watch.
    @State private var showingWatchCards = false

    var body: some View {
        TabView(selection: Binding(get: { tab }, set: { choice in
            AnalyticsEvents.logButtonClick("tab_\(choice.rawValue)", screen: "tabs")
            tab = choice
        })) {
            LibraryView()
                .tabItem { Label("Scripts", systemImage: "doc.text") }
                .tag(AppTab.scripts)
            TakesTab()
                .tabItem { Label("Takes", systemImage: "film.stack") }
                .tag(AppTab.takes)
            SettingsTab()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .fullScreenCover(isPresented: $showingWatchCards, onDismiss: {
            // There's nowhere here to ask how Voice Control went, and it
            // shouldn't be asked after some later read instead.
            VoiceFeedback.shared.pending = nil
        }) {
            CueCardsView(cards: nil, title: cardsSession.title, deckID: cardsSession.deckID)
                // Passed on by hand: as an iPad app on a Mac, a full screen
                // cover doesn't inherit environment objects.
                .environmentObject(settingsService)
        }
        .onAppear(perform: showCardsOpenedOnWatch)
        .onChange(of: cardsSession.sessionID) { showCardsOpenedOnWatch() }
        .onChange(of: scenePhase) { showCardsOpenedOnWatch() }
    }

    /// A deck opened from the watch comes up here too, unless something else
    /// is up already: a deck opened here is one of those.
    private func showCardsOpenedOnWatch() {
        guard scenePhase == .active, !cardsSession.cards.isEmpty, !showingWatchCards,
              !isPresenting else { return }
        showingWatchCards = true
    }

    private var isPresenting: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .contains { $0.rootViewController?.presentedViewController != nil }
    }
}

#Preview {
    ContentView()
        .environmentObject(SettingsService.shared)
        .environmentObject(RemoteNotificationService.shared)
}
