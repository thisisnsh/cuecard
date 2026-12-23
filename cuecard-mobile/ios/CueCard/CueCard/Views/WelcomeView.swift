import SwiftUI
import FirebaseAnalytics

/// The first thing a new install opens on: what the app is for, as three
/// things to do with it. Each opens a sample set up for it. Seen once: only a
/// fresh install brings it back.
struct WelcomeView: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) var colorScheme

    private enum Choice: String, CaseIterable, Identifiable {
        case record, talk, float

        var id: String { rawValue }

        var title: LocalizedStringKey {
            switch self {
            case .record: "Record a Video"
            case .talk: "Give a Talk"
            case .float: "Read Anywhere"
            }
        }

        var detail: LocalizedStringKey {
            switch self {
            case .record: "Read your script while the camera films you."
            case .talk: "Swipe through cards on your phone or watch."
            case .float: "Your script floats on top of any app you open."
            }
        }

        var systemImage: String {
            switch self {
            case .record: "video"
            case .talk: "rectangle.on.rectangle"
            case .float: "pip"
            }
        }

        var mode: ScriptMode { self == .talk ? .cards : .teleprompter }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Scrolls only where it doesn't fit: a small iPhone, or large text.
            ViewThatFits(in: .vertical) {
                choices
                ScrollView { choices }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack(spacing: 12) {
                Button("Skip, I'll Look Around") {
                    AnalyticsEvents.logButtonClick("welcome_skip", screen: "welcome")
                    settingsService.completeWelcome()
                }
                .font(.theme(.headline))
                .foregroundStyle(AppColors.accent(for: colorScheme))
                .frame(minHeight: 44)

                VStack(spacing: 4) {
                    Text("No account. Your scripts stay on this iPhone.")
                    Link("Privacy Policy", destination: AppLinks.privacyPolicy)
                        .underline()
                        .simultaneousGesture(TapGesture().onEnded {
                            AnalyticsEvents.logButtonClick("privacy_policy", screen: "welcome")
                        })
                }
                .font(.theme(.caption))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .background(AppColors.background(for: colorScheme).ignoresSafeArea())
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: "welcome",
                AnalyticsParameterScreenClass: "WelcomeView"
            ])
        }
    }

    private var choices: some View {
        VStack(spacing: 28) {
            VStack(spacing: 20) {
                Image("Icon")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityHidden(true)
                Text("What do you want to do first?")
                    .font(.theme(.largeTitle).bold())
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 12) {
                ForEach(Choice.allCases) { choice in
                    if choice != .float || ReaderLauncher.canFloat { row(for: choice) }
                }
            }
        }
        .frame(maxWidth: 520)
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
    }

    private func row(for choice: Choice) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("welcome_\(choice.rawValue)", screen: "welcome")
            // The library opens on the editor, with the sample in it.
            LibraryView.opensOnEditor()
            settingsService.completeWelcome()
            settingsService.openSample(for: choice.mode)
        } label: {
            HStack(spacing: 16) {
                Image(systemName: choice.systemImage)
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(AppColors.accent(for: colorScheme))
                    .frame(width: 36)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .font(.theme(.headline))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                    Text(choice.detail)
                        .font(.theme(.subheadline))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                    .accessibilityHidden(true)
            }
            .padding(18)
            .background(AppColors.card(for: colorScheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    WelcomeView()
        .environmentObject(SettingsService.shared)
}
