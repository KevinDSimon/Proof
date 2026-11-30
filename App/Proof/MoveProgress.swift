import SwiftUI
import ProofUI

/// Move to Folder…'s sheet (decision 0062): a bar while the photos are written to the folder, then
/// how many moved, which were skipped or failed, and the offer to delete the moved photos from
/// Photos, which the system confirms. It stays until the move ends, as the export sheet does.
struct MoveProgressView: View {
    let library: Library
    let moving: Library.Moving

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if moving.result == nil {
                Text(moving.total == 1 ? "Moving 1 Photo to “\(moving.folderName)”" : "Moving \(moving.total) Photos to “\(moving.folderName)”")
                    .font(.headline)
                ProgressView(value: moving.fractionDone)
                    .progressViewStyle(.linear)
                Text("Photos may need to download the originals from iCloud.")
                    .foregroundStyle(.secondary)
            } else {
                Label(summary, systemImage: notMoved.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.headline)
                if !moving.skippedNames.isEmpty {
                    list(moving.skippedNames.count == 1
                         ? "1 photo wasn't moved because a file with its name is in the folder:"
                         : "\(moving.skippedNames.count) photos weren't moved because files with their names are in the folder:",
                         moving.skippedNames)
                }
                if !moving.failedNames.isEmpty {
                    list(moving.failedNames.count == 1
                         ? "1 photo couldn't be copied from Photos:"
                         : "\(moving.failedNames.count) photos couldn't be copied from Photos:",
                         moving.failedNames)
                }
                if !notMoved.isEmpty {
                    Text("Photos that weren't moved stay in Proof.")
                        .foregroundStyle(.secondary)
                }
                if moving.movedCount > 0 {
                    Text(moving.movedCount == 1
                         ? "The photo is still in Photos. Delete it there to keep only the copy in the folder."
                         : "The photos are still in Photos. Delete them there to keep only the copies in the folder.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    if moving.movedCount > 0 {
                        Button("Keep in Photos") { library.moving = nil }
                            .keyboardShortcut(.cancelAction)
                        Button("Delete from Photos…", role: .destructive) { library.deleteMovedPhotosFromLibrary() }
                    } else {
                        Button("Done") { library.moving = nil }
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 380)
        .interactiveDismissDisabled(moving.result == nil)
    }

    private var notMoved: [String] { moving.skippedNames + moving.failedNames }

    private var summary: String {
        let count = moving.movedCount
        return count == 1 ? "Moved 1 Photo to “\(moving.folderName)”" : "Moved \(count) Photos to “\(moving.folderName)”"
    }

    private func list(_ title: String, _ names: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(names, id: \.self) { Text($0).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 100)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
