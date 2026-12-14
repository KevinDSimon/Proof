import ProofKit
import ProofUI
import SwiftUI

/// The Looks sheet, where editing on iPhone starts (decision 0067, #454), as the Mac's Looks card:
/// the stocks as previews of the photo. A black-and-white stock's color filters are in the Color
/// sheet (decision 0079). LUTs can't be chosen since #467 (decision 0078); an edit saved with one shows its name,
/// Remove and Strength above the stocks. A chosen film with a Character shows an adjust
/// mark, and a second tap pushes the film's page, with Character, Grain, Halation and Softness
/// (#576). Exposure is under Light and Temperature under Color, each in one place.
struct PhoneLookControls: View {
    let library: Library
    let renderer: RAWRenderer?
    /// Pushes the chosen film's page.
    let openFilm: () -> Void

    var body: some View {
        let recipe = library.selectedEdit?.recipe
        VStack(alignment: .leading, spacing: GroupedStyle.sheetGroupSpacing) {
            // Above the groups of stocks, which run past the sheet's height, so it shows.
            if recipe?.offersLook == true {
                SavedLUTControls(library: library)
            }
            PhoneFilmStrip(library: library, renderer: renderer, openFilm: openFilm)
        }
    }
}

/// The stocks of each group, Color, Cine, Slide and Black & White, in a grid under its heading
/// (#467). None comes first in the first group.
private struct PhoneFilmStrip: View {
    let library: Library
    let renderer: RAWRenderer?
    let openFilm: () -> Void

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
                openFilm()
            } else {
                choose(stock)
            }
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

/// The chosen film's page in the Looks panel (#576), pushed by a second tap on its tile and
/// titled with the stock's name, with a back button to the films: Character, then the film's own
/// Grain, Halation and Softness, as under the films in the Mac's Looks card. It goes back to the
/// films once the photo has no film to adjust, as after Undo.
struct PhoneFilmPage: View {
    let library: Library
    let back: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: GroupedStyle.sheetRowSpacing) {
                FilmCharacterControls(library: library)
            }
            .padding(.horizontal, GroupedStyle.sheetMargin)
            .padding(.top, 8)
            .padding(.bottom, GroupedStyle.sheetMargin)
            .disabled(library.selectedEdit == nil)
        }
        // The grabber's height, then the page's bar; the sliders fade under both.
        .safeAreaBar(edge: .top) { bar }
        .softTopScrollEdge()
        .onChange(of: library.offersCharacterAdjustment) { _, offers in
            if !offers { back() }
        }
    }

    /// The back button and the stock's name, as a navigation bar has them.
    private var bar: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: PhoneToolPanel.grabberHeight)
            ZStack {
                Text(library.selectedEdit?.recipe.film?.stock.name ?? "Film")
                    .font(.headline)
                    .lineLimit(1)
                    .padding(.horizontal, 64)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Button(action: back) {
                        Image(systemName: "chevron.backward")
                            .frame(width: 20, height: 20)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Films")
                    Spacer()
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }
}

extension Library {
    /// Whether the chosen film is on and has a Character to adjust.
    var offersCharacterAdjustment: Bool {
        selectedEdit?.recipe.offersFilmCharacter == true && isOn(.film)
    }
}
