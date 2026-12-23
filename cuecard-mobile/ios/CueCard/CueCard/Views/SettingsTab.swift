import FirebaseAnalytics
import FirebaseCrashlytics
import SwiftUI

/// The Settings tab: a page for each part of the app, with what it's set to
/// beside its name.
struct SettingsTab: View {
    @EnvironmentObject private var settingsService: SettingsService
    @EnvironmentObject private var notifications: RemoteNotificationService
    @ObservedObject private var watch = WatchSessionService.shared
    @State private var showingHelp = false
    /// Read again whenever the tab shows, as a reader can change them too.
    @State private var camera = CameraSettings.saved
    @State private var audio = AudioSettings.saved

    static let screen = "settings"

    private var settings: TeleprompterSettings { settingsService.settings }

    private var isCrashlyticsTestEnabled: Bool {
        ProcessInfo.processInfo.environment["CRASHLYTICS_TEST_CRASH"] == "1"
    }

    var body: some View {
        NavigationStack {
            ThemedList {
                // Quieter than the banner over the scripts: cross-promotion,
                // deprecation notices, that sort of thing.
                if let notification = notifications.notification(for: .settingsRow) {
                    Section {
                        NotificationRow(notification: notification)
                    }
                }

                Section("Reading") {
                    page("Teleprompter", systemImage: ScriptMode.teleprompter.systemImage,
                         value: Text("\(settings.linesPerMinute) lines/min")) { TeleprompterPage() }
                    page("Cards", systemImage: ScriptMode.cards.systemImage,
                         value: Text("Text \(settings.cards.fontSize)", comment: "The size of the text on cards")) { CardsPage() }
                    if ReaderLauncher.canFloat {
                        page("Floating Window", systemImage: "pip", value: shape) { FloatingPage() }
                    }
                }

                Section("Recording") {
                    page("Camera", systemImage: "video",
                         value: Text(verbatim: "\(camera.resolution.label), " + String(localized: "\(camera.frameRate) fps"))) { CameraPage() }
                    page("Audio", systemImage: "waveform", value: audioQuality) { AudioPage() }
                }

                Section {
                    ThemeRow(screen: Self.screen, showsIcon: true)
                    if watch.isPaired {
                        page("Apple Watch", systemImage: "applewatch",
                             value: Text(verbatim: watch.isWatchAppInstalled ? settingsService.watchNoteIDs.count.formatted() : "")) { WatchPage() }
                    }
                    LanguageRows(screen: Self.screen)
                } header: {
                    Text(verbatim: "CueCard")
                }

                StorageSection(screen: Self.screen)
                AboutSection(screen: Self.screen)

                if isCrashlyticsTestEnabled {
                    Section {
                        Button(role: .destructive) {
                            AnalyticsEvents.logButtonClick("test_crash", screen: Self.screen)
                            Crashlytics.crashlytics().log("Manually triggered test crash")
                            fatalError("Crashlytics test crash")
                        } label: {
                            Text("Trigger Test Crash")
                        }
                    } footer: {
                        Text("This intentionally crashes the app to verify Crashlytics reporting.")
                    }
                }
            }
            .themedLargeTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        AnalyticsEvents.logButtonClick("open_help", screen: Self.screen)
                        showingHelp = true
                    } label: {
                        Label("Help", systemImage: "questionmark")
                    }
                }
            }
            .onAppear {
                camera = CameraSettings.saved
                audio = AudioSettings.saved
                Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                    AnalyticsParameterScreenName: Self.screen,
                    AnalyticsParameterScreenClass: "SettingsTab"
                ])
            }
        }
        .helpSheet(for: .settings, isPresented: $showingHelp)
    }

    private var shape: Text {
        switch settings.overlayAspectRatio {
        case .ratio16x9: Text("Wide")
        case .ratio4x3: Text("Standard")
        case .ratio1x1: Text("Square")
        }
    }

    private var audioQuality: Text {
        switch audio.quality {
        case .standard: Text("Standard")
        case .high: Text("High")
        case .lossless: Text("Lossless")
        }
    }

    private func page(_ title: LocalizedStringKey, systemImage: String, value: Text,
                      @ViewBuilder _ destination: () -> some View) -> some View {
        NavigationLink {
            destination()
                .themedNavigationTitle(title)
        } label: {
            LabeledContent {
                value
            } label: {
                Label(title, systemImage: systemImage)
            }
        }
    }
}

// MARK: - Pages

