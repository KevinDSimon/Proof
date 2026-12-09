import ProofKit
import SwiftUI

/// Create Virtual Copy and, for a copy, what can be done with it (decision 0091), in the Photo
/// menu and the right-click menus. They act on `photo` alone, whatever else is selected.
/// Make This the Original is on the Mac only (#538).
public struct VirtualCopyMenuItems: View {
    let library: Library
    let photo: PhotoReference?
    /// ⌘', as in Lightroom, for the menu bar's.
    let shortcut: KeyboardShortcut?

    public init(library: Library, photo: PhotoReference?, shortcut: KeyboardShortcut? = nil) {
        self.library = library
        self.photo = photo
        self.shortcut = shortcut
    }

    public var body: some View {
        Button("Create Virtual Copy") { library.createVirtualCopy(of: photo) }
            .keyboardShortcut(shortcut)
            .disabled(!library.canCreateVirtualCopy(of: photo))
        if let photo, photo.copy != nil {
            Button("Rename Copy…") { library.requestRenameCopy(photo) }
                .disabled(library.isCropping)
            #if os(macOS)
            Button("Make This the Original") { library.makeOriginal(photo) }
                .disabled(library.isCropping)
            #endif
            Button("Delete Copy…", role: .destructive) { library.requestDeleteCopy(photo) }
                .disabled(library.isCropping)
        }
    }
}

public extension View {
    /// Delete Copy's confirmation, and Rename Copy's name field.
    func virtualCopyDialogs(_ library: Library) -> some View {
        modifier(VirtualCopyDialogs(library: library))
    }
}

private struct VirtualCopyDialogs: ViewModifier {
    @Bindable var library: Library
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .confirmationDialog(deleteTitle, isPresented: $library.isConfirmingCopyDeletion, titleVisibility: .visible) {
                Button("Delete Copy", role: .destructive) { library.deletePendingCopy() }
            } message: {
                Text("Only this version's edit, rating and flag are removed. The original photo and its other versions stay as they are.")
            }
            .alert("Rename Copy", isPresented: Binding(get: { library.copyBeingRenamed != nil },
                                                       set: { if !$0 { library.copyBeingRenamed = nil } })) {
                TextField("Name", text: $name, prompt: Text(generatedName))
                // Return chooses it on the Mac. iOS would fill a default button with the highlight
                // color, which marks only small state (decision 0041).
                Button("Rename") {
                    if let photo = library.copyBeingRenamed { library.renameCopy(photo, to: name) }
                }
                #if os(macOS)
                .keyboardShortcut(.defaultAction)
                #endif
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Leave the name empty to name the copy after its film.")
            }
            .onChange(of: library.copyBeingRenamed) { _, photo in
                if let photo { name = library.givenName(of: photo) }
            }
    }

    private var deleteTitle: String {
        guard let photo = library.copyPendingDeletion else { return "Delete this copy?" }
        return "Delete “\(library.displayName(of: photo))”?"
    }

    /// The name the copy has without one given, shown in the empty field.
    private var generatedName: String {
        guard let photo = library.copyBeingRenamed else { return "" }
        return library.generatedCopyName(of: photo) ?? ""
    }
}
