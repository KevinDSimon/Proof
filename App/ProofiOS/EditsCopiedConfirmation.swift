import ProofUI
import SwiftUI

/// Copy Edits changes nothing on screen, so each copy is confirmed with a success haptic, and
/// VoiceOver says "Edits Copied" (#331).
struct EditsCopiedConfirmation: ViewModifier {
    let library: Library

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.success, trigger: library.editsCopiedCount)
            .onChange(of: library.editsCopiedCount) {
                AccessibilityNotification.Announcement("Edits Copied").post()
            }
    }
}
