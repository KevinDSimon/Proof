import ProofKit
import ProofUI
import SwiftUI

/// The Looks sheet, where editing on iPhone starts (decision 0067, #454), as the Mac's Looks card:
/// the stocks as previews of the photo. A black-and-white stock's color filters are in the Color
/// sheet (decision 0079). LUTs can't be chosen since #467 (decision 0078); an edit saved with one shows its name,
/// Remove and Strength above the stocks. A chosen film with a Character shows an adjust
/// mark, and a second tap opens its slider in a popover (#509). Exposure is under
/// Light, Temperature under Color and the film's grain under Finish, each in one place.
struct PhoneLookControls: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        let recipe = library.selectedEdit?.recipe
        VStack(alignment: .leading, spacing: GroupedStyle.sheetGroupSpacing) {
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
    /// Whether the chosen film's Character popover is open.
    @State private var showsCharacter = false

    var body: some View {
        VStack(alignment: .leading, spacing: GroupedStyle.sheetGroupSpacing) {
            ForEach(FilmStock.Group.shown, id: \.self) { group in
                let stocks: [FilmStock?] = (group == FilmStock.Group.shown.first ? [nil] : [])
                    + group.stocks.map(Optional.some)
                PreviewSection(group.title, items: stocks) { tile($0) }
            }
        }
        .task(id: previewTarget) {
            guard let previewTarget else { return }
            library.filmPreviews.makePreviews(of: previewTarget, with: renderer) { [library] in
                library.selectedPhotoURL == previewTarget.url
            }
        }
    }

    private func tile(_ stock: FilmStock?) -> some View {
        let isAdjustable = stock != nil && stock == chosen && library.offersCharacterAdjustment
        return SectionTile(title: stock?.name ?? "None", image: library.filmPreviews.images[stock],
                           isSelected: stock == chosen, adjustName: isAdjustable ? "Film Character" : nil) {
            if isAdjustable {
                showsCharacter = true
            } else {
                choose(stock)
            }
        }
            // Below the film where there is room, so the photo above stays clear to judge by.
            .popover(isPresented: Binding(get: { showsCharacter && isAdjustable },
                                          set: { showsCharacter = $0 }),
                     arrowEdge: .top) {
                FilmCharacterSlider(library: library)
                    .padding(20)
                    .frame(width: 300)
                    .tint(.white)
                    // A popover on iPhone too, rather than the sheet it would become.
                    .presentationCompactAdaptation(.popover)
            }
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

extension Library {
    /// Whether the chosen film is on and has a Character to adjust.
    var offersCharacterAdjustment: Bool {
        selectedEdit?.recipe.offersFilmCharacter == true && isOn(.film)
    }
}
