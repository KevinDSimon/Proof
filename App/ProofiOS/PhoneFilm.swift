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
    /// The half shown, chosen for each photo when its edit is read; `nil` until then.
    @State private var source: LookSource?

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
                LookSection(library: library, isCard: false)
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
