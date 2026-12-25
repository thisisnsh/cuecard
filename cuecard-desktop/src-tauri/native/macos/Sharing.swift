import AppKit
import StoreKit

/// The Mac's own Share menu and its App Store review prompt, which a web view
/// has no way to ask for.
@MainActor
enum Sharing {
    /// The picker has to outlive the call that shows it.
    private static var picker: NSSharingServicePicker?

    /// Show the Share menu for a file or some text, beside a control of the
    /// window at `rect`, measured from its top left as the web view does.
    static func share(path: String?, text: String?, beside rect: CGRect) {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible),
              let view = window.contentView else { return }
        var items: [Any] = []
        if let path { items.append(URL(fileURLWithPath: path)) }
        if let text { items.append(text) }
        guard !items.isEmpty else { return }

        var anchor = rect
        if !view.isFlipped { anchor.origin.y = view.bounds.height - rect.maxY }
        let picker = NSSharingServicePicker(items: items)
        Self.picker = picker
        picker.show(relativeTo: anchor, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }

    /// Ask for a review. macOS shows it at most a few times a year, and only
    /// in the app from the App Store.
    static func requestReview() {
        SKStoreReviewController.requestReview()
    }
}
