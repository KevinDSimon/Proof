import ProofKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Share › Proof in the Photos app (#351). A share extension gets copies of the photos' files, not
/// the photos, so it notes each one's name and capture time in the App Group's inbox and Proof
/// finds and links the photos the next time it opens. The copies aren't kept: Proof links photos,
/// it doesn't store them (decision 0062).
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        // Dark in both system appearances, as Proof is.
        overrideUserInterfaceStyle = .dark
        let host = UIHostingController(rootView: ShareView(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        Task { await model.receive(providers) }
    }
}

@MainActor @Observable
final class ShareModel {
    enum State {
        case reading
        case added(Int)
        case failed
    }

    var state = State.reading

    func receive(_ providers: [NSItemProvider]) async {
        var photos: [SharedPhoto] = []
        for provider in providers {
            if let photo = await Self.read(provider) { photos.append(photo) }
        }
        guard let inbox = SharedPhotoInbox.directory, !photos.isEmpty,
              (try? SharedPhotoInbox.add(photos, to: inbox)) != nil else {
            state = .failed
            return
        }
        state = .added(photos.count)
    }

    /// The shared file is only there while the handler runs, so it is read there.
    private static func read(_ provider: NSItemProvider) async -> SharedPhoto? {
        await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(for: .image) { url, _, _ in
                continuation.resume(returning: url.map { SharedPhoto(contentsOf: $0) })
            }
        }
    }
}

struct ShareView: View {
    let model: ShareModel
    let done: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .reading:
                    ProgressView()
                case .added(let count):
                    ContentUnavailableView {
                        Label(count == 1 ? "Photo Added" : "\(count) Photos Added", systemImage: "photo.badge.checkmark")
                    } description: {
                        Text("Open Proof to see \(count == 1 ? "it" : "them") in Photos Library.")
                    }
                case .failed:
                    ContentUnavailableView("Proof Couldn't Add These Photos", systemImage: "exclamationmark.triangle",
                                           description: Text("Add them in Proof with Add from Photos… instead."))
                }
            }
            .navigationTitle("Proof")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done)
                }
            }
        }
    }
}
