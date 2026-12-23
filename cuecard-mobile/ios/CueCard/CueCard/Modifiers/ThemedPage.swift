import SwiftUI

// MARK: - Themed pages

/// A list drawn in the theme, as every list in the app is: its rows on the
/// theme's cards, on its background, in its text colors. A row with a
/// background of its own keeps it.
struct ThemedList<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    /// Fades the rows out at the top and bottom, rather than cutting them off.
    /// Over the list only, so the background stays.
    var fadesEdges = false
    @ViewBuilder let content: Content

    var body: some View {
        List {
            content
                .listRowBackground(AppColors.card(for: colorScheme))
        }
        .listStyle(.insetGrouped)
        .scrollEdgeFade(enabled: fadesEdges)
        .themedPage()
    }
}

extension View {
    /// The theme's background behind a page, and its text colors on it.
    /// Buttons that should keep the tint say so themselves.
    func themedPage() -> some View {
        modifier(ThemedPage())
    }

    func themedSheet() -> some View {
        modifier(ThemedSheet())
    }

    func themedNavigationTitle(_ title: LocalizedStringKey) -> some View {
        themedNavigationTitle(Text(title))
    }

    func themedNavigationTitle(_ title: Text) -> some View {
        modifier(ThemedNavigationTitle(title: title))
    }

    /// The large title at the top of a tab, in the theme's font and color.
    func themedLargeTitle(_ title: LocalizedStringKey) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.large)
            .background { LargeTitleStyle() }
    }

    /// The theme's font for all text below that doesn't set its own. Put on
    /// the root of each window: a window of its own doesn't inherit it.
    func themedFont() -> some View {
        modifier(ThemedFont())
    }
}

enum ThemeSurface {
    case page, sheet

    func background(for colorScheme: ColorScheme) -> Color {
        switch self {
        case .page: AppColors.background(for: colorScheme)
        case .sheet: AppColors.sheet(for: colorScheme)
        }
    }
}

extension EnvironmentValues {
    @Entry var themeSurface: ThemeSurface = .page
}

struct ThemeSurfaceBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.themeSurface) private var surface

    var body: some View {
        surface.background(for: colorScheme).ignoresSafeArea()
    }
}

private struct ThemedPage: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .foregroundStyle(AppColors.textPrimary(for: colorScheme), AppColors.textSecondary(for: colorScheme))
            .themedFont()
            .background { ThemeSurfaceBackground() }
    }
}

private struct ThemedSheet: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.themeSurface) private var presentingSurface

    func body(content: Content) -> some View {
        // Alternate when one sheet opens over another, so their edges stay visible.
        let surface: ThemeSurface = presentingSurface == .page ? .sheet : .page
        content
            .environment(\.themeSurface, surface)
            .themedFont()
            .tint(AppColors.accent(for: colorScheme))
            .presentationBackground(surface.background(for: colorScheme))
    }
}

private struct ThemedNavigationTitle: ViewModifier {
    let title: Text
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    title
                        .font(.theme(.headline))
                        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundHidden()
            }
    }
}

private struct ThemedFont: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.theme(.body))
    }
}

/// Sets the navigation bar's titles in the theme, which SwiftUI has no way
/// to. On the bar this page is in, so a new theme shows right away.
private struct LargeTitleStyle: UIViewControllerRepresentable {
    // Read here, so a theme or font picked elsewhere updates it.
    @EnvironmentObject private var settingsService: SettingsService
    @Environment(\.colorScheme) private var colorScheme

    func makeUIViewController(context: Context) -> StyleController { StyleController() }

    func updateUIViewController(_ controller: StyleController, context: Context) {
        let theme = settingsService.settings.theme
        controller.style(font: theme.font, color: theme.shown(in: colorScheme).text.uiColor)
    }

    final class StyleController: UIViewController {
        private var large: [NSAttributedString.Key: Any] = [:]
        private var small: [NSAttributedString.Key: Any] = [:]

        func style(font: ThemeFont, color: UIColor) {
            large = [.font: UIFontMetrics(forTextStyle: .largeTitle)
                        .scaledFont(for: font.uiFont(ofSize: 34, weight: .bold), maximumPointSize: 52),
                     .foregroundColor: color]
            small = [.font: font.uiFont(ofSize: 17, weight: .semibold), .foregroundColor: color]
            apply()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            apply()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        private func apply() {
            guard let bar = navigationController?.navigationBar, !large.isEmpty else { return }
            bar.largeTitleTextAttributes = large
            bar.titleTextAttributes = small
        }
    }
}
