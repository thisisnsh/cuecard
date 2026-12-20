import SwiftUI
import FirebaseAnalytics

/// The first thing a new install opens on. Tapping through remembers itself, so
/// this is seen once: only a fresh install brings it back.
struct WelcomeView: View {
    @EnvironmentObject var settingsService: SettingsService
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        ZStack {
            // Background
            AppColors.background(for: colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Scrolls only where it doesn't fit: a small iPhone, or large text.
                ViewThatFits(in: .vertical) {
                    introduction
                    ScrollView { introduction }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Get started section
                VStack(spacing: 16) {
                    // Privacy note
                    Text("No account needed. Scripts stay on this device.")
                        .font(.theme(.caption))
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))

                    Button(action: {
                        AnalyticsEvents.logButtonClick("get_started", screen: "welcome")
                        settingsService.completeWelcome()
                    }) {
                        Text("Get Started")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(colorScheme == .dark ? Color.white : Color.black)
                            )
                            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                            .shadow(color: .black.opacity(0.1), radius: 4, y: 2)
                    }

                    VStack(spacing: 6) {
                        HStack(spacing: 16) {
                            Link(destination: AppLinks.privacyPolicy) {
                                HStack(spacing: 4) {
                                    Text("Privacy policy")
                                        .underline()
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                            }
                            .simultaneousGesture(TapGesture().onEnded {
                                AnalyticsEvents.logButtonClick("privacy_policy", screen: "welcome")
                            })
                        }
                    }
                    .font(.theme(.caption))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
                .padding(.horizontal, 32)
                .padding(.top, 16)
                .padding(.bottom, 48)
            }
        }
        .onAppear {
            Analytics.logEvent(AnalyticsEventScreenView, parameters: [
                AnalyticsParameterScreenName: "welcome",
                AnalyticsParameterScreenClass: "WelcomeView"
            ])
        }
    }

    /// The app's name, and what it's for.
    private var introduction: some View {
        VStack(spacing: 44) {
            // Hero section
            VStack(spacing: 24) {
                // Logo
                Image("Icon")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 80, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                // Title
                VStack(spacing: 8) {
                    Text("CueCard")
                        .font(.theme(size: 36, weight: .bold))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))

                    Text("Floating Teleprompter")
                        .font(.theme(.title3))
                        .fontWeight(.medium)
                        .foregroundStyle(AppColors.textSecondary(for: colorScheme))
                }
            }

            // With the symbols the teleprompter uses for each.
            VStack(alignment: .leading, spacing: 22) {
                feature("Float Over Any App", "Read while you record or talk on a video call.",
                        systemImage: "pip.enter")
                feature("Record as You Read", "See yourself behind your words.",
                        systemImage: "camera")
                feature("Let Your Voice Scroll It", "The script keeps your pace.",
                        systemImage: "waveform")
            }
            .frame(maxWidth: 360)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
    }

    private func feature(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(AppColors.green(for: colorScheme))
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.theme(.headline))
                    .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                Text(detail)
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    WelcomeView()
        .environmentObject(SettingsService.shared)
}
