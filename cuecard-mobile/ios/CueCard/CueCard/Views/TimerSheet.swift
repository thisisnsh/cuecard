import SwiftUI
import FirebaseAnalytics

/// The timer for the mode being written in: how long it runs, when it warns
/// and the countdown before it. The colors it turns are the theme's.
struct TimerSheet: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.dismiss) var dismiss

    private static let screen = "timer"

    private var settings: TeleprompterSettings { settingsService.settings }
    private var duration: Int { settings.activeTimerMinutes * 60 + settings.activeTimerSeconds }
    private var style: Binding<TimerStyle> { $settingsService.settings.activeTimerStyle }
    /// Only the teleprompter has a countdown.
    private var isTeleprompter: Bool { settings.scriptMode == .teleprompter }

    var body: some View {
        NavigationStack {
            ThemedList(fadesEdges: true) {
                Section {
                    preview
                        .bareRow()
                }

                Section {
                    presets
                        .bareRow()
                }

                Section {
                    durationRow
                }

                Section {
                    if duration > 1 {
                        warningRow
                    }
                    if isTeleprompter {
                        countdownRow
                    }
                    Toggle("Show the Time", isOn: (isTeleprompter ? $settingsService.settings.showsTimer
                                                   : $settingsService.settings.cards.showsTimer)
                        .loggingClicks(isTeleprompter ? "settings_show_timer" : "settings_cards_show_timer", screen: Self.screen))
                    ThemeRow(screen: Self.screen)
                } footer: {
                    Text("The timer's colors are part of your theme.")
                }
            }
            .listSectionSpacing(.compact)
            .themedNavigationTitle("Timer")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        AnalyticsEvents.logButtonClick("timer_done", screen: Self.screen)
                        dismiss()
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: duration == 0)
            .onChange(of: duration) { _, _ in clampWarning() }
        }
        .themedSheet()
        .preferredColorScheme(settings.themePreference.colorScheme)
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: Self.screen,
                AnalyticsParameterScreenClass: "TimerSheet"
            ])
        }
    }

    /// The run, as wide as each part of it, in the colors the timer turns: on
    /// time, the warning, and over. Untimed, just the count up from zero.
    private var preview: some View {
        HStack(alignment: .bottom, spacing: 4) {
            if duration == 0 {
                stage("Counts Up", seconds: 0, at: .normal)
            } else {
                let warning = style.wrappedValue.warningSeconds
                stage("On Time", seconds: duration, at: .normal)
                    .layoutPriority(1)
                if warning > 0 {
                    stage("Wrap Up", seconds: warning, at: .warning)
                        .frame(maxWidth: 96)
                }
                stage("Over", seconds: 0, at: .overtime)
                    .frame(maxWidth: 80)
            }
        }
        .padding(.vertical, 8)
    }

    private func stage(_ title: LocalizedStringKey, seconds: Int, at stage: TeleprompterTimerState.Stage) -> some View {
        let color = settings.theme.shown(in: colorScheme).color(of: stage).color
        return VStack(alignment: .leading, spacing: 6) {
            Text(Self.format(seconds))
                .font(.system(size: stage == .normal ? 40 : 24, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Capsule()
                .fill(color)
                .frame(height: 10)
            Text(title)
                .font(.theme(.caption))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The times set most, a tap away.
    private var presets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach([0, 1, 2, 3, 5, 10], id: \.self) { minutes in
                let isChosen = duration == minutes * 60
                Button {
                    AnalyticsEvents.logButtonClick("timer_preset", screen: Self.screen, parameters: ["minutes": minutes])
                    settingsService.settings.activeTimerMinutes = minutes
                    settingsService.settings.activeTimerSeconds = 0
                } label: {
                    Group {
                        if minutes == 0 { Text("No Limit") } else { Text("\(minutes) min") }
                    }
                    .font(.theme(.subheadline).weight(.semibold))
                    .foregroundStyle(isChosen ? AppColors.onAccent(for: colorScheme) : AppColors.textPrimary(for: colorScheme))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(isChosen ? AppColors.accent(for: colorScheme) : AppColors.card(for: colorScheme),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
    }

    private var durationRow: some View {
        timeRow("Exact Time",
                minutes: $settingsService.settings.activeTimerMinutes, minuteRange: 0...59,
                seconds: $settingsService.settings.activeTimerSeconds, secondRange: 0...59)
    }

    /// The time left to warn at, always short of the duration. 0:00 is off.
    private var warningRow: some View {
        let latest = max(duration - 1, 0)
        let warning = style.wrappedValue.warningSeconds
        let minutes = Binding(
            get: { warning / 60 },
            set: { style.wrappedValue.warningSeconds = min($0 * 60 + warning % 60, latest) }
        )
        let seconds = Binding(
            get: { warning % 60 },
            set: { style.wrappedValue.warningSeconds = min(warning / 60 * 60 + $0, latest) }
        )
        let secondsRange = warning / 60 == latest / 60 ? 0...(latest % 60) : 0...59
        return timeRow("Warn Me", minutes: minutes, minuteRange: 0...(latest / 60),
                       seconds: seconds, secondRange: secondsRange)
    }

    /// Seconds of countdown before the script scrolls. Zero starts at once.
    private var countdownRow: some View {
        HStack(spacing: 4) {
            Text("Count Me In")
            Spacer()
            wheel(String(localized: "Countdown seconds"), selection: $settingsService.settings.countdownSeconds,
                  range: TeleprompterSettings.countdownRange) { "\($0)" }
            unit("sec")
        }
        .frame(height: 88)
    }

    /// Keep the warning short of a duration that was shortened under it.
    private func clampWarning() {
        let latest = max(duration - 1, 0)
        if style.wrappedValue.warningSeconds > latest {
            style.wrappedValue.warningSeconds = latest
        }
    }

    /// A title, and small minute and second wheels beside it.
    private func timeRow(_ title: LocalizedStringResource,
                         minutes: Binding<Int>, minuteRange: ClosedRange<Int>,
                         seconds: Binding<Int>, secondRange: ClosedRange<Int>) -> some View {
        let name = String(localized: title)
        return HStack(spacing: 4) {
            Text(title)
            Spacer()
            wheel(String(localized: "\(name) minutes", comment: "A timer row's minute wheel, for VoiceOver"),
                  selection: minutes, range: minuteRange) { "\($0)" }
            unit("min")
            wheel(String(localized: "\(name) seconds", comment: "A timer row's second wheel, for VoiceOver"),
                  selection: seconds, range: secondRange) { String(format: "%02d", $0) }
            unit("sec")
        }
        .frame(height: 88)
    }

    /// What a wheel beside it counts, lined up across the rows.
    private func unit(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.theme(.subheadline))
            .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            .frame(width: 28, alignment: .leading)
    }

    private func wheel(_ label: String, selection: Binding<Int>, range: ClosedRange<Int>,
                       text: @escaping (Int) -> String) -> some View {
        Picker(label, selection: selection) {
            ForEach(Array(range), id: \.self) { value in
                Text(text(value)).tag(value)
            }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .frame(width: 56, height: 88)
        .clipped()
    }

    /// Time the way the timer button shows it: 1:00, 0:10.
    static func format(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
