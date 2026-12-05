import ProofKit
import ProofUI
import SwiftUI
import UIKit

/// Export on iPad and iPhone: the Mac's format, size, color space and Remove Location, then the
/// share sheet, Save to Files or Photos (decision 0048). The settings are remembered for the next
/// export, as on the Mac. Once a destination is tapped the sheet shows the export's progress, then
/// hands the photos over, and stays until Done, so an export is never missed.
struct ExportSheet: View {
    let library: Library

    var body: some View {
        if library.photosToExport.isEmpty {
            ExportProgressView(exports: library.exports)
        } else {
            ExportSettingsSheet(library: library, photos: library.photosToExport)
        }
    }
}

extension Library {
    /// Whether the export sheet is up where `presents` says it is presented from: Browse, Edit,
    /// or the inspector's sheet in Edit. Swiping a finished export's sheet away ends it, as Done does.
    func exportSheet(presentedWhere presents: @escaping () -> Bool) -> Binding<Bool> {
        Binding(get: { presents() && (!self.photosToExport.isEmpty || self.exports.isVisible) },
                set: {
                    guard !$0 else { return }
                    self.photosToExport = []
                    self.exports.clear()
                })
    }
}

private struct ExportSettingsSheet: View {
    let library: Library
    let photos: [PhotoReference]
    @Environment(\.dismiss) private var dismiss
    @State private var settings = ExportSettings.remembered()
    /// Where the last export went, chosen again for the next.
    @AppStorage("exportDelivery") private var delivery = ExportQueue.Delivery.share
    /// The first photo's thumbnail, for the border preview.
    @State private var preview: CGImage?

    var body: some View {
        NavigationStack {
            Form {
                ExportSettingsForm(settings: $settings, preview: preview)
                // A choice like the others, with a checkmark; Export in the toolbar starts it.
                Section("Destination") {
                    Picker("Destination", selection: $delivery) {
                        destination("Share", systemImage: "square.and.arrow.up").tag(ExportQueue.Delivery.share)
                        destination("Save to Files", systemImage: "folder").tag(ExportQueue.Delivery.files)
                        destination("Save to Photos", systemImage: "photo.on.rectangle").tag(ExportQueue.Delivery.photos)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .softTopScrollEdge()
            .task {
                if let first = photos.first { preview = await library.exportPreview(of: first) }
            }
            .navigationTitle(photos.count == 1 ? "Export Photo" : "Export \(photos.count) Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) { dismiss() }
                }
                // The filled checkmark that confirms the sheet (decision 0041).
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export", systemImage: "checkmark", role: .confirm) {
                        settings.remember()
                        library.export(photos, settings: settings, delivery: delivery)
                    }
                    .tint(.highlight)
                    .disabled(!settings.isValid)
                }
            }
        }
    }

    /// White, not the app's yellow tint: the checkmark alone marks the choice (decision 0041).
    private func destination(_ title: String, systemImage: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.primary)
        }
    }
}

