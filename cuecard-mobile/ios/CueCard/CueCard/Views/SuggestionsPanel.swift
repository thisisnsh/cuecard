import SwiftUI

/// Suggestions AI under the script it's reading: what it's doing, then each
/// suggestion in turn, with why, to use or skip. The suggestions themselves
/// show in the script.
struct SuggestionsPanel: View {
    @ObservedObject var review: ScriptReview
    let onAccept: (ScriptSuggestion.ID) -> Void
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    /// The one picked, or the first while none is.
    private var index: Int? {
        guard !review.suggestions.isEmpty else { return nil }
        return review.suggestions.firstIndex { $0.id == review.focusedID } ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if let index {
                suggestion(review.suggestions[index])
                HStack(spacing: 12) {
                    Button {
                        decide(at: index) { review.reject($0) }
                    } label: {
                        Text("Skip").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button {
                        decide(at: index, onAccept)
                    } label: {
                        Text("Use It")
                            .foregroundStyle(AppColors.onAccent(for: colorScheme))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .controlSize(.large)
                .font(.theme(.headline))
                Text("Made on this iPhone by Apple Intelligence. Check before you use it.")
                    .font(.theme(.caption))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            } else if !review.isRunning {
                Text("This script reads well as it is.")
                    .font(.theme(.subheadline))
                    .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            }
        }
        .foregroundStyle(AppColors.textPrimary(for: colorScheme))
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassedEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .animation(.easeInOut(duration: 0.2), value: review.suggestions.count)
        .animation(.easeInOut(duration: 0.2), value: review.isRunning)
        // The script shows the one that's shown here.
        .onChange(of: index.map { review.suggestions[$0].id }, initial: true) { _, id in
            if review.focusedID != id { review.focusedID = id }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Group {
                if let index {
                    Text("Suggestion \(index + 1) of \(review.suggestions.count)")
                } else if review.isRunning {
                    Text("Reading Your Script…")
                } else {
                    Text("Nothing to Change")
                }
            }
            .font(.theme(.headline))
            if review.isRunning { ProgressView() }
            Spacer(minLength: 0)
            if let index, review.suggestions.count > 1 {
                step("chevron.left", label: "Previous Suggestion", to: index - 1)
                step("chevron.right", label: "Next Suggestion", to: index + 1)
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Turn Off Suggestions AI")
        }
        .buttonStyle(.plain)
        .fontWeight(.semibold)
    }

    private func step(_ systemImage: String, label: LocalizedStringKey, to index: Int) -> some View {
        Button {
            AnalyticsEvents.logButtonClick("suggestion_step", screen: "home")
            review.focusedID = review.suggestions[index].id
        } label: {
            Image(systemName: systemImage)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .disabled(!review.suggestions.indices.contains(index))
        .opacity(review.suggestions.indices.contains(index) ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private func suggestion(_ suggestion: ScriptSuggestion) -> some View {
        let change = suggestion.replacement.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 4) {
            Text(suggestion.kind.reason)
                .font(.theme(.subheadline))
                .foregroundStyle(AppColors.textSecondary(for: colorScheme))
            Text(verbatim: change.isEmpty ? suggestion.original : change)
                .font(.theme(.body).weight(.medium))
                .lineLimit(3)
        }
        .accessibilityElement(children: .combine)
    }

    /// Use or skip the one shown, and go on to the one after it.
    private func decide(at index: Int, _ action: (ScriptSuggestion.ID) -> Void) {
        action(review.suggestions[index].id)
        if !review.suggestions.isEmpty {
            review.focusedID = review.suggestions[min(index, review.suggestions.count - 1)].id
        }
    }
}

private extension ScriptSuggestion.Kind {
    /// Why it's suggested.
    var reason: LocalizedStringKey {
        switch self {
        case .spelling: "Fixes a typing mistake"
        case .missingWords: "Adds words that are missing"
        case .rewrite: "Easier to say out loud"
        case .cue: "A reminder for how to say it"
        case .anchor: "A place to jump to as you read"
        case .lineBreak: "A place to take a breath"
        case .bold, .italic: "Worth stressing"
        }
    }
}
