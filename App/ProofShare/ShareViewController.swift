import ProofKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Open in Proof, in the list of actions in the Photos app's share sheet (#351, #519). An action only:
/// an icon in the row of apps slid up a blank sheet before it could open Proof (#527). An extension gets copies of the photos' files, not the photos, so it notes each one's name and capture time in the App Group's inbox, then opens
/// Proof, which finds and links the photos (#519). The copies aren't kept: Proof links photos, it
/// doesn't store them (decision 0062).
final class ShareViewController: UIViewController {
    private let model = ShareModel()
    private var hasStarted = false
    private let spinner = UIActivityIndicatorView(style: .large)

    // Nothing of Proof's shows between the share sheet and Proof (#519): the view is clear, over
    // the whole screen so that iOS draws no sheet behind it.
    override init(nibName: String?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
        modalPresentationStyle = .overFullScreen
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        modalPresentationStyle = .overFullScreen
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Dark in both system appearances, as Proof is.
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .clear
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        spinner.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin,
                                    .flexibleLeftMargin, .flexibleRightMargin]
        view.addSubview(spinner)
    }

    /// The sheet, shown only when there is something to tell the person.
    private func showMessage() {
        spinner.stopAnimating()
        let host = UIHostingController(rootView: ShareView(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    /// Started here and not in `viewDidLoad`, as the responder chain `openProof` walks reaches the
    /// application only once the view is on screen.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        // Only a slow read, such as of many large photos, gets a spinner.
        let slow = Task {
            try await Task.sleep(for: .seconds(1))
            spinner.startAnimating()
        }
        Task {
            let count = await model.receive(providers)
            slow.cancel()
            if let count {
                if await openProof() {
                    extensionContext?.completeRequest(returningItems: nil)
                    return
                }
                model.state = .added(count)
            }
            showMessage()
        }
    }

    /// iOS has no supported way for an action extension to open its app: `extensionContext.open` does
    /// nothing here. This reaches the application object up the responder chain instead, as other
    /// apps do. If an iOS update stops it, the sheet stays and asks the person to open Proof.
    private func openProof() async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await application.open(SharedPhotoInbox.openURL)
            }
            responder = current.next
        }
        return false
    }
}

@MainActor @Observable
final class ShareModel {
    enum State {
        case added(Int)
        case failed
    }

    var state = State.failed

    /// Leaves the shared photos in the inbox and returns how many, or `nil` if none could be.
    func receive(_ providers: [NSItemProvider]) async -> Int? {
        var photos: [SharedPhoto] = []
        for provider in providers {
            if let photo = await Self.read(provider) { photos.append(photo) }
        }
        guard let inbox = SharedPhotoInbox.directory, !photos.isEmpty,
              (try? SharedPhotoInbox.add(photos, to: inbox)) != nil else {
            state = .failed
            return nil
        }
        return photos.count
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
