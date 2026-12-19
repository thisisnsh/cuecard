import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import FirebaseAnalytics
import FirebaseCrashlytics

// MARK: - Settings

/// Which screen Settings was opened from. Each shows its own settings first.
/// The camera's, from its gear in a reader, show only the camera's.
enum SettingsPage: Equatable {
    case library
    case editor(ScriptMode)
    case reader(ScriptMode)
    case camera(ScriptMode)
    /// The audio recorder's, opened from its gear.
    case audio(ScriptMode)

    var isEditor: Bool {
        if case .editor = self { return true }
        return false
    }

    var isReader: Bool {
        if case .reader = self { return true }
        return false
    }
}

/// The groups of settings that belong to one screen, in the order Show All
/// Settings lists them.
private enum SettingsGroup: CaseIterable {
    case storage, appearance
    case teleprompterEditor, cardsEditor
    case teleprompterReading, mirroring, floatingWindow
    case cardsReading
    case camera
    case audio

    /// Its rows, in order. The camera's are the ones it can show at all: which
    /// it does show depends on the camera.
    var items: [SettingsItem] {
        switch self {
        case .storage: [.storageFolder]
        case .appearance: [.theme, .language]
        case .teleprompterEditor: [.editorTextSize, .editorCueColor, .editorTimer]
        case .cardsEditor: [.deckTextSize, .deckCueColor, .deckTimer, .newCards]
        case .teleprompterReading:
            [.scrollSpeed, .scriptTextSize, .textVisibility, .textAlignment, .readingGuide, .scriptMargins]
        case .mirroring: [.flipHorizontally, .flipVertically]
        case .floatingWindow: [.floatingTextSize, .floatingLayout, .floatingRotation]
        case .cardsReading: [.cardTextSize, .cardMargins, .lockScreen]
        case .camera:
            [.cameraSync, .cameraVisibility, .cinematicMode, .centerStage, .depth, .saveDepth, .resolution,
             .frameRate, .autoFrameRate, .dynamicRange, .codec, .stabilization, .mirrorFrontCamera]
        case .audio: [.audioQuality, .microphone]
        }
    }
}

/// Settings, opened from the library, the editor and both readers. Each
/// shows the settings for its own screen, then Apple Watch and About,
/// which every one has. Show All Settings adds the groups of every
/// other screen below, until Settings closes. The camera's, opened from its
/// own gear, show only the camera's settings. Its ? walks through them.
struct SettingsView: View {
    let page: SettingsPage
    /// The camera under a reader, while it's on. Its group follows it.
    let camera: CameraRecorder?
    /// The settings it was opened for, from a walkthrough: it scrolls to them
    /// and marks them for a moment.
    let focus: [SettingsItem]

    @EnvironmentObject var settingsService: SettingsService
    // Not from the environment: a reader's full screen cover may not pass it on.
    @ObservedObject private var notifications = RemoteNotificationService.shared

    /// Every screen's settings are shown. Not kept: Settings opens with only
    /// its own screen's each time.
    @State private var showsAll = false
    @State private var showingHelp = false

    init(page: SettingsPage = .library, camera: CameraRecorder? = nil, focus: [SettingsItem] = []) {
        self.page = page
        self.camera = camera
        self.focus = focus
        // Another screen's settings are only there with all of them shown.
        let others = SettingsGroup.allCases.filter { !Self.ownGroups(of: page).contains($0) }.flatMap(\.items)
        _showsAll = State(initialValue: focus.contains { others.contains($0) })
    }

    private var isCrashlyticsTestEnabled: Bool {
        ProcessInfo.processInfo.environment["CRASHLYTICS_TEST_CRASH"] == "1"
    }

    private var screen: String {
        switch page {
        case .library: "settings"
        case .editor: "editor_settings"
        case .reader(.teleprompter): "teleprompter_settings"
        case .reader(.cards): "cards_settings"
        case .camera: "camera_settings"
        case .audio: "audio_settings"
        }
    }

    private var title: LocalizedStringKey {
        switch page {
        case .library: "Settings"
        case .editor(.teleprompter): "Teleprompter Editor"
        case .editor(.cards): "Cards Editor"
        case .reader(.teleprompter): "Teleprompter"
        case .reader(.cards): "Cards"
        case .camera: "Camera"
        case .audio: "Audio"
        }
    }

    /// This screen's own groups, in order.
    private var ownGroups: [SettingsGroup] { Self.ownGroups(of: page) }

    private static func ownGroups(of page: SettingsPage) -> [SettingsGroup] {
        switch page {
        case .library: return [.storage, .appearance]
        case .editor(.teleprompter): return [.teleprompterEditor]
        case .editor(.cards): return [.cardsEditor]
        case .reader(.teleprompter): return [.teleprompterReading, .mirroring, .floatingWindow]
        case .reader(.cards): return [.cardsReading]
        case .camera: return [.camera]
        case .audio: return [.audio]
        }
    }

    private var otherGroups: [SettingsGroup] {
        SettingsGroup.allCases.filter { !ownGroups.contains($0) }
    }

    /// Sync with Teleprompter does nothing for cards.
    private var showsCameraSync: Bool { page != .reader(.cards) && page != .camera(.cards) }

    /// What the ? walks through: this screen's own settings, as they are now,
    /// then what every page has.
    private var walkthroughItems: [SettingsItem] {
        var items = ownGroups.flatMap { group in
            guard group == .camera else { return group.items }
            return CameraRows.items(for: CameraSettings.saved, position: camera?.device?.position, showsSync: showsCameraSync)
        }
        switch page {
        case .camera, .audio: return items
        default: break
        }
        let watch = WatchSessionService.shared
        if watch.isWatchAppInstalled { items.append(.watchTextSize) } else if watch.isPaired { items.append(.watchInstall) }
        items.append(.help)
        if !showsAll { items.append(.showAll) }
        return items
    }

