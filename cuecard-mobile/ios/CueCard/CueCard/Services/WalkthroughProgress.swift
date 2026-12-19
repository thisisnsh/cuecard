import Foundation
import Observation

/// Which screens' walkthroughs have been opened, and which new features have
/// been seen in them, so each ? knows whether to call for attention.
@MainActor @Observable
final class WalkthroughProgress {
    static let shared = WalkthroughProgress()

    /// Screens whose walkthrough has been opened at least once.
    private(set) var opened: Set<String>
    /// New features shown, each with its screen and version.
    private(set) var seen: Set<String>
    /// The version the reader is taken to know: the one they first installed,
    /// or for anyone from before this was kept, the last one before the
    /// features listed as new.
    private var knownVersion: String

    private let userDefaults: UserDefaults
    private static let openedKey = "walkthrough_opened"
    private static let seenKey = "walkthrough_seen_features"
    private static let knownVersionKey = "walkthrough_known_version"
    private static let earliestVersion = "1.18.0"

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        opened = Set(userDefaults.stringArray(forKey: Self.openedKey) ?? [])
        seen = Set(userDefaults.stringArray(forKey: Self.seenKey) ?? [])
        knownVersion = userDefaults.string(forKey: Self.knownVersionKey) ?? Self.earliestVersion
    }

    /// A fresh install has only just met the app, so none of it is new.
    func startFresh(version: String) {
        guard userDefaults.string(forKey: Self.knownVersionKey) == nil else { return }
        knownVersion = version
        userDefaults.set(version, forKey: Self.knownVersionKey)
    }

    /// Added since the reader got to know the app, and not shown to them on
    /// this screen yet.
    func isNew(_ spot: WalkthroughSpot, on page: String) -> Bool {
        guard let version = NewFeatures.versions[spot],
              version.compare(knownVersion, options: .numeric) == .orderedDescending else { return false }
        return !seen.contains(Self.key(spot, version: version, page: page))
    }

    /// What's new in a step: what it's about, or settings it sends people to.
    func newFeatures(in step: WalkthroughStep, on page: String) -> [WalkthroughSpot] {
        step.features.filter { isNew($0, on: page) }
    }

    /// The steps that show something new, each new thing only once: a second
    /// step leading to the same setting isn't news.
    func newSteps(in steps: [WalkthroughStep], on page: String) -> [WalkthroughStep] {
        var told = Set<WalkthroughSpot>()
        return steps.filter { step in
            let features = newFeatures(in: step, on: page)
            defer { told.formUnion(features) }
            return !told.isSuperset(of: features)
        }
    }

    /// The walkthrough was opened on a screen, showing what's new there.
    /// `intro` is what's counted as opened: the same for every Settings page.
    func didOpen(_ page: String, intro: String, showing steps: [WalkthroughStep]) {
        if opened.insert(intro).inserted {
            userDefaults.set(opened.sorted(), forKey: Self.openedKey)
        }
        let keys = steps.flatMap(\.features).compactMap { spot in
            NewFeatures.versions[spot].map { Self.key(spot, version: $0, page: page) }
        }
        if !seen.isSuperset(of: keys) {
            seen.formUnion(keys)
            userDefaults.set(seen.sorted(), forKey: Self.seenKey)
        }
    }

    private static func key(_ spot: WalkthroughSpot, version: String, page: String) -> String {
        "\(page)|\(spot.name)|\(version)"
    }
}
