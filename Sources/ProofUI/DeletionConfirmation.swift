import ProofKit
import SwiftUI

/// What Delete Photo…'s confirmation asks about, and how it says so (decision 0097).
public struct PendingDeletion: Equatable, Sendable {
    /// Every photo that will be deleted, including those hidden in collapsed stacks.
    public var photos: [PhotoReference]
    /// The first photo's name, shown when it is the only one.
    public var name: String
    /// How many of `photos` are hidden in collapsed stacks.
    public var hiddenCount: Int
    /// How many virtual copies go with them.
    public var copyCount: Int
    /// The folders with no Trash, whose photos are deleted for good.
    public var permanentFolders: Set<FileReference>

    var title: String {
        photos.count == 1 ? "Delete “\(name)”?" : "Delete \(photos.count) photos?"
    }

    var message: String {
        let isOne = photos.count == 1
        var parts: [String] = []
        if hiddenCount > 0 {
            parts.append(hiddenCount == 1 ? "This includes 1 photo hidden in a collapsed stack."
                         : "This includes \(hiddenCount) photos hidden in collapsed stacks.")
        }
        let copies = copyCount == 1 ? "1 virtual copy" : "\(copyCount) virtual copies"
        let companions = switch (isOne, copyCount) {
        case (true, 0): "Its edit and rating go with it."
        case (true, _): "Its edit, rating and \(copies) go with it."
        case (false, 0): "Their edits and ratings go with them."
        case (false, _): "Their edits, ratings and \(copies) go with them."
        }
        parts.append(companions)
        let permanent = photos.count { permanentFolders.contains($0.folder) }
        switch permanent {
        case 0:
            parts.append("The files move to \(Self.trashName).")
        case photos.count:
            parts.append(isOne ? "It will be deleted permanently and can't be recovered."
                         : "They will be deleted permanently and can't be recovered.")
        default:
            parts.append("\(permanent) of them will be deleted permanently and can't be recovered, because their folder has no Trash. The others move to \(Self.trashName).")
        }
        return parts.joined(separator: " ")
    }

    /// What Proof says when photos, or sidecars of deleted photos, are still there; `nil` when none are.
    static func failureMessage(_ failures: [(name: String, reason: String)], sidecarsLeft: [String]) -> String? {
        var parts: [String] = []
        if let first = failures.first {
            parts.append(failures.count == 1 ? "“\(first.name)” couldn't be deleted. (\(first.reason))"
                         : "\(failures.count) photos couldn't be deleted, starting with “\(first.name)”. (\(first.reason))")
        }
        if let first = sidecarsLeft.first {
            parts.append(sidecarsLeft.count == 1 ? "The photo was deleted, but its file “\(first)” couldn't be."
                         : "\(sidecarsLeft.count) edit and rating files of deleted photos couldn't be deleted, starting with “\(first)”.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    #if os(macOS)
    static let trashName = "the Trash"
    #else
    static let trashName = "Recently Deleted in the Files app"
    #endif
}

public extension View {
    /// Delete Photo…'s question. Delete is never the default button.
    func deletionConfirmation(_ library: Library) -> some View {
        modifier(DeletionConfirmation(library: library))
    }
}

private struct DeletionConfirmation: ViewModifier {
    @Bindable var library: Library

    func body(content: Content) -> some View {
        content
            .confirmationDialog(library.pendingDeletion?.title ?? "", isPresented: $library.isConfirmingDeletion,
                                titleVisibility: .visible, presenting: library.pendingDeletion) { _ in
                Button("Delete", role: .destructive) { library.deletePendingPhotos() }
            } message: { pending in
                Text(pending.message)
            }
    }
}
