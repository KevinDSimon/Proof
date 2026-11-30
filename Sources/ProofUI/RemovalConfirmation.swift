import ProofKit
import SwiftUI

public extension View {
    /// Remove from Proof…'s question (decision 0062): remove the photos from Proof only, the
    /// default, or delete them from Photos too. Delete from Photos is followed by the system's own
    /// alert, so Proof asks nothing more. Also hands Browse's Undo the window's undo manager.
    func removalConfirmation(_ library: Library) -> some View {
        modifier(RemovalConfirmation(library: library))
    }
}

private struct RemovalConfirmation: ViewModifier {
    @Bindable var library: Library
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        let count = library.photosPendingRemoval.count
        let canDelete = library.canDeletePendingFromPhotos
        content
            .confirmationDialog(title(count), isPresented: $library.isConfirmingRemoval, titleVisibility: .visible) {
                // Return chooses it on the Mac. iOS would fill a default button with the highlight
                // color, which marks only small state (decision 0041).
                Button("Remove from Proof") { library.removePendingPhotos() }
                    #if os(macOS)
                    .keyboardShortcut(.defaultAction)
                    #endif
                if canDelete {
                    Button("Delete from Photos", role: .destructive) { library.deletePendingPhotosFromLibrary() }
                }
            } message: {
                Text(message(count, canDelete: canDelete))
            }
            .onAppear { library.undoManager = undoManager }
            .onChange(of: undoManager) { library.undoManager = undoManager }
    }

    private func title(_ count: Int) -> String {
        if count == 1, let photo = library.photosPendingRemoval.first {
            return "Remove “\(library.displayName(of: photo))” from Proof?"
        }
        return "Remove \(count) photos from Proof?"
    }

    private func message(_ count: Int, canDelete: Bool) -> String {
        let them = count == 1 ? "it" : "them"
        let edits = count == 1 ? "Its edit and rating" : "Their edits and ratings"
        #if os(macOS)
        let removed = "\(edits) are moved to the Trash."
        #else
        let removed = "\(edits) are deleted."
        #endif
        guard canDelete else { return removed }
        return "\(removed) Remove from Proof leaves \(them) in Photos. Delete from Photos also deletes \(them) there."
    }
}
