import AVFoundation
import FirebaseAnalytics
import Speech
import SwiftUI

// What the teleprompter and the cards share: the panel at the bottom, the way
// it moves, the switch between video and audio, and Text and Display.

// MARK: - Panel

extension View {
    /// The surface of the panel at the bottom of a reader: glass, or the
    /// camera's quiet surface over it.
    /// A tap between its controls stays with it, rather than reaching the
    /// script behind.
    func readerPanel(camera: Bool, onTap: @escaping () -> Void = {}) -> some View {
        padding(14)
            .background {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onTap)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: 480)
            .readerControlSurface(in: RoundedRectangle(cornerRadius: 28, style: .continuous), camera: camera)
    }
}

/// What moves a reader on: its own pace, or the reader's voice.
struct PacePicker: View {
    let steady: LocalizedStringKey
    @Binding var followsVoice: Bool
    /// Where it is, for what a tap is logged as.
    let screen: String

    var body: some View {
        Picker("Moves With", selection: Binding(get: { followsVoice }, set: { follows in
            guard follows != followsVoice else { return }
            AnalyticsEvents.logButtonClick(follows ? "\(screen)_follow_voice_on" : "\(screen)_follow_voice_off", screen: screen)
            withAnimation(controlsFade) { followsVoice = follows }
        })) {
            Text(steady).tag(false)
            Label("My Voice", systemImage: "mic").tag(true)
        }
        .pickerStyle(.segmented)
    }
}

/// How fast the script scrolls, from slow to fast.
struct SpeedSlider: View {
    let screen: String
    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme

    /// Where most reading is. A faster speed can be typed in Settings, and the
    /// slider then reaches that far.
    private static let usualRange = 5...100

    var body: some View {
        let speed = settingsService.settings.linesPerMinute
        let lowest = Double(min(Self.usualRange.lowerBound, speed))
        let highest = Double(max(Self.usualRange.upperBound, speed))
        HStack(spacing: 12) {
            Slider(value: Binding(
                get: { Double(speed) },
                set: { settingsService.settings.linesPerMinute = Int($0.rounded()) }
            ), in: lowest...highest) {
                Text("Scroll Speed")
            } minimumValueLabel: {
                Image(systemName: "tortoise")
            } maximumValueLabel: {
                Image(systemName: "hare")
            } onEditingChanged: { editing in
                guard !editing else { return }
                AnalyticsEvents.logButtonClick("reader_speed", screen: screen,
                                               parameters: ["value": "\(settingsService.settings.linesPerMinute)"])
            }
            .imageScale(.small)
            .accessibilityValue(Text("\(speed) lines/min"))
            VStack(alignment: .trailing, spacing: 0) {
                Text(verbatim: "\(speed)")
                    .font(.theme(.headline).monospacedDigit())
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Text("lines/min")
                    .font(.theme(.caption2))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
            .fixedSize()
            .frame(minWidth: 48, alignment: .trailing)
            .accessibilityHidden(true)
        }
        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
    }
}

/// Whether the voice is being listened to, and what to do where it can't be.
struct VoiceStatusRow: View {
    @ObservedObject var voice: VoiceFollower
    let screen: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openURL) private var openURL

    /// The microphone or speech was turned off for CueCard, which only the
    /// Settings app can undo.
    private var isDenied: Bool {
        AVAudioApplication.shared.recordPermission == .denied
            || [.denied, .restricted].contains(SFSpeechRecognizer.authorizationStatus())
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 18, weight: .semibold))
                .symbolEffect(.variableColor.iterative, isActive: voice.isListening)
                .foregroundStyle(AppColors.accent(for: colorScheme))
                .frame(width: 40, height: 40)
                .background(AppColors.accent(for: colorScheme).opacity(0.14), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.theme(.subheadline).weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                detail
                    .font(.theme(.caption))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
                if case .unavailable = voice.status, isDenied {
                    Button("Open iPhone Settings") {
                        AnalyticsEvents.logButtonClick("voice_open_settings", screen: screen)
                        openURL(URL(string: UIApplication.openSettingsURLString)!)
                    }
                    .font(.theme(.caption).weight(.semibold))
                    .foregroundStyle(AppColors.accent(for: colorScheme))
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }

    private var systemImage: String {
        switch voice.status {
        case .idle: "mic"
        case .downloading: "arrow.down.circle"
        case .listening: "waveform"
        case .unavailable: "mic.slash"
        }
    }

    private var title: Text {
        switch voice.status {
        case .idle: Text("Ready to Listen")
        case .downloading(let language): Text("Downloading \(language)…")
        case .listening: Text("Listening")
        case .unavailable(let reason): Text(verbatim: reason)
        }
    }

    private var detail: Text {
        switch voice.status {
        case .idle: Text("Tap Play, then start reading.")
        case .downloading: Text("It starts listening once that's done.")
        case .listening: Text("Stop talking and it waits for you. Nothing you say leaves this iPhone.")
        case .unavailable: Text("You can still read without it.")
        }
    }
}

/// The one thing left to tap while a voice leads the read.
struct ListeningPill: View {
    let camera: Bool
    let onPause: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .symbolEffect(.variableColor.iterative)
                .foregroundStyle(AppColors.accent(for: colorScheme))
                .accessibilityHidden(true)
            Text("Listening")
                .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            Button(action: onPause) {
                Image(systemName: "pause.fill")
                    .foregroundStyle(AppColors.onAccent(for: colorScheme))
                    .frame(width: 44, height: 44)
                    .background(AppColors.accent(for: colorScheme), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Pause")
        }
        .font(.theme(.subheadline).weight(.semibold))
        .padding(.leading, 18)
        .padding([.vertical, .trailing], 5)
        .readerControlSurface(in: Capsule(), camera: camera)
    }
}