    private func settingsScreen<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        SettingsScreen(screen: screen, title: title, focus: focus, steps: { WalkthroughGuide.settings(walkthroughItems) },
                       onHelp: { showingHelp = true }, content: content)
    }

    var body: some View {
        if case .camera = page {
            settingsScreen {
                section(for: .camera, isOwn: true)
            }
        } else if case .audio = page {
            settingsScreen {
                section(for: .audio, isOwn: true)
            }
        } else {
            pageSettings
        }
    }

    private var pageSettings: some View {
        settingsScreen {
            if page == .library {
                remoteMessageSection
            }

            ForEach(ownGroups, id: \.self) { group in
                section(for: group, isOwn: true)
            }

            WatchAndAboutSection(screen: screen) { showingHelp = true }

            Section {
                Button(showsAll ? LocalizedStringKey("Hide All Settings") : LocalizedStringKey("Show All Settings")) {
                    AnalyticsEvents.logButtonClick(showsAll ? "settings_hide_all" : "settings_show_all", screen: screen)
                    withAnimation { showsAll.toggle() }
                }
                .settingRow(.showAll)
            }

            if showsAll {
                ForEach(otherGroups, id: \.self) { group in
                    section(for: group, isOwn: false)
                }
            }

            diagnosticsSection
        }
        .environmentObject(notifications)
        .helpSheet(for: .settings, isPresented: $showingHelp)
    }

    /// A group, named for its screen when it's shown away from it.
    @ViewBuilder
    private func section(for group: SettingsGroup, isOwn: Bool) -> some View {
        switch group {
        case .storage:
            StorageSection(screen: screen)
        case .appearance:
            AppearanceSection(screen: screen)
        case .teleprompterEditor:
            EditorSection(mode: .teleprompter, header: isOwn ? "Editor" : "Teleprompter Editor", screen: screen)
        case .cardsEditor:
            EditorSection(mode: .cards, header: isOwn ? "Editor" : "Cards Editor", screen: screen)
        case .teleprompterReading:
            TeleprompterReadingSection(header: isOwn ? "Reading" : "Teleprompter Reading", screen: screen)
        case .mirroring:
            MirroringSection(screen: screen)
        case .floatingWindow:
            FloatingWindowSection(screen: screen)
        case .cardsReading:
            CardsReadingSection(header: isOwn ? "Reading" : "Cards Reading", screen: screen)
        case .camera:
            CameraSection(recorder: camera, showsSync: showsCameraSync, screen: screen)
        case .audio:
            AudioSection(screen: screen)
        }
    }

    /// A notice from the worker, if there's one meant for Settings. Quieter than
    /// the home banner — cross-promotion, deprecation notices, that sort of thing.
    @ViewBuilder
    private var remoteMessageSection: some View {
        if let notification = notifications.notification(for: .settingsRow) {
            Section {
                NotificationRow(notification: notification)
            }
        }
    }

    @ViewBuilder
    private var diagnosticsSection: some View {
        if isCrashlyticsTestEnabled {
            Section {
                Button(role: .destructive) {
                    AnalyticsEvents.logButtonClick("test_crash", screen: screen)
                    Crashlytics.crashlytics().log("Manually triggered test crash")
                    fatalError("Crashlytics test crash")
                } label: {
                    Text("Trigger Test Crash")
                }
            } footer: {
                Text("This intentionally crashes the app to verify Crashlytics reporting.")
                    .font(.caption)
            }
        }
    }
}

/// The list Settings is built on, with a ? that walks through it, a Done
/// button and a way off the number pad, which has no return key.
private struct SettingsScreen<Content: View>: View {
    @Environment(\.dismiss) var dismiss
    @State private var walkthrough = Walkthrough()
    /// The rows Settings was opened for, marked until they've been noticed.
    @State private var marked: Set<SettingsItem> = []
    @State private var hasShownFocus = false

    let screen: String
    let title: LocalizedStringKey
    let focus: [SettingsItem]
    let steps: () -> [WalkthroughStep]
    let onHelp: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    content
                }
                .environment(\.settingsGuide, SettingsGuide(walkthrough: walkthrough, marked: marked))
                .scrollDismissesKeyboard(.immediately)
                .onChange(of: walkthrough.spot) { _, spot in
                    guard case .setting(let item) = spot else { return }
                    withAnimation { proxy.scrollTo(item, anchor: .center) }
                }
                .task { await showFocus(with: proxy) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Across from Done, which keeps its place at the edge.
                ToolbarItem(placement: .topBarLeading) {
                    WalkthroughButton(walkthrough: walkthrough, page: screen, intro: "settings", steps: steps, onStart: {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }) { _ in onHelp() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("settings_done", screen: screen)
                        dismiss()
                    }
                }
            }
            .numberPadDoneButton()
        }
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: screen,
                AnalyticsParameterScreenClass: "SettingsView"
            ])
        }
        .onDisappear { walkthrough.end() }
    }

    /// Scroll to the settings it was opened for, and mark them for a moment.
    private func showFocus(with proxy: ScrollViewProxy) async {
        // Once: the list also comes back from behind another page.
        guard let first = focus.first, !hasShownFocus else { return }
        hasShownFocus = true
        marked = Set(focus)
        // Once the sheet is up. Then again, as rows further down are only
        // measured on the way there.
        for pause in [350, 450] {
            try? await Task.sleep(for: .milliseconds(pause))
            guard !Task.isCancelled else { return }
            withAnimation { proxy.scrollTo(first, anchor: .center) }
        }
        try? await Task.sleep(for: .seconds(2.5))
        withAnimation(.easeOut(duration: 0.6)) { marked = [] }
    }
}

// MARK: - Finding Rows

/// What a row needs to be found by the walkthrough, and marked after it.
private struct SettingsGuide {
    var walkthrough: Walkthrough?
    var marked: Set<SettingsItem> = []
}

private struct SettingsGuideKey: EnvironmentKey {
    static let defaultValue = SettingsGuide()
}

private extension EnvironmentValues {
    var settingsGuide: SettingsGuide {
        get { self[SettingsGuideKey.self] }
        set { self[SettingsGuideKey.self] = newValue }
    }
}

private extension View {
    /// Names a row, for the walkthrough to light up and scroll to.
    func settingRow(_ item: SettingsItem) -> some View {
        modifier(SettingRow(item: item)).id(item)
    }
}

private struct SettingRow: ViewModifier {
    let item: SettingsItem
    @Environment(\.settingsGuide) private var guide
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .walkthroughSpot(.setting(item), in: guide.walkthrough)
            // None, for the list's own, unless it's marked.
            .listRowBackground(guide.marked.contains(item) ? background : nil)
    }

    private var background: some View {
        Color(.secondarySystemGroupedBackground)
            .overlay(AppColors.green(for: colorScheme).opacity(0.16))
    }
}

// MARK: - Library

