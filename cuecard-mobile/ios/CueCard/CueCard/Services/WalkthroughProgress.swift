import Foundation

/// Tips are remembered individually, using the screen and feature rather than
/// the translated title. A new feature needs only a new tip to be shown once.
@MainActor
final class WalkthroughProgress {
    static let shared = WalkthroughProgress()
    static let automaticTipsKey = "walkthrough_automatic_tips"

    private static let seenKey = "walkthrough_seen_tips"
    private let userDefaults: UserDefaults
    private var seen: Set<String>

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        seen = Set(userDefaults.stringArray(forKey: Self.seenKey) ?? [])
    }

    func next(in catalog: WalkthroughCatalog, after current: WalkthroughStep? = nil) -> WalkthroughStep? {
        catalog.steps.first { $0.id != current?.id && !seen.contains(catalog.key(for: $0)) }
    }

    @discardableResult
    func didShow(_ step: WalkthroughStep, in catalog: WalkthroughCatalog) -> Bool {
        guard seen.insert(catalog.key(for: step)).inserted else { return false }
        userDefaults.set(seen.sorted(), forKey: Self.seenKey)
        return true
    }
}