/// Records with the camera, or sound alone.
struct RecordingKindPicker: View {
    @Binding var isVideo: Bool
    let screen: String

    var body: some View {
        Picker("Record", selection: Binding(get: { isVideo }, set: { video in
            guard video != isVideo else { return }
            AnalyticsEvents.logButtonClick(video ? "record_video" : "record_audio", screen: screen)
            isVideo = video
        })) {
            Text("Video").tag(true)
            Text("Audio").tag(false)
        }
        .pickerStyle(.segmented)
        .frame(width: 180)
    }
}

// MARK: - Countdown

/// The seconds before a script starts, over the whole of it.
struct CountdownOverlay: View {
    let seconds: Int
    /// Over the camera the picture stays clear, and the recorder's own
    /// buttons are the way to stop.
    let camera: Bool
    let onCancel: () -> Void
    let onStart: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if !camera {
                AppColors.background(for: colorScheme)
                    .opacity(0.92)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                Text(verbatim: "\(seconds)")
                    .font(.system(size: camera ? 120 : 200, weight: .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.easeInOut(duration: 0.2), value: seconds)
                    .foregroundStyle(CurrentTheme.shared.palette(for: colorScheme).timer.color)
                    .accessibilityLabel("Starting in \(seconds)")
                Text("Look up. Breathe out.")
                    .font(.theme(.title3).weight(.semibold))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
            }
            .shadow(color: .black.opacity(camera ? 0.5 : 0), radius: 8)
            .allowsHitTesting(false)

            if !camera {
                HStack(spacing: 12) {
                    Button("Cancel", action: onCancel)
                        .buttonStyle(.bordered)
                    Button(action: onStart) {
                        Text("Start Now")
                            .foregroundStyle(AppColors.onAccent(for: colorScheme))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .font(.theme(.headline))
                .tint(AppColors.accent(for: colorScheme))
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 32)
            }
        }
    }
}

// MARK: - Text and Display

/// How the words look, opened over a reader, so a change shows as it's made.
struct DisplaySheet: View {
    let mode: ScriptMode
    /// The camera is on behind the words.
    let camera: Bool
    /// The app's appearance before the camera turned the reader dark.
    let appColorScheme: ColorScheme

    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.marginsAdjuster) private var marginsAdjuster

    private var isCards: Bool { mode == .cards }
    private var screen: String { isCards ? "cards_settings" : "teleprompter_settings" }

    var body: some View {
        let settings = $settingsService.settings
        let preferred = settingsService.settings.themePreference.colorScheme ?? appColorScheme
        NavigationStack {
            ThemedList {
                Section {
                    TextSizeSlider(value: isCards ? settings.cards.fontSize : settings.fontSize,
                                   range: TeleprompterSettings.fontSizeRange,
                                   logName: isCards ? "settings_cards_text_size" : "settings_text_size", screen: screen)
                    if !isCards {
                        AlignmentPicker(screen: screen)
                    }
                    if camera, !isCards {
                        PercentSlider(title: "Text Visibility",
                                      detail: "How strongly your script shows on screen.",
                                      value: settings.textVisibility,
                                      range: TeleprompterSettings.textVisibilityRange,
                                      logName: "settings_text_visibility", screen: screen)
                    }
                }

                Section {
                    if !isCards {
                        Toggle(isOn: settings.showsReadingGuide.loggingClicks("settings_reading_guide", screen: screen)) {
                            SettingLabel("Reading Line", detail: "Drag the arrow to move it.", wraps: true)
                        }
                    }
                    if let marginsAdjuster {
                        Button {
                            AnalyticsEvents.logButtonClick(isCards ? "settings_cards_margins" : "settings_margins", screen: screen)
                            marginsAdjuster.open()
                        } label: {
                            HStack {
                                SettingLabel(isCards ? "Card Area" : "Script Area",
                                             detail: "How much of the screen it fills.", wraps: true)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !isCards {
                        NavigationLink {
                            ThemedList { MirroringSection(screen: screen) }
                                .themedNavigationTitle("Mirror")
                                .environmentObject(settingsService)
                        } label: {
                            LabeledContent {
                                Text(isMirrored ? "On" : "Off")
                            } label: {
                                SettingLabel("Mirror", detail: "For teleprompter glass.")
                            }
                        }
                    }
                    ThemeRow(screen: screen)
                }
            }
            .listSectionSpacing(.compact)
            .themedNavigationTitle("Text and Display")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("display_done", screen: screen)
                        dismiss()
                    }
                }
            }
        }
        .themedSheet()
        .presentationDetents([.medium, .large])
        .environment(\.colorScheme, preferred)
        .preferredColorScheme(preferred)
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: screen,
                AnalyticsParameterScreenClass: "DisplaySheet"
            ])
        }
    }

    private var isMirrored: Bool {
        settingsService.settings.mirrorsText || settingsService.settings.flipsTextVertically
    }
}

/// How the lines line up across the screen.
struct AlignmentPicker: View {
    let screen: String
    @EnvironmentObject private var settingsService: SettingsService

    var body: some View {
        Picker("Text Alignment", selection: $settingsService.settings.textAlignment
            .loggingClicks("settings_text_alignment", screen: screen)) {
            ForEach(TeleprompterTextAlignment.allCases, id: \.self) { alignment in
                Text(alignment.displayName).tag(alignment)
            }
        }
        .pickerStyle(.segmented)
    }
}
