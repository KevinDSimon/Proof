import ProofKit
import ProofUI
import SwiftUI

/// The Looks sheet, where editing on iPhone starts (decision 0067, #454), as the Mac's Looks card:
/// Simulations or LUTs at the top, opening on LUTs for a photo with a LUT. Simulations shows the
/// stocks as previews of the photo, with a black-and-white stock its color filters (decision 0074);
/// LUTs shows the person's LUT library and Strength. Exposure is under Light, Temperature under
/// Color and the film's grain under Finish, each in one place as on the Mac.
struct PhoneLookControls: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The half shown, chosen for each photo when its edit is read; `nil` until then. The sheet
    /// keeps it, so adding looks from its "•••" menu can show them.
    @Binding var source: LookSource?

    var body: some View {
        let shown = source ?? .simulations
        VStack(alignment: .leading, spacing: 14) {
            Picker("Looks", selection: Binding(get: { shown }, set: { source = $0 })) {
                ForEach(LookSource.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .segmentedPicker()
            .labelsHidden()
            switch shown {
            case .simulations:
                PhoneFilmStrip(library: library, renderer: renderer)
                if library.selectedEdit?.recipe.film?.takesFilters == true {
                    FilmFilterPicker(library: library)
                }
            case .luts:
                LookSection(library: library, isCard: false, layout: .rows)
            }
        }
        // Chosen once the photo's edit is read, so choosing a LUT or a stock doesn't switch halves.
        .onChange(of: openedEdit, initial: true) {
            source = library.selectedEdit.map { LookSource.opening(for: $0.recipe) }
        }
    }

    /// The photo in Edit, once its edit has been read.
    private var openedEdit: PhotoReference? {
        library.selectedEdit == nil ? nil : library.browse.selectedPhoto
    }
}

/// A row of stocks for each group, Color, Cine, Slide and Black & White, under its heading and
/// scrolling sideways, as the LUTs are in rows by folder (#457). None comes first in the first row.
private struct PhoneFilmStrip: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(FilmStock.Group.shown, id: \.self) { group in
                PreviewRow(group.title, selection: chosen) {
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
        RowTile(title: stock?.name ?? "None", image: library.filmPreviews.images[stock],
                isSelected: stock == chosen, titleLines: 2) { choose(stock) }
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