/// The script as it'll read, above what sets it.
private struct TeleprompterPage: View {
    @EnvironmentObject private var settingsService: SettingsService
    private static let screen = "teleprompter_settings"

    var body: some View {
        let settings = settingsService.settings
        ThemedList {
            Section {
                ReaderPreview(content: SettingsService.sampleText(for: .teleprompter),
                              fontSize: CGFloat(settings.fontSize), alignment: settings.textAlignment)
                    .opacity(settings.textVisibility)
                    .scaleEffect(x: settings.mirrorsText ? -1 : 1, y: settings.flipsTextVertically ? -1 : 1)
                    .frame(height: 180)
                    .bareRow()
            }
            TeleprompterReadingSection(header: "Reading", screen: Self.screen)
            MirroringSection(screen: Self.screen)
            EditorSection(mode: .teleprompter, header: "Writing", screen: Self.screen)
        }
        .scrollDismissesKeyboard(.immediately)
        .numberPadDoneButton()
    }
}

private struct CardsPage: View {
    @EnvironmentObject private var settingsService: SettingsService
    private static let screen = "cards_settings"

    var body: some View {
        ThemedList {
            Section {
                ReaderPreview(content: CueCards.cards(in: SettingsService.sampleText(for: .cards)).first ?? "",
                              fontSize: CGFloat(settingsService.settings.cards.fontSize))
                    .frame(height: 180)
                    .bareRow()
            }
            CardsReadingSection(header: "Reading", screen: Self.screen)
            EditorSection(mode: .cards, header: "Writing", screen: Self.screen)
        }
        .scrollDismissesKeyboard(.immediately)
        .numberPadDoneButton()
    }
}

private struct FloatingPage: View {
    var body: some View {
        ThemedList {
            Section {
                FloatingWindowPreview(content: SettingsService.sampleText(for: .teleprompter))
                    .bareRow()
            }
            FloatingWindowSection(screen: "floating_settings")
        }
        .scrollDismissesKeyboard(.immediately)
        .numberPadDoneButton()
    }
}

private struct CameraPage: View {
    var body: some View {
        ThemedList {
            CameraSection(recorder: nil, showsSync: true, screen: "camera_settings")
        }
    }
}

private struct AudioPage: View {
    var body: some View {
        ThemedList {
            AudioSection(screen: "audio_settings")
        }
    }
}

/// Which decks are kept on the watch, to read without the iPhone, and how big
/// it draws them. On a paired watch without CueCard, how to install it.
private struct WatchPage: View {
    @EnvironmentObject private var settingsService: SettingsService
    @ObservedObject private var watch = WatchSessionService.shared
    @Environment(\.openURL) private var openURL

    private static let screen = "watch_settings"
    /// The Watch app on the iPhone, open on its App Store.
    private static let watchAppURL = URL(string: "itms-watchs://")!

    private var notes: [SavedNote] {
        settingsService.savedNotes.sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        ThemedList {
            if watch.isWatchAppInstalled {
                Section {
                    Picker(selection: $settingsService.settings.watch.cardTextSize
                        .loggingClicks("settings_watch_text_size", screen: Self.screen)) {
                        ForEach(WatchCardTextSize.allCases, id: \.self) { size in
                            Text(size.displayName).tag(size)
                        }
                    } label: {
                        SettingLabel("Card Text Size", detail: "Size of cards on your Apple Watch.")
                    }
                }
                if !notes.isEmpty {
                    Section {
                        ForEach(notes) { note in
                            Toggle(isOn: Binding(
                                get: { settingsService.watchNoteIDs.contains(note.id) },
                                set: { isOn in
                                    AnalyticsEvents.logButtonClick(isOn ? "watch_add_note" : "watch_remove_note", screen: Self.screen)
                                    settingsService.setOnWatch(isOn, noteID: note.id)
                                }
                            )) {
                                Label(note.title, systemImage: note.mode.systemImage)
                                    .lineLimit(1)
                            }
                        }
                    } header: {
                        Text("Keep on Apple Watch")
                    } footer: {
                        Text("Read these on your watch without your iPhone.")
                    }
                }
            } else {
                Section {
                    Button("Install on Apple Watch") {
                        AnalyticsEvents.logButtonClick("watch_install", screen: Self.screen)
                        openURL(Self.watchAppURL)
                    }
                    .foregroundStyle(.tint)
                } footer: {
                    Text("Opens the Watch app. Scroll to Available Apps, then tap Install next to CueCard.")
                }
            }
        }
    }
}
