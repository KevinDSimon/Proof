import ProofKit
import ProofUI
import SwiftUI

/// The Black & White switch at the top of the iPhone Color sheet (#302), with the filter swatches
/// under it while on, as in the Mac's Color section (decision 0079). It comes first because it
/// changes what the controls below it do. With a color stock it switches to the black-and-white
/// stock closest in speed, and back.
struct PhoneBlackAndWhiteRow: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        let isOn = library.selectedEdit?.recipe.isBlackAndWhite ?? false
        VStack(alignment: .leading, spacing: GroupedStyle.sheetRowSpacing) {
            // The sheet has no card switches; this turns on the film or Basic, as a slider does.
            Toggle("Black & White", isOn: Binding(
                get: { isOn },
                set: { library.setBlackAndWhite($0, with: renderer) }))
                // Switches are one of the small marks of state the highlight is for (decision 0041).
                .tint(.highlight)
            if isOn {
                BlackAndWhiteFilterPicker(library: library)
            }
        }
    }
}

/// The color profile the photo is decoded with, as a full-width menu under its group's heading,
/// like the white balance's: Embedded or Apple where the photo offers both, otherwise the name of
/// the one it has.
struct PhoneProfileRow: View {
    let library: Library

    var body: some View {
        let edit = library.selectedEdit
        Group {
            if let edit, let profiles = edit.profiles, profiles.offersChoice {
                Menu {
                    Picker("Camera Profile", selection: Binding(
                        get: { edit.recipe.profile },
                        set: { profile in library.changeEdit { $0.profile = profile } })) {
                        ForEach(CameraProfile.allCases, id: \.self) { Text(profiles.label(for: $0)).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    PhoneMenuLabel(title: profiles.label(for: edit.recipe.profile))
                }
                .phoneMenuStyle()
                .accessibilityLabel("Camera Profile")
                .accessibilityValue(profiles.label(for: edit.recipe.profile))
                .accessibilityHint("The color profile that sets the photo's starting colors")
            } else {
                Text(edit.flatMap { edit in edit.profiles.map { $0.label(for: edit.recipe.profile) } } ?? " ")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .accessibilityLabel("Camera Profile")
            }
        }
        // Keeps its height while the profiles are read, so the groups below don't move.
        .frame(minHeight: 34)
    }
}

/// A full-width menu's label, laid out as the Looks sheet's folder menu (`PopUpMenu`): its
/// value at the leading edge and the system's up-and-down chevron at the trailing edge, inside
/// the button.
struct PhoneMenuLabel: View {
    let title: String

    var body: some View {
        HStack {
            Text(title)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
                .imageScale(.small)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }
}

extension View {
    /// A menu in a tool sheet: a full-width bordered button at the system size, as the Looks
    /// sheet's folder menu is, so its value sits in the button under the group's heading rather
    /// than at the far end of a row from its name.
    func phoneMenuStyle() -> some View {
        buttonStyle(.bordered)
            .frame(maxWidth: .infinity)
    }
}

/// The eight color ranges of Selective Color as dots in a row, the chosen one ringed, as Proof
/// marks a selection. The Mac's card also has a graph of the photo's hues; on the phone the dots
/// alone choose the range.
struct PhoneColorRangePicker: View {
    let library: Library
    @Binding var selected: ColorRange

    var body: some View {
        let selective = library.selectedEdit?.recipe.selectiveColor ?? SelectiveColor()
        HStack(spacing: 0) {
            ForEach(ColorRange.allCases, id: \.self) { range in
                Button { selected = range } label: {
                    Circle()
                        .fill(SelectiveColorCard.color(hue: range.hue))
                        .frame(width: 22, height: 22)
                        .padding(4)
                        .overlay {
                            if range == selected {
                                Circle().strokeBorder(.white, lineWidth: 2)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(range.title)
                .accessibilityValue(selective[range].isNeutral ? "" : "Changed")
                .accessibilityAddTraits(range == selected ? .isSelected : [])
            }
        }
    }
}