/// The folder scripts are kept in as files: chosen here, then changed or
/// stopped from a menu. Stopping asks first, since its files are deleted.
private struct StorageSection: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme

    let screen: String

    @State private var showingPicker = false
    @State private var showingStop = false
    @State private var showingStopFailed = false
    @State private var errorMessage: String?

    /// The folder's name, or why there isn't one to show.
    private var value: String {
        guard settingsService.hasNotesFolder else {
            return String(localized: "None", comment: "Storage Folder in Settings, with no folder chosen")
        }
        return settingsService.notesFolderName ?? String(localized: "Can't Be Reached")
    }

    var body: some View {
        Section {
            Group {
                if settingsService.hasNotesFolder {
                    Menu {
                        Button {
                            AnalyticsEvents.logButtonClick("choose_notes_folder", screen: screen)
                            showingPicker = true
                        } label: {
                            Label("Change Folder", systemImage: "folder")
                        }
                        Button(role: .destructive) {
                            AnalyticsEvents.logButtonClick("stop_notes_folder", screen: screen)
                            showingStop = true
                        } label: {
                            Label("Stop Using Folder", systemImage: "externaldrive.badge.minus")
                        }
                    } label: {
                        row
                    }
                } else {
                    Button {
                        AnalyticsEvents.logButtonClick("choose_notes_folder", screen: screen)
                        showingPicker = true
                    } label: {
                        row
                    }
                }
            }
            .fileImporter(isPresented: $showingPicker, allowedContentTypes: [.folder]) { result in
                switch result {
                case .success(let url):
                    do {
                        try settingsService.chooseNotesFolder(url)
                    } catch {
                        errorMessage = String(localized: "This folder can't be used for your scripts.")
                    }
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            // Alerts rather than confirmation dialogs, which leave Cancel out
            // where they open as a popover.
            .alert("Stop Using Storage Folder?", isPresented: $showingStop) {
                Button("Cancel", role: .cancel) {
                    AnalyticsEvents.logButtonClick("stop_notes_folder_cancel", screen: screen)
                }
                Button("Stop Using Folder", role: .destructive) {
                    AnalyticsEvents.logButtonClick("stop_notes_folder_confirm", screen: screen)
                    if !settingsService.stopUsingNotesFolder() {
                        showingStopFailed = true
                    }
                }
            } message: {
                if let folder = settingsService.notesFolderName {
                    Text("The script files in “\(folder)” folder will be deleted. Your scripts stay in CueCard, but are deleted if the app is removed.")
                } else {
                    Text("Your scripts stay in CueCard, but are deleted if the app is removed.")
                }
            }
            .alert("Couldn't Delete Script Files", isPresented: $showingStopFailed) {
                Button("Keep Using Folder", role: .cancel) {
                    AnalyticsEvents.logButtonClick("stop_notes_folder_keep", screen: screen)
                }
                Button("Stop Anyway") {
                    AnalyticsEvents.logButtonClick("stop_notes_folder_anyway", screen: screen)
                    settingsService.stopUsingNotesFolderKeepingFiles()
                }
            } message: {
                if let folder = settingsService.notesFolderName {
                    Text("Some script files in “\(folder)” folder couldn't be deleted, so it's still in use. You can stop using it anyway and leave the files there.")
                } else {
                    Text("The storage folder can't be reached, so its script files couldn't be deleted. You can stop using it anyway and leave the files there.")
                }
            }
            .alert("Something Went Wrong", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .settingRow(.storageFolder)
        } header: {
            Text("Storage")
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            SettingLabel("Storage Folder", detail: "Keeps your scripts as files in a folder you pick.", wraps: true)
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                // A menu's label centers its lines otherwise.
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        }
        .contentShape(Rectangle())
    }
}

/// The theme, and the app's language, which lives in the Settings app, with
/// a way to report a mistake in its translation.
private struct AppearanceSection: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.openURL) private var openURL
    let screen: String

    /// The language the app is showing, as its code.
    private var languageCode: String { Bundle.main.preferredLocalizations.first ?? "en" }

    /// The language the app is showing, named in that language.
    private var languageName: String {
        Locale(identifier: languageCode).localizedString(forIdentifier: languageCode)?.localizedCapitalized ?? languageCode
    }

    var body: some View {
        Section {
            Picker(selection: $settingsService.settings.themePreference.loggingClicks("settings_theme", screen: screen)) {
                ForEach(ThemePreference.allCases, id: \.self) { theme in
                    Text(theme.displayName).tag(theme)
                }
            } label: {
                SettingLabel("Theme", detail: "Light, dark, or match your iPhone.")
            }
            .settingRow(.theme)

            // iOS keeps each app's language in the Settings app, which opens
            // on CueCard's page; choosing one there relaunches the app in it.
            // It's only offered once there is more than one language to
            // choose from, and iOS doesn't tell the app whether it is.
            Button {
                AnalyticsEvents.logButtonClick("language", screen: screen)
                openURL(URL(string: UIApplication.openSettingsURLString)!)
            } label: {
                HStack {
                    SettingLabel("Language", detail: "Chosen in the Settings app, once iOS has a second language.", wraps: true)
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    Spacer()
                    Text(languageName)
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
                .contentShape(Rectangle())
            }
            .settingRow(.language)

            // English is the original, so there's no translation to get wrong.
            if languageCode != "en" {
                Button {
                    AnalyticsEvents.logButtonClick("report_translation", screen: screen)
                    openURL(AppLinks.translationReport(language: languageCode))
                } label: {
                    HStack {
                        Text("Report a Translation Mistake")
                            .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        Spacer()
                        Image(systemName: "envelope")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    }
                    .contentShape(Rectangle())
                }
            }
        } header: {
            Text("Appearance")
        }
    }
}

// MARK: - Editor

/// A mode's editor: its text size, the color of its cues, and whether its
/// timer shows. Then the exact size, when asked for.
private struct EditorSection: View {
    @EnvironmentObject var settingsService: SettingsService

    let mode: ScriptMode
    let header: LocalizedStringKey
    let screen: String

    @AppStorage private var showsAdvanced: Bool

    init(mode: ScriptMode, header: LocalizedStringKey, screen: String) {
        self.mode = mode
        self.header = header
        self.screen = screen
        _showsAdvanced = AppStorage(wrappedValue: false, mode == .cards
                                    ? "settingsShowsAdvancedCardsEditor"
                                    : "settingsShowsAdvancedTeleprompterEditor")
    }

    private var isCards: Bool { mode == .cards }

    private var fontSize: Binding<Int> {
        isCards ? $settingsService.settings.cards.editorFontSize : $settingsService.settings.editorFontSize
    }

    var body: some View {
        Section {
            SizePresetPicker(
                title: "Text Size",
                detail: isCards ? "Size of the deck as you write it." : "Size of the script as you write it.",
                value: fontSize.loggingClicks(isCards ? "settings_cards_editor_text_size" : "settings_editor_text_size", screen: screen),
                presets: TeleprompterSettings.editorFontSizePresets
            )
            .settingRow(isCards ? .deckTextSize : .editorTextSize)

            CueColorPicker(detail: "Color of cues as you write and read.",
                           selection: (isCards ? $settingsService.settings.cards.cueColor : $settingsService.settings.cueColor)
                            .loggingClicks(isCards ? "settings_cards_cue_color" : "settings_cue_color", screen: screen))
                .settingRow(isCards ? .deckCueColor : .editorCueColor)

            Toggle(isOn: (isCards ? $settingsService.settings.cards.showsTimer : $settingsService.settings.showsTimer)
                .loggingClicks(isCards ? "settings_cards_show_timer" : "settings_show_timer", screen: screen)) {
                SettingLabel("Show Timer", detail: "Shows the timer as you read, and its button in the editor.", wraps: true)
            }
            .settingRow(isCards ? .deckTimer : .editorTimer)

            if isCards {
                SettingPicker("Start a New Card", detail: "As you type or paste. Cards you already have don't change.",
                              selection: $settingsService.settings.cards.split
                                .loggingClicks("settings_cards_split", screen: screen)) {
                    ForEach(CardSplit.allCases) { split in
                        Text(split.displayName).tag(split)
                    }
                }
                .settingRow(.newCards)
            }

            AdvancedButton(isShown: $showsAdvanced,
                           logName: isCards ? "settings_cards_editor_advanced" : "settings_editor_advanced", screen: screen)
            if showsAdvanced {
                NumberRow(
                    title: "Exact Text Size",
                    showsRange: true,
                    value: fontSize,
                    range: TeleprompterSettings.editorFontSizeRange
                )
            }
        } header: {
            Text(header)
        }
    }
}

// MARK: - Teleprompter

/// How the script scrolls and where it's read from. The margins are only
/// set by dragging, so the footer says how.
private struct TeleprompterReadingSection: View {
    @EnvironmentObject var settingsService: SettingsService

    let header: LocalizedStringKey
    let screen: String

    @AppStorage("settingsShowsAdvancedTeleprompterReading") private var showsAdvanced = false

    var body: some View {
        Section {
            NumberRow(
                title: "Scroll Speed",
                detail: "Lines that scroll past each minute.",
                value: $settingsService.settings.linesPerMinute,
                range: TeleprompterSettings.lpmRange,
                unit: "lines/min"
            )
            .settingRow(.scrollSpeed)

            SizePresetPicker(
                title: "Text Size",
                detail: "Size of the scrolling script.",
                value: $settingsService.settings.fontSize.loggingClicks("settings_text_size", screen: screen),
                presets: TeleprompterSettings.fontSizePresets
            )
            .settingRow(.scriptTextSize)

            PercentSlider(
                title: "Text Visibility",
                detail: "How strongly your script shows on screen.",
                value: $settingsService.settings.textVisibility,
                range: TeleprompterSettings.textVisibilityRange,
                logName: "settings_text_visibility",
                screen: screen
            )
            .settingRow(.textVisibility)

            Picker(selection: $settingsService.settings.textAlignment.loggingClicks("settings_text_alignment", screen: screen)) {
                ForEach(TeleprompterTextAlignment.allCases, id: \.self) { alignment in
                    Text(alignment.displayName).tag(alignment)
                }
            } label: {
                SettingLabel("Text Alignment", detail: "How the lines line up across the screen.")
            }
            .settingRow(.textAlignment)

            Toggle(isOn: $settingsService.settings.showsReadingGuide.loggingClicks("settings_reading_guide", screen: screen)) {
                SettingLabel("Reading Guide Line", detail: "A line to read at. Drag it to move it.", wraps: true)
            }
            .settingRow(.readingGuide)

            MarginsRow(mode: .teleprompter, screen: screen)
                .settingRow(.scriptMargins)

            AdvancedButton(isShown: $showsAdvanced, logName: "settings_reading_advanced", screen: screen)
            if showsAdvanced {
                NumberRow(
                    title: "Exact Text Size",
                    showsRange: true,
                    value: $settingsService.settings.fontSize,
                    range: TeleprompterSettings.fontSizeRange
                )
            }
        } header: {
            Text(header)
        }
    }
}

/// Opens the ruler that sets a reader's margins, over the reader itself. Away
/// from it there's nothing to measure, so it says where to go instead.
private struct MarginsRow: View {
    let mode: ScriptMode
    let screen: String

    @Environment(\.marginsAdjuster) private var adjuster

    var body: some View {
        if let adjuster, adjuster.mode == mode {
            Button {
                AnalyticsEvents.logButtonClick(mode == .cards ? "settings_cards_margins" : "settings_margins", screen: screen)
                adjuster.open()
            } label: {
                HStack {
                    SettingLabel("Margins", detail: detail, wraps: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            SettingLabel("Margins", detail: mode == .cards
                         ? "Open a deck, then its settings, to set how much of the screen cards use."
                         : "Open the teleprompter, then its settings, to set how much of the screen it uses.",
                         wraps: true)
        }
    }

    private var detail: LocalizedStringKey {
        mode == .cards ? "Set how much of the screen cards use." : "Set how much of the screen the script uses."
    }
}

/// Flipping the text, for a teleprompter's glass or a screen the other way up.
private struct MirroringSection: View {
    @EnvironmentObject var settingsService: SettingsService
    let screen: String

    var body: some View {
        Section {
            Toggle(isOn: $settingsService.settings.mirrorsText.loggingClicks("settings_flip_horizontal", screen: screen)) {
                SettingLabel("Flip Horizontally", detail: "Mirrors the text for a teleprompter's glass.", wraps: true)
            }
            .settingRow(.flipHorizontally)

            Toggle(isOn: $settingsService.settings.flipsTextVertically.loggingClicks("settings_flip_vertical", screen: screen)) {
                SettingLabel("Flip Vertically", detail: "Turns the text upside down.", wraps: true)
            }
            .settingRow(.flipVertically)
        } header: {
            Text("Mirroring")
        } footer: {
            Text("The floating window flips too.")
        }
    }
}

/// The script over other apps: its size, shape and which way it turns.
private struct FloatingWindowSection: View {
    @EnvironmentObject var settingsService: SettingsService
    let screen: String

    @AppStorage("settingsShowsAdvancedFloatingWindow") private var showsAdvanced = false

    var body: some View {
        Section {
            SizePresetPicker(
                title: "Text Size",
                detail: "Size of the script over other apps.",
                value: $settingsService.settings.pipFontSize.loggingClicks("settings_floating_text_size", screen: screen),
                presets: TeleprompterSettings.pipFontSizePresets
            )
            .settingRow(.floatingTextSize)

            AspectRatioPicker(selection: $settingsService.settings.overlayAspectRatio.loggingClicks("settings_floating_layout", screen: screen))
                .settingRow(.floatingLayout)

            Picker(selection: $settingsService.settings.pipRotation.loggingClicks("settings_floating_rotation", screen: screen)) {
                ForEach(FloatingWindowRotation.allCases, id: \.self) { rotation in
                    Text(rotation.displayName).tag(rotation)
                }
            } label: {
                SettingLabel("Rotation", detail: "Turns its text for a sideways iPhone.")
            }
            .settingRow(.floatingRotation)

            AdvancedButton(isShown: $showsAdvanced, logName: "settings_floating_advanced", screen: screen)
            if showsAdvanced {
                NumberRow(
                    title: "Exact Text Size",
                    showsRange: true,
                    value: $settingsService.settings.pipFontSize,
                    range: TeleprompterSettings.pipFontSizeRange
                )
            }
        } header: {
            Text("Floating Window")
        }
    }
}

// MARK: - Cards

/// How big each card is, and the Lock Screen, which cuts long cards short.
/// Turning it on asks first, since anyone who can see the phone can read the
/// card there. Then the exact size, when asked for.
private struct CardsReadingSection: View {
    @EnvironmentObject var settingsService: SettingsService

    let header: LocalizedStringKey
    let screen: String

    @AppStorage("settingsShowsAdvancedCardsReading") private var showsAdvanced = false
    @State private var confirmingLockScreen = false

    var body: some View {
        Section {
            SizePresetPicker(
                title: "Text Size",
                detail: "Size of each card.",
                value: $settingsService.settings.cards.fontSize.loggingClicks("settings_cards_text_size", screen: screen),
                presets: TeleprompterSettings.fontSizePresets
            )
            .settingRow(.cardTextSize)

            MarginsRow(mode: .cards, screen: screen)
                .settingRow(.cardMargins)

            Toggle(isOn: Binding(
                get: { settingsService.settings.cards.showOnLockScreen },
                set: { isOn in
                    if isOn {
                        confirmingLockScreen = true
                    } else {
                        AnalyticsEvents.logButtonClick("cards_lock_screen_off", screen: screen)
                        settingsService.settings.cards.showOnLockScreen = false
                    }
                }
            )) {
                SettingLabel("Show on Lock Screen", detail: "Shows the current card while your iPhone is locked.", wraps: true)
            }
            .alert("Show Cards on Lock Screen?", isPresented: $confirmingLockScreen) {
                Button("Cancel", role: .cancel) {
                    AnalyticsEvents.logButtonClick("cards_lock_screen_cancel", screen: screen)
                }
                Button("Show on Lock Screen") {
                    AnalyticsEvents.logButtonClick("cards_lock_screen_on", screen: screen)
                    settingsService.settings.cards.showOnLockScreen = true
                }
            } message: {
                Text("While you read a deck, its title and the current card are shown on the Lock Screen, where anyone who can see your iPhone can read them, even while it's locked.")
            }
            .settingRow(.lockScreen)

            AdvancedButton(isShown: $showsAdvanced, logName: "settings_cards_reading_advanced", screen: screen)
            if showsAdvanced {
                NumberRow(
                    title: "Exact Text Size",
                    showsRange: true,
                    value: $settingsService.settings.cards.fontSize,
                    range: TeleprompterSettings.fontSizeRange
                )
            }
        } header: {
            Text(header)
        } footer: {
            Text("Cards over \(CueCards.characterLimit(onLockScreen: true)) characters are cut short on the Lock Screen.")
        }
    }
}

// MARK: - Audio

/// How the microphone button records: the quality, and which microphone,
/// as Voice Memos and the Camera app let you choose.
private struct AudioSection: View {
    let screen: String

    /// A microphone iOS can record from now.
    private struct Microphone: Hashable, Sendable {
        let id: String
        let name: String
    }

    @State private var settings = AudioSettings.saved
    @State private var microphones: [Microphone] = []

    var body: some View {
        Section {
            SettingPicker("Quality", detail: qualityDetail, selection: $settings.quality) {
                ForEach(AudioSettings.Quality.allCases, id: \.self) { quality in
                    Text(title(of: quality)).tag(quality)
                }
            }
            .settingRow(.audioQuality)

            SettingPicker("Microphone", detail: "Automatic uses the one connected last.",
                          selection: $settings.microphoneID) {
                Text("Automatic").tag(String?.none)
                ForEach(microphones, id: \.self) { microphone in
                    Text(verbatim: microphone.name).tag(String?.some(microphone.id))
                }
                // A microphone chosen before and not connected now stays
                // chosen, for when it's back.
                if let id = settings.microphoneID, !microphones.contains(where: { $0.id == id }) {
                    Text("Not Connected").tag(String?.some(id))
                }
            }
            .settingRow(.microphone)
        } header: {
            Text("Audio")
        } footer: {
            Text("Audio takes are saved in the Files app, in On My iPhone › CueCard.")
        }
        .onChange(of: settings) { old, new in
            AnalyticsEvents.logButtonClick(old.quality != new.quality ? "settings_audio_quality" : "settings_audio_microphone",
                                           screen: screen)
            new.save()
        }
        .task { await loadMicrophones() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
            Task { await loadMicrophones() }
        }
    }

    private var qualityDetail: LocalizedStringKey {
        switch settings.quality {
        case .standard: "AAC in mono. Small files, fine for voice notes."
        case .high: "AAC at its best, in stereo from a mic that has it."
        case .lossless: "Apple Lossless. Every detail, in much bigger files."
        }
    }

    private func title(of quality: AudioSettings.Quality) -> LocalizedStringKey {
        switch quality {
        case .standard: "Standard"
        case .high: "High"
        case .lossless: "Lossless"
        }
    }

    /// The microphones connected now: the iPhone's, and any wired, USB or
    /// Bluetooth ones. iOS only lists them for a session that records, and
    /// its calls can hang the main thread.
    private func loadMicrophones() async {
        let found = await Task.detached(priority: .userInitiated) { () -> [Microphone] in
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord && session.category != .record {
                try? session.setCategory(.playAndRecord, mode: .default,
                                         options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothHFP])
            }
            return (session.availableInputs ?? []).map { Microphone(id: $0.uid, name: $0.portName) }
        }.value
        if found != microphones { microphones = found }
    }
}

// MARK: - Camera

/// The camera's settings: what it's recording now, while it's on, whether
/// the teleprompter plays and pauses with it, how strongly the picture shows
/// behind the words, then how it records, as in the Camera app's video
/// settings. A change shows in the picture at once. With the camera on, it
/// offers what that camera has; with it off, what either of this iPhone's
/// cameras has. Each records the nearest it can, and the reader's own
/// choices are kept, for when another one makes them possible again.
private struct CameraSection: View {
    let recorder: CameraRecorder?
    let showsSync: Bool
    let screen: String

    var body: some View {
        if let recorder {
            LiveCameraSection(recorder: recorder, showsSync: showsSync, screen: screen)
        } else {
            CameraRows(position: nil, recording: nil, showsSync: showsSync, screen: screen)
        }
    }
}

/// Follows the camera on screen as it's flipped or starts recording.
private struct LiveCameraSection: View {
    @ObservedObject var recorder: CameraRecorder
    let showsSync: Bool
    let screen: String

    var body: some View {
        CameraRows(position: recorder.device?.position,
                   recording: recorder.isReady ? recorder.activeSettings : nil,
                   showsSync: showsSync, screen: screen)
    }
}

private struct CameraRows: View {
    @EnvironmentObject var settingsService: SettingsService
    let position: AVCaptureDevice.Position?
    /// What the camera on screen records now; none with the camera off.
    let recording: CameraSettings?
    let showsSync: Bool
    let screen: String

    @State private var preferred = CameraSettings.saved
    /// The same for every camera and app session, and in Control Center.
    @State private var centerStage = CameraCapture.isCenterStageOn

    /// The rows shown for what a camera records with now, in order: what it
    /// can't do is left out.
    static func items(for preferred: CameraSettings, position: AVCaptureDevice.Position?, showsSync: Bool) -> [SettingsItem] {
        items(for: CameraCapture.offered(for: preferred, position: position), position: position, showsSync: showsSync)
    }

    private static func items(for offered: (settings: CameraSettings, options: CameraOptions),
                              position: AVCaptureDevice.Position?, showsSync: Bool) -> [SettingsItem] {
        let settings = offered.settings
        let options = offered.options
        var items: [SettingsItem] = showsSync ? [.cameraSync, .cameraVisibility] : [.cameraVisibility]
        if options.cinematic { items.append(.cinematicMode) }
        // Cinematic Mode can't run with it.
        if !settings.cinematic, CameraCapture.hasCenterStage(position: position) { items.append(.centerStage) }
        if settings.cinematic, !options.apertures.isEmpty { items.append(.depth) }
        if options.savesDepth { items.append(.saveDepth) }
        items += [.resolution, .frameRate]
        if options.autoFrameRate { items.append(.autoFrameRate) }
        if options.dynamicRanges.count > 1 { items.append(.dynamicRange) }
        if options.codecs.count > 1 { items.append(.codec) }
        if options.stabilizations.count > 1 { items.append(.stabilization) }
        if options.isFrontCamera { items.append(.mirrorFrontCamera) }
        return items
    }

    var body: some View {
        let offered = CameraCapture.offered(for: preferred, position: position)
        let settings = offered.settings
        let options = offered.options
        let shown = Set(Self.items(for: offered, position: position, showsSync: showsSync))
        Section {
            if let recording {
                let resolution = recording.resolution == .uhd4K ? "4K" : "\(recording.resolution.rawValue)p"
                let range = recording.dynamicRange.rawValue.uppercased()
                let frameRate = String(localized: "\(recording.frameRate) fps")
                let cinematic = recording.cinematic ? " · " + String(localized: "Cinematic Mode") : ""
                Text(verbatim: "\(resolution) · \(frameRate) · \(range)" + cinematic)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .frame(maxWidth: .infinity)
            }

            if shown.contains(.cameraSync) {
                Toggle(isOn: $settingsService.settings.syncsCamera.loggingClicks("settings_sync_camera", screen: screen)) {
                    SettingLabel("Sync with Teleprompter", detail: "Recording and scrolling start and pause together.", wraps: true)
                }
                .settingRow(.cameraSync)
            }
            PercentSlider(
                title: "Camera Visibility",
                detail: "How much the camera shows behind your script.",
                value: $settingsService.settings.cameraVisibility,
                range: 0...1,
                logName: "settings_camera_visibility",
                screen: screen
            )
            .settingRow(.cameraVisibility)

            if shown.contains(.cinematicMode) {
                Toggle(isOn: setting(\.cinematic, "cinematic", shown: settings)) {
                    SettingLabel("Cinematic Mode", detail: "Keeps the subject in focus and blurs the background.", wraps: true)
                }
                .settingRow(.cinematicMode)
            }
            if shown.contains(.centerStage) {
                Toggle(isOn: centerStageSetting(savesDepth: settings.savesDepth && options.savesDepth)
                    .loggingClicks("camera_center_stage", screen: screen)) {
                    SettingLabel("Center Stage", detail: "Pans and zooms to keep you in the picture as you move.", wraps: true)
                }
                .settingRow(.centerStage)
            }
            if shown.contains(.depth) {
                SettingPicker("Depth", detail: "How much the background blurs.",
                              selection: setting(\.cinematicAperture, "cinematic_aperture", shown: settings)) {
                    Text("Automatic").tag(Float?.none)
                    ForEach(options.apertures, id: \.self) { aperture in
                        Text(verbatim: "f/" + aperture.formatted(.number.precision(.fractionLength(0...1))))
                            .tag(Optional(aperture))
                    }
                }
                .settingRow(.depth)
            }
            if shown.contains(.saveDepth) {
                Toggle(isOn: setting(\.savesDepth, "save_depth", shown: settings)) {
                    SettingLabel("Save Depth", detail: "Lets you blur the background later, when you edit the video.", wraps: true)
                }
                .settingRow(.saveDepth)
            }
            SettingPicker("Resolution", detail: "Higher is sharper and takes more space.",
                          selection: setting(\.resolution, "resolution", shown: settings)) {
                ForEach(options.resolutions, id: \.self) { Text(verbatim: $0.label).tag($0) }
            }
            .settingRow(.resolution)
            SettingPicker("Frame Rate", detail: "Higher is smoother. 24 fps looks like film.",
                          selection: setting(\.frameRate, "frame_rate", shown: settings)) {
                ForEach(options.frameRates, id: \.self) { Text("\($0) fps").tag($0) }
            }
            .settingRow(.frameRate)
            if shown.contains(.autoFrameRate) {
                Toggle(isOn: setting(\.autoFrameRate, "auto_frame_rate", shown: settings)) {
                    SettingLabel("Auto FPS", detail: "Can lower the frame rate to 24 fps for brighter video in low light.", wraps: true)
                }
                .settingRow(.autoFrameRate)
            }

            if shown.contains(.dynamicRange) {
                SettingPicker("Dynamic Range", detail: "HDR preserves bright highlights. Log looks flat until color graded.",
                              selection: setting(\.dynamicRange, "dynamic_range", shown: settings)) {
                    ForEach(options.dynamicRanges, id: \.self) { Text(verbatim: $0.label).tag($0) }
                }
                .settingRow(.dynamicRange)
            }
            if shown.contains(.codec) {
                SettingPicker("Codec", detail: "HEVC is smallest. H.264 plays almost anywhere. ProRes is for editing.",
                              selection: setting(\.codec, "codec", shown: settings)) {
                    ForEach(options.codecs, id: \.self) { Text(verbatim: $0.label).tag($0) }
                }
                .settingRow(.codec)
            }
            if shown.contains(.stabilization) {
                SettingPicker("Stabilization", detail: "Steadies a shaky picture.",
                              selection: setting(\.stabilization, "stabilization", shown: settings)) {
                    ForEach(options.stabilizations, id: \.self) { Text($0.label).tag($0) }
                }
                .settingRow(.stabilization)
            }
            if shown.contains(.mirrorFrontCamera) {
                Toggle(isOn: setting(\.mirrorsFrontCamera, "mirror_front_camera", shown: settings)) {
                    SettingLabel("Mirror Front Camera", detail: "Saves the video flipped, as you see it in the preview.", wraps: true)
                }
                .settingRow(.mirrorFrontCamera)
            }
        } header: {
            Text("Camera")
        }
        .onAppear { CameraCapture.watchCenterStage() }
        // Turned on or off in Control Center, or off by the camera for depth.
        .onReceive(NotificationCenter.default.publisher(for: CameraCapture.centerStageDidChange).receive(on: DispatchQueue.main)) { _ in
            centerStage = CameraCapture.isCenterStageOn
        }
    }

    /// Center Stage and Save Depth can't be on together either: turning one
    /// on turns the other off.
    private func centerStageSetting(savesDepth: Bool) -> Binding<Bool> {
        Binding {
            centerStage && !savesDepth
        } set: { enabled in
            centerStage = enabled
            if enabled, preferred.savesDepth {
                preferred.savesDepth = false
                preferred.save()
            }
            CameraCapture.setCenterStageEnabled(enabled)
        }
    }

    /// Shows what the cameras will record with, and saves a change to the
    /// reader's own choices, which the camera takes up at once.
    private func setting<Value: Equatable>(_ keyPath: WritableKeyPath<CameraSettings, Value>,
                                           _ name: String, shown: CameraSettings) -> Binding<Value> {
        Binding {
            shown[keyPath: keyPath]
        } set: { value in
            guard value != shown[keyPath: keyPath] else { return }
            AnalyticsEvents.logButtonClick("camera_setting", screen: screen,
                                           parameters: ["setting": name, "value": "\(value)"])
            let usedDepth = preferred.cinematic || preferred.savesDepth
            preferred[keyPath: keyPath] = value
            preferred.save()
            if !usedDepth, preferred.cinematic || preferred.savesDepth { CameraCapture.yieldCenterStage() }
        }
    }
}

// MARK: - On Every Page

/// Apple Watch first, then help, share and review, with no header. How big the
/// watch app draws cards, once it's installed, or a way to install it on a
/// paired watch without it.
///
/// Each row is a plain button whose action does the work. A Link or ShareLink
/// with a tap gesture laid over it for analytics competes with the row for the
/// tap, which is what used to take several tries to get through.
private struct WatchAndAboutSection: View {
    @EnvironmentObject var settingsService: SettingsService
    @ObservedObject private var watch = WatchSessionService.shared
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.openURL) private var openURL

    let screen: String
    let onHelp: () -> Void

    /// The Watch app on the iPhone, open on its App Store.
    private static let watchAppURL = URL(string: "itms-watchs://")!

    var body: some View {
        Section {
            if watch.isWatchAppInstalled {
                Picker(selection: $settingsService.settings.watch.cardTextSize.loggingClicks("settings_watch_text_size", screen: screen)) {
                    ForEach(WatchCardTextSize.allCases, id: \.self) { size in
                        Text(size.displayName).tag(size)
                    }
                } label: {
                    SettingLabel("Card Text Size", detail: "Size of cards on your Apple Watch.")
                }
                .settingRow(.watchTextSize)
            } else if watch.isPaired {
                Button {
                    AnalyticsEvents.logButtonClick("watch_install", screen: screen)
                    openURL(Self.watchAppURL)
                } label: {
                    row("Install on Apple Watch", systemImage: "applewatch",
                        detail: "Opens the Watch app. Scroll to Available Apps, then tap Install next to CueCard.")
                }
                .settingRow(.watchInstall)
            }

            Button {
                AnalyticsEvents.logButtonClick("open_help", screen: screen)
                onHelp()
            } label: {
                row("Help", systemImage: "book",
                    detail: "Look up how to do something, report a bug or request a feature.")
            }
            .settingRow(.help)

            Button {
                AnalyticsEvents.logButtonClick("share_app", screen: screen)
                presentShareSheet(items: [AppLinks.shareMessage])
            } label: {
                row("Share CueCard", systemImage: "square.and.arrow.up")
            }

            Button {
                AnalyticsEvents.logButtonClick("rate_app", screen: screen)
                openURL(ReviewPromptService.writeReviewURL)
            } label: {
                row("Review on App Store", systemImage: "arrow.up.right")
            }
        }
    }

    private func row(_ title: LocalizedStringKey, systemImage: String,
                     detail: LocalizedStringKey? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                if let detail {
                    Text(detail)
                        .font(.footnote)
                        // Not the button's tint, like the other rows' descriptions.
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        }
        .contentShape(Rectangle())
    }

    /// Present the system share sheet over whatever is on screen, which here is
    /// the Settings sheet itself.
    private func presentShareSheet(items: [Any]) {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController { top = presented }

        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(
            x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0
        )
        top.present(controller, animated: true)
    }
}

private extension CameraSettings.Resolution {
    var label: String {
        switch self {
        case .hd720: "720p"
        case .hd1080: "1080p"
        case .uhd4K: "4K"
        }
    }
}

private extension CameraSettings.DynamicRange {
    var label: String {
        switch self {
        case .sdr: "SDR"
        case .hdr: "HDR"
        case .appleLog: "Apple Log"
        case .appleLog2: "Apple Log 2"
        }
    }
}

private extension CameraSettings.Codec {
    var label: String {
        switch self {
        case .hevc: "HEVC"
        case .h264: "H.264"
        case .proRes: "ProRes"
        }
    }
}

private extension CameraSettings.Stabilization {
    var label: LocalizedStringKey {
        switch self {
        case .off: "Off"
        case .standard: "Standard"
        case .cinematic: "Cinematic"
        case .extended: "Extended"
        case .enhanced: "Enhanced"
        case .automatic: "Automatic"
        }
    }
}

/// A setting's name, with one short line below it on what it does, or as
/// many lines as it takes when it wraps.
private struct SettingLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var wraps = false

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey, wraps: Bool = false) {
        self.title = title
        self.detail = detail
        self.wraps = wraps
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(wraps ? nil : 1)
                .fixedSize(horizontal: false, vertical: wraps)
        }
    }
}

