import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// CueCard in the share sheet: shows what's about to be added, and leaves it
/// in `SharedInbox` for the app.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(rootView: ShareView(model: model, onCancel: { [weak self] in
            self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
        }, onDone: { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }))
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        Task { await model.load(items) }
    }
}

@MainActor
final class ShareModel: ObservableObject {
    enum State: Equatable {
        case loading, ready, added, empty, failed
    }

    enum Shared {
        case text(String)
        /// A copy of the file, and the name it came with.
        case file(URL, name: String)
    }

    @Published private(set) var state = State.loading
    @Published private(set) var shared: [Shared] = []

    /// Kinds of file with words in them, other than plain text.
    private static let documents = [UTType.pdf, UTType(filenameExtension: "docx")].compactMap { $0 }

    func load(_ items: [NSExtensionItem]) async {
        var texts: [String] = []
        var files: [Shared] = []
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            switch await Self.read(provider) {
            case .text(let text): texts.append(text)
            case .file(let url, let name): files.append(.file(url, name: name))
            case nil: break
            }
        }
        // Some apps give the words with the item rather than attached to it.
        if texts.isEmpty, files.isEmpty {
            texts = items.compactMap { $0.attributedContentText?.string }
        }
        let text = texts.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        shared = (text.isEmpty ? [] : [.text(text)]) + files
        state = shared.isEmpty ? .empty : .ready
    }

    func add() {
        do {
            for item in shared {
                switch item {
                case .text(let text): try SharedInbox.add(text: text)
                case .file(let url, let name): try SharedInbox.add(fileAt: url, named: name)
                }
            }
            state = .added
        } catch {
            state = .failed
        }
    }

    private static func read(_ provider: NSItemProvider) async -> Shared? {
        for type in documents where provider.hasItemConformingToTypeIdentifier(type.identifier) {
            return await copyFile(of: type, from: provider)
        }
        let isPlain = provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier)
        // Words copied from an app often come as rich text too, with no name
        // to go by. The plain ones are what's wanted then.
        if provider.hasItemConformingToTypeIdentifier(UTType.rtf.identifier), !isPlain || provider.suggestedName != nil {
            return await copyFile(of: .rtf, from: provider)
        }
        guard isPlain, let item = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) else {
            return nil
        }
        switch item {
        case let text as String: return .text(text)
        case let text as NSAttributedString: return .text(text.string)
        case let data as Data: return .text(String(decoding: data, as: UTF8.self))
        case let url as URL where url.isFileURL: return .file(url, name: url.lastPathComponent)
        default: return nil
        }
    }

    private static func copyFile(of type: UTType, from provider: NSItemProvider) async -> Shared? {
        let suggestedName = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                // The file is gone once this returns, so it's copied first.
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                guard let url, (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil
                else { return continuation.resume(returning: nil) }
                var name = suggestedName ?? url.lastPathComponent
                if let fileExtension = type.preferredFilenameExtension,
                   (name as NSString).pathExtension.lowercased() != fileExtension {
                    name += ".\(fileExtension)"
                }
                name = name.replacingOccurrences(of: "/", with: "-")
                let copy = folder.appendingPathComponent(name)
                let copied = (try? FileManager.default.copyItem(at: url, to: copy)) != nil
                continuation.resume(returning: copied ? .file(copy, name: name) : nil)
            }
        }
    }
}

private struct ShareView: View {
    @ObservedObject var model: ShareModel
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .loading:
                    ProgressView()
                case .ready:
                    preview
                case .added:
                    ContentUnavailableView("Added to CueCard", systemImage: "checkmark.circle",
                                           description: Text("Open CueCard to read or edit it."))
                case .failed:
                    ContentUnavailableView("Couldn't Add This", systemImage: "exclamationmark.triangle",
                                           description: Text("Something went wrong. Try again."))
                case .empty:
                    ContentUnavailableView("Couldn't Add This", systemImage: "exclamationmark.triangle",
                                           description: Text("There's no text here CueCard can use."))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("New Script")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.state == .loading || model.state == .ready {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: onCancel)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { model.add() }
                            .disabled(model.state != .ready)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onDone)
                    }
                }
            }
        }
        .task(id: model.state) {
            guard model.state == .added else { return }
            UIAccessibility.post(notification: .announcement, argument: String(localized: "Added to CueCard"))
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { onDone() }
        }
    }

    private var preview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Array(model.shared.enumerated()), id: \.offset) { _, item in
                    switch item {
                    case .text(let text):
                        // Enough to know it by; a long script takes a while to lay out.
                        Text(verbatim: String(text.prefix(3000)))
                    case .file(_, let name):
                        Label { Text(verbatim: name) } icon: { Image(systemName: "doc.text") }
                            .font(.headline)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
    }
}
