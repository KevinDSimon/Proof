import ProofKit
import SwiftUI

public extension View {
    /// Import Lightroom Edits' question, asked once for the whole selection when some photos have
    /// a Proof edit, and its closing summary (decision 0063).
    func lightroomImportDialogs(_ library: Library) -> some View {
        modifier(LightroomImportDialogs(library: library))
    }
}

private struct LightroomImportDialogs: ViewModifier {
    @Bindable var library: Library

    func body(content: Content) -> some View {
        let count = library.photosWithEditsToReplace.count
        content
            .confirmationDialog(title(count), isPresented: $library.isConfirmingLightroomReplace, titleVisibility: .visible) {
                Button(count == 1 ? "Replace Edit" : "Replace Edits", role: .destructive) { library.replaceWithLightroomEdits() }
                if library.canImportOnlyUnedited {
                    Button("Import Only Unedited Photos") { library.importLightroomEditsIntoUnedited() }
                }
            } message: {
                Text(count == 1
                     ? "Its Proof edit is replaced with the edit saved by Lightroom. To bring it back, open it in Edit and choose Undo before quitting Proof."
                     : "Their Proof edits are replaced with the edits saved by Lightroom. To bring one back, open it in Edit and choose Undo before quitting Proof.")
            }
            .alert(library.lightroomImportSummary?.title ?? "", isPresented: Binding(
                get: { library.lightroomImportSummary != nil },
                set: { if !$0 { library.lightroomImportSummary = nil } }
            )) {
                Button("OK") { library.lightroomImportSummary = nil }
            } message: {
                Text(library.lightroomImportSummary?.message ?? "")
            }
    }

    private func title(_ count: Int) -> String {
        if count == 1, let photo = library.photosWithEditsToReplace.first {
            return "Replace the Proof edit of “\(library.displayName(of: photo))”?"
        }
        return "Replace the Proof edits of \(count) photos?"
    }
}