/// A share set by dragging, with its percentage beside the title. Logged once
/// the slider is let go of.
private struct PercentSlider: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Binding var value: Double
    let range: ClosedRange<Double>
    let logName: String
    let screen: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SettingLabel(title, detail: detail, wraps: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(value, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            // Rounded here, as a slider with steps draws a tick for each.
            Slider(value: Binding(
                get: { value },
                set: { value = ($0 * 100).rounded() / 100 }
            ), in: range) {
                Text(title)
            } onEditingChanged: { editing in
                guard !editing else { return }
                AnalyticsEvents.logButtonClick(logName, screen: screen,
                                               parameters: ["value": "\(Int((value * 100).rounded()))"])
            }
        }
    }
}

/// A menu of choices whose value always stays beside its name, however
/// narrow the phone: the description wraps under the name instead. A plain
/// Picker in a Form moves its value to a row of its own once the name and
/// description don't fit beside it.
private struct SettingPicker<Value: Hashable, Options: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @Binding var selection: Value
    let options: Options

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey,
         selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.title = title
        self.detail = detail
        self._selection = selection
        self.options = options()
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingLabel(title, detail: detail, wraps: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker(selection: $selection) {
                options
            } label: {
                Text(title)
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(.secondary)
            .fixedSize()
        }
    }
}

