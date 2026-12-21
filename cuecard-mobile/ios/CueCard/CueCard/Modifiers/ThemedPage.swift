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

    /// The theme's font for all text below that doesn't set its own. Put on
    /// the root of each window: a window of its own doesn't inherit it.
    func themedFont() -> some View {
        modifier(ThemedFont())
    }

    func themedTint() -> some View {
        modifier(ThemedTint())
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
            .themedTint()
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

private struct ThemedTint: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.tint(CurrentTheme.shared.palette(for: colorScheme).accent.color)
    }
}
