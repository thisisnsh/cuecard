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

    /// The theme's font for all text below that doesn't set its own. Put on
    /// the root of each window: a window of its own doesn't inherit it.
    func themedFont() -> some View {
        modifier(ThemedFont())
    }
}

private struct ThemedPage: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .foregroundStyle(AppColors.textPrimary(for: colorScheme), AppColors.textSecondary(for: colorScheme))
            .background(AppColors.background(for: colorScheme).ignoresSafeArea())
    }
}

private struct ThemedFont: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.theme(.body))
    }
}