/// The export's progress in one layout from start to finish, as the Files app shows a copy: how
/// many photos are done and a bar, then each photo with its thumbnail and state, failures with
/// their reason. When every photo is ready, the share sheet or Save to Files opens on its own;
/// once they are shared or saved the sheet closes. A button to open it again appears only if it
/// was closed without saving, so nothing appears or moves on the usual way through.
private struct ExportProgressView: View {
    let exports: ExportQueue
    /// The share sheet or Save to Files has opened on its own for this export.
    @State private var hasOffered = false
    /// The share sheet or Save to Files was closed without saving.
    @State private var wasDeclined = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(exports.status)
                            .font(.headline)
                        // Counts finished photos, for one photo as for several; the row's spinner
                        // shows the photo being rendered, since a render can't report how far it has got.
                        ProgressView(value: exports.fractionDone)
                            .tint(.highlight)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                }
                Section {
                    ForEach(exports.entries) { ExportProgressRow(entry: $0) }
                }
                // Only once the share sheet or Save to Files was closed without saving.
                if wasDeclined, !exports.isDelivered {
                    Section {
                        deliveryButton
                    }
                    .foregroundStyle(.primary)
                }
            }
            .softTopScrollEdge()
            .navigationTitle(exports.total == 1 ? "Export Photo" : "Export \(exports.total) Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Stop and Close share the place the settings sheet's Close had.
                ToolbarItem(placement: .cancellationAction) {
                    if exports.isRunning {
                        // A render can't be stopped once it starts, so Stop takes effect after this photo.
                        Button("Stop", systemImage: "stop.fill") { exports.cancel() }
                            .disabled(exports.wasCancelled)
                    } else {
                        Button(role: .close) { exports.clear() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(exports.isRunning)
        // Once the photos are shared or saved the sheet's work is done, unless some failed and
        // their reasons are still to be read.
        .onChange(of: exports.isDelivered) {
            if exports.isDelivered, exports.failures.isEmpty { exports.clear() }
        }
        .onChange(of: exports.isRunning, initial: true) {
            guard !exports.isRunning, !hasOffered else { return }
            hasOffered = true
            deliver()
        }
    }

    @ViewBuilder private var deliveryButton: some View {
        switch exports.delivery {
        case .share: Button("Share…", systemImage: "square.and.arrow.up") { deliver() }
        case .files: Button("Save to Files…", systemImage: "folder") { deliver() }
        case .photos, nil: EmptyView()
        }
    }

    /// Hands the exported photos to the share sheet or Save to Files. Photos has them already.
    private func deliver() {
        guard !exports.exported.isEmpty else { return }
        switch exports.delivery {
        case .share: SystemPicker.share(exports.exported, completion: handedOver)
        case .files: SystemPicker.saveToFiles(exports.exported, completion: handedOver)
        case .photos: exports.isDelivered = true
        case nil: break
        }
    }

    private func handedOver(_ saved: Bool) {
        if saved { exports.isDelivered = true } else { wasDeclined = true }
    }
}

/// A photo in the export: its thumbnail with the edit it exports with, its name, and its state.
private struct ExportProgressRow: View {
    let entry: ExportQueue.Entry
    @State private var thumbnail: CGImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            mark
                .frame(width: 24)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .task(id: entry.url) {
            let url = entry.url, recipe = entry.recipe
            thumbnail = await Task.detached {
                await ThumbnailCache.shared.thumbnail(for: url, edit: recipe ?? (try? Sidecar.read(for: url))??.recipe)
            }.value
        }
    }

    private var detail: String {
        switch entry.state {
        case .waiting: "Waiting"
        case .exporting: "Exporting…"
        case .exported: "Exported"
        case .failed(let reason): reason
        case .stopped: "Not Exported"
        }
    }

    @ViewBuilder private var mark: some View {
        switch entry.state {
        case .waiting, .stopped: EmptyView()
        case .exporting: ProgressView()
        case .exported: Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.secondary)
        }
    }
}

private extension ExportQueue {
    /// How the export is going, or how it went, as the top of the sheet says it.
    var status: String {
        let done = exported.count
        let photos = done == 1 ? "1 Photo" : "\(done) Photos"
        if isRunning {
            if wasCancelled { return "Stopping After This Photo…" }
            return total == 1 ? "Exporting 1 Photo" : "Exporting \(position) of \(total)"
        }
        var summary = delivery == .photos ? "Saved \(photos) to Photos" : "Exported \(photos)"
        if wasCancelled { summary = "Stopped: \(summary)" }
        if !failures.isEmpty { summary += failures.count == 1 ? ", 1 Failed" : ", \(failures.count) Failed" }
        return summary
    }
}

/// The share sheet and Save to Files, presented over whatever is on screen. They open on their
/// own once the photos are ready, which SwiftUI's `ShareLink` can't do, and SwiftUI's
/// `fileMover` was dropped when asked for just as the export sheet changed to show progress.
@MainActor
enum SystemPicker {
    /// Presents the share sheet for `files`; `completion` says whether they were shared or saved.
    static func share(_ files: [URL], completion: @escaping @MainActor (Bool) -> Void) {
        let controller = UIActivityViewController(activityItems: files, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            MainActor.assumeIsolated { completion(completed) }
        }
        present(controller)
    }

    /// Presents Save to Files for copies of `files`; `completion` says whether they were saved.
    static func saveToFiles(_ files: [URL], completion: @escaping @MainActor (Bool) -> Void) {
        let controller = UIDocumentPickerViewController(forExporting: files, asCopy: true)
        let delegate = FilesDelegate(completion: completion)
        controller.delegate = delegate
        filesDelegate = delegate
        present(controller)
    }

    /// The picker's delegate, which it holds only weakly.
    private static var filesDelegate: FilesDelegate?

    private final class FilesDelegate: NSObject, UIDocumentPickerDelegate {
        let completion: @MainActor (Bool) -> Void
        init(completion: @escaping @MainActor (Bool) -> Void) { self.completion = completion }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            MainActor.assumeIsolated {
                completion(true)
                SystemPicker.filesDelegate = nil
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            MainActor.assumeIsolated {
                completion(false)
                SystemPicker.filesDelegate = nil
            }
        }
    }

    /// Presents `controller` over the topmost view controller, once any presentation or dismissal
    /// under way has finished, since UIKit drops a presentation asked for during one.
    private static func present(_ controller: UIViewController) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        guard var top = scene?.keyWindow?.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        if let transition = top.transitionCoordinator {
            transition.animate(alongsideTransition: nil) { _ in present(controller) }
            return
        }
        // On iPad the share sheet is a popover; centered on the export sheet, without an arrow.
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }
}
