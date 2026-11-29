import ProofKit
import SwiftUI

/// The color profile the photo is decoded with, in the Histogram card under the capture
/// settings: a pop-up when the photo offers the camera maker's embedded profile and Apple's,
/// otherwise the name of the one profile it has. Its name sits above it, as the other
/// pop-ups in the inspector have theirs.
public struct ProfileRow: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        let edit = library.selectedEdit
        let profiles = edit?.profiles
        // A JPEG or HEIC has no camera profile to show (#239).
        if edit?.isRAW != false {
            InspectorField("Profile") {
                Group {
                    if let edit, let profiles, profiles.offersChoice {
                        PopUpMenu(title: profiles.label(for: edit.recipe.profile),
                                  items: CameraProfile.allCases.map { profile in
                                      .action(profiles.label(for: profile), isChecked: profile == edit.recipe.profile) {
                                          library.changeEdit { $0.profile = profile }
                                      }
                                  })
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Profile")
                            .help("The color profile that sets the photo's starting colors")
                    } else if let edit, let profiles {
                        Text(profiles.label(for: edit.recipe.profile))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .accessibilityLabel("Profile")
                            .accessibilityValue(profiles.label(for: edit.recipe.profile))
                    }
                }
                // Keeps its height while the profiles are read, so the cards below don't jump.
                .frame(minHeight: 22)
            }
        }
    }
}