/// The cue color, from a menu of the app's colors, each with a dot of it:
/// a row as tall as the others.
private struct CueColorPicker: View {
    @Environment(\.colorScheme) private var colorScheme
    let detail: LocalizedStringKey
    @Binding var selection: CueColor

    var body: some View {
        Picker(selection: $selection) {
            ForEach(CueColor.allCases) { option in
                Label {
                    Text(option.displayName)
                } icon: {
                    Image(uiImage: Self.dot(option.uiColor(isDarkMode: colorScheme == .dark)))
                }
                .tag(option)
            }
        } label: {
            SettingLabel("Cue Color", detail: detail)
        }
    }

    /// Drawn as an image in its own color: menus draw symbols in the text
    /// color. The dot sits in the middle of a wider image, so the chosen
    /// color, which the row shows with no space of its own, stands clear of
    /// its name.
    private static func dot(_ color: UIColor) -> UIImage {
        let diameter: CGFloat = 14
        let gap: CGFloat = 6
        let size = CGSize(width: diameter + 2 * gap, height: diameter)
        return UIGraphicsImageRenderer(size: size).image { _ in
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: gap, y: 0, width: diameter, height: diameter)).fill()
        }
        .withRenderingMode(.alwaysOriginal)
    }
}

/// A row of the app's colors to pick one from.
struct ColorSwatchRow: View {
    @Environment(\.colorScheme) var colorScheme

