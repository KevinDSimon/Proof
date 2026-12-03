import ProofKit
import ProofUI
import SwiftUI

/// The Film sheet, where editing on iPhone starts (decision 0067): the stocks as previews of the
/// photo, with a black-and-white stock its color filters (decision 0074), then Exposure and
/// Temperature, and with a film chosen, a switch for its grain.
/// Everything else is under Fine-tune.
struct PhoneFilmControls: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PhoneFilmStrip(library: library, renderer: renderer)
            if film?.takesFilters == true {
                FilmFilterPicker(library: library)
            }
            PhoneToolSliders(library: library, tool: .film)
            if film?.formsGrain == true {
                Toggle("Grain", isOn: Binding(
                    get: { (library.selectedEdit?.recipe.film?.grain ?? 0) > 0 },
                    // On brings back the stock's own amount; Fine-tune › Finish sets another.
                    set: { isOn in library.changeEdit { $0.film?.grain = isOn ? 100 : 0 } }))
                    // Switches are one of the small marks of state the highlight is for (decision 0041).
                    .tint(.highlight)
                    .accessibilityHint("The film's own grain")
            }
        }
    }

    private var film: Film? { library.selectedEdit?.recipe.film }
}

/// None and each stock as a small preview of the photo, in a row that scrolls sideways. The
/// chosen one has the filmstrip's outline.
private struct PhoneFilmStrip: View {
    let library: Library
    let renderer: RAWRenderer?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 4) {
                    ForEach([nil] + FilmStock.all.map(Optional.some), id: \.self) { stock in
                        tile(stock)
                            .id(stock)
                    }
                }
            }
            .scrollIndicators(.hidden)
            // To the sheet's edges, so the row reads as one that scrolls.
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .padding(.horizontal, -20)
            .onAppear { proxy.scrollTo(chosen, anchor: .center) }
        }
        .task(id: previewTarget) {
            guard let previewTarget else { return }
            library.filmPreviews.makePreviews(of: previewTarget)
        }
    }

    private func tile(_ stock: FilmStock?) -> some View {
        let isSelected = stock == chosen
        let name = stock?.name ?? "None"
        return VStack(spacing: 4) {
            preview(of: stock)
            Text(name)
                .font(.caption)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2, reservesSpace: true)
                // Shrinks a little rather than cut "Kodak Ultramax 400" or "Kodak Vision3 250D".
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .frame(width: Self.tileWidth)
        }
        .selectionOutline(isSelected, padding: 4)
        .contentShape(Rectangle())
        .onTapGesture { choose(stock) }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose(stock) }
    }

    private func preview(of stock: FilmStock?) -> some View {
        Group {
            if let image = library.filmPreviews.images[stock] {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(.quaternary)
            }
        }
        // Square, so photos of either orientation make an even row.
        .frame(width: Self.tileWidth, height: Self.tileWidth)
        .clipShape(.rect(cornerRadius: SelectionOutline.photoCornerRadius))
    }

    /// Wide enough to judge a film at a glance; four and a bit fit across, so the row shows it scrolls.
    private static let tileWidth: CGFloat = 76

    private var chosen: FilmStock? { library.selectedEdit?.recipe.film?.stock }

    /// The sheet has no card switches, so choosing a stock turns Film on, as the Mac's card does.
    /// The first stock chosen meters the photo, as on the Mac (decision 0068).
    private func choose(_ stock: FilmStock?) {
        library.chooseFilm(stock, with: renderer)
    }

    private var previewTarget: FilmPreviewTarget? {
        guard let photo = library.browse.selectedPhoto, let url = library.selectedPhotoURL,
              let recipe = library.selectedEdit?.recipe else { return nil }
        return FilmPreviewTarget(url: url, recipe: recipe, isDownloading: library.downloadingPhotos.contains(photo))
    }
}
