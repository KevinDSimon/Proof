import ProofKit
import ProofUI
import SwiftUI

/// The Looks sheet, where editing on iPhone starts (decision 0067, #454), as the Mac's Looks card:
/// the stocks as previews of the photo. A black-and-white stock's color filters are in the Color
/// sheet (decision 0079). LUTs can't be chosen since #467 (decision 0078); an edit saved with one shows its name,
/// Remove and Strength above the stocks. The film's Character is in the tab bar's accessory
/// (`PhoneFilmCharacterAccessory`), so it stays in reach as the stocks scroll. Exposure is under Light, Temperature under Color and the
/// film's grain under Finish, each in one place as on the Mac.
struct PhoneLookControls: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        let recipe = library.selectedEdit?.recipe
        VStack(alignment: .leading, spacing: GroupedStyle.groupSpacing) {
            // Above the groups of stocks, which run past the sheet's height, so it shows.
            if recipe?.offersLook == true {
                SavedLUTControls(library: library)
            }
            PhoneFilmStrip(library: library, renderer: renderer)
        }
    }
}

/// The stocks of each group, Color, Cine, Slide and Black & White, in a grid under its heading
/// (#467). None comes first in the first group.
private struct PhoneFilmStrip: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        VStack(alignment: .leading, spacing: GroupedStyle.groupSpacing) {
            ForEach(FilmStock.Group.shown, id: \.self) { group in
                PreviewSection(group.title) {
                    if group == FilmStock.Group.shown.first {
                        tile(nil)
                    }
                    ForEach(group.stocks, id: \.self) { stock in
                        tile(stock)
                    }
                }
            }
        }
        .task(id: previewTarget) {
            guard let previewTarget else { return }
            library.filmPreviews.makePreviews(of: previewTarget)
        }
    }

    private func tile(_ stock: FilmStock?) -> some View {
        SectionTile(title: stock?.name ?? "None", image: library.filmPreviews.images[stock],
                    isSelected: stock == chosen) { choose(stock) }
            // The sheet scrolls to the chosen stock when it opens.
            .id(stock)
    }

    private var chosen: FilmStock? { library.selectedEdit?.recipe.film?.stock }

    /// The sheet has no card switches, so choosing a stock turns Film on, as the Mac's card does.
    /// Choosing a stock meters the photo and removes a LUT, as on the Mac (decisions 0068 and 0076).
    private func choose(_ stock: FilmStock?) {
        library.chooseFilm(stock, with: renderer)
    }

    private var previewTarget: FilmPreviewTarget? {
        guard let photo = library.browse.selectedPhoto, let url = library.selectedPhotoURL,
              let recipe = library.selectedEdit?.recipe else { return nil }
        return FilmPreviewTarget(url: url, recipe: recipe, isDownloading: library.downloadingPhotos.contains(photo))
    }
}

/// The film's Character in the tab bar's accessory on the Looks tab (#488). When the tab bar
/// shrinks as the stocks scroll and the accessory sits inline beside it, there is no room for a
/// slider, so it shows the value, "Character 70%", as a button that opens the slider in a popover
/// above it, as Music's inline player opens the player. The slider returns as the bar grows back.
struct PhoneFilmCharacterAccessory: View {
    let library: Library
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var showsSlider = false

    var body: some View {
        if placement == .inline {
            let percent = Int((library.selectedEdit?.recipe.film?.renderedCharacter ?? 100).rounded())
            Button { showsSlider = true } label: {
                Text("Character \(percent)%")
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Film Character")
            .accessibilityValue("\(percent) percent")
            .accessibilityHint("Shows the slider")
            .popover(isPresented: $showsSlider, arrowEdge: .bottom) {
                FilmCharacterSlider(library: library)
                    .frame(width: 280)
                    .padding()
                    // A popover, not a sheet, so the photo stays in view while it changes.
                    .presentationCompactAdaptation(.popover)
            }
        } else {
            FilmCharacterSlider(library: library, isInline: true)
                .padding(.horizontal, 16)
        }
    }
}