    let title: LocalizedStringKey
    @Binding var selection: CueColor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)

            HStack(spacing: 14) {
                ForEach(CueColor.allCases) { option in
                    Button {
                        selection = option
                    } label: {
                        Circle()
                            .fill(option.color(for: colorScheme))
                            .frame(width: 28, height: 28)
                            .overlay {
                                if option == selection {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(AppColors.background(for: colorScheme))
                                }
                            }
                            .overlay(
                                Circle()
                                    .stroke(AppColors.textPrimary(for: colorScheme),
                                            lineWidth: option == selection ? 2 : 0)
                                    .padding(-4)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("\(Text(title)): \(option.displayName)"))
                    .accessibilityAddTraits(option == selection ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}

// MARK: - Number Controls

/// A text size picked from a menu of presets, the same kind of row as Theme.
/// A size typed as an exact size that matches no preset shows as its own entry, so
/// the row never reads blank.
struct SizePresetPicker: View {
    let title: LocalizedStringKey
    /// A line below the title on what it sizes.
    var detail: LocalizedStringKey? = nil
    @Binding var value: Int
    let presets: [SettingPreset]

    var body: some View {
        Picker(selection: $value) {
            ForEach(presets, id: \.value) { preset in
                Text(preset.label).tag(preset.value)
            }
            if !presets.contains(where: { $0.value == value }) {
                Text("Custom (\(value))").tag(value)
            }
        } label: {
            if let detail {
                SettingLabel(title, detail: detail)
            } else {
                Text(title)
            }
        }
    }
}

/// The floating window's layout, picked from a menu like Theme.
struct AspectRatioPicker: View {
    @Binding var selection: OverlayAspectRatio

    var body: some View {
        Picker(selection: $selection) {
            ForEach(OverlayAspectRatio.allCases, id: \.self) { ratio in
                Text(ratio.displayName).tag(ratio)
            }
        } label: {
            SettingLabel("Layout", detail: "Shape of the window.")
        }
    }
}

/// Shows or hides a group's advanced settings below it. Logged as
/// `<logName>_show` or `<logName>_hide`.
private struct AdvancedButton: View {
    @Binding var isShown: Bool
    let logName: String
    let screen: String

    var body: some View {
        Button(isShown ? LocalizedStringKey("Hide Advanced") : LocalizedStringKey("Show Advanced")) {
            AnalyticsEvents.logButtonClick(isShown ? "\(logName)_hide" : "\(logName)_show", screen: screen)
            withAnimation { isShown.toggle() }
        }
    }
}

/// A title with its typed number field at the trailing edge.
struct NumberRow: View {
    let title: LocalizedStringKey
    /// A line below the title on what it does.
    var detail: LocalizedStringKey? = nil
    /// Shows the lowest and highest it takes, on a line below the title.
    var showsRange = false
    @Binding var value: Int
    let range: ClosedRange<Int>
    /// Left out for text sizes, which read as bare numbers.
    var unit: LocalizedStringKey? = nil

    var body: some View {
        HStack {
            if let detail {
                SettingLabel(title, detail: detail)
            } else if showsRange {
                SettingLabel(title, detail: "\(range.lowerBound) to \(range.upperBound)")
            } else {
                Text(title)
            }
            Spacer()
            SettingNumberField(value: $value, range: range, unit: unit)
        }
    }
}

/// A typed number with its unit, in a filled box. The box is what says the
/// figure can be changed, and the unit sits inside it so what is being typed
/// is never read bare.
///
/// A figure within range takes effect as it's typed, so a size can be watched
/// changing. Leaving the field holds whatever is there to the range, and
/// anything that isn't a number leaves the setting alone.
struct SettingNumberField: View {
    @Environment(\.colorScheme) var colorScheme

    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit: LocalizedStringKey? = nil

    @State private var text = ""
    @FocusState private var isFocused: Bool

    /// Not the number pad on an iPad: with the keyboard floating, iPadOS can
    /// crash putting it away when a tap lands outside the field in a sheet.
    private static let keyboard: UIKeyboardType =
        UIDevice.current.userInterfaceIdiom == .pad ? .numbersAndPunctuation : .numberPad

    var body: some View {
        HStack(spacing: 5) {
            TextField("", text: $text)
                .keyboardType(Self.keyboard)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($isFocused)
                .frame(width: 34, alignment: .trailing)
            if let unit {
                Text(unit)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(AppColors.textSecondary(for: colorScheme).opacity(0.12))
        )
        // The unit is part of the target: tapping anywhere in the box
        // starts editing, not only the digits themselves.
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        // The box is drawn past the text, but takes only the text's height,
        // so its row is as tall as the others.
        .padding(.vertical, -5)
        .onTapGesture { isFocused = true }
        .onAppear { text = String(value) }
        .onChange(of: value) { _, newValue in
            if !isFocused || Int(text) != newValue { text = String(newValue) }
        }
        .onChange(of: text) { _, typed in
            guard isFocused, let number = Int(typed.filter(\.isNumber)), range.contains(number) else { return }
            if number != value { value = number }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused { commit() }
        }
    }

    private func commit() {
        if let typed = Int(text.filter(\.isNumber)) {
            value = TeleprompterSettings.clamp(typed, to: range)
        }
        text = String(value)
    }
}

extension View {
    /// A Done button above the number pad, which has no return key of its own.
    /// Put on a screen once: every field on it shares the one button.
    func numberPadDoneButton() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    AnalyticsEvents.logButtonClick("number_pad_done", screen: "settings")
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}


#Preview {
    SettingsView(page: .library)
        .environmentObject(SettingsService.shared)
        .environmentObject(RemoteNotificationService.shared)
}
