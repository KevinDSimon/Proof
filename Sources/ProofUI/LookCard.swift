import ProofKit
import SwiftUI

/// The Look card, first in the Mac and iPad inspector (#443): the photo's starting look, a film
/// simulation or one of the person's own LUTs, never both, since one on the other grades the
/// photo twice. A segmented control at its top shows Simulations or LUTs, opening on LUTs for a
/// photo with a look. The controls that only mean something with the look chosen stay here: a
/// black-and-white stock's color filter and a LUT's Strength. Exposure and Auto exposure are in
/// Basic, and the film's own grain and halation in Effects, where they are with or without a film.
///
/// The switch shows once the shown half has a choice, and compares the photo with and without it.
/// Reset removes the film and the look. An edit saved with both shows each in its half.
struct LookCard: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The half shown, chosen for each photo when its edit is read; `nil` until then.
    @State private var source: LookSource?

    var body: some View {
        let recipe = library.selectedEdit?.recipe
        let shown = source ?? .simulations
        let group: AdjustmentGroup? = switch shown {
        case .simulations: recipe?.film == nil ? nil : .film
        case .luts: recipe?.look == nil ? nil : .look
        }
        InspectorCard(title: "Look", isOn: group.map { library.isOnBinding($0) },
                      canReset: recipe?.film != nil || recipe?.look != nil,
                      reset: {
                          library.changeEdit(label: "Reset Look") {
                              $0.chooseFilm(nil)
                              $0.look = nil
                          }
                      }) {
            Picker("Look", selection: Binding(get: { shown }, set: { source = $0 })) {
                ForEach(LookSource.allCases, id: \.self) { source in
                    Text(source.title).tag(source)
                }
            }
            .segmentedPicker()
            .labelsHidden()
            .buttonSizing(.flexible)
            .frame(maxWidth: .infinity)
            switch shown {
            case .simulations: FilmPicker(library: library, renderer: renderer)
            case .luts: LookSection(library: library, isCard: false)
            }
        }
        .disabled(library.selectedEdit == nil)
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

/// The Look card's Simulations: the stocks the film stage simulates as previews of the photo,
/// None first (decision 0067). A segmented control above the previews shows one group of stocks at
/// a time, so only that group's previews are made; it is left out while only one group has stocks.
/// Choosing a stock switches the film on, so the choice shows, and takes the stock's current
/// version; the stock already chosen keeps the version it was saved with. A stock chosen for a photo
/// without a film, or with one still at Exposure 0, turns Auto exposure on (decision 0068). With a black-and-white stock, the
/// color filters show below the previews (decision 0074). On iPhone the Film sheet takes its place.
struct FilmPicker: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The group of stocks shown; `nil` shows the chosen stock's. Back to `nil` for each photo.
    @State private var chosenGroup: FilmStock.Group?
    @FocusState private var isGridFocused: Bool

    var body: some View {
        let film = library.selectedEdit?.recipe.film
        VStack(alignment: .leading, spacing: 12) {
            if FilmStock.Group.shown.count > 1 {
                Picker("Film Group", selection: Binding(get: { group }, set: { chosenGroup = $0 })) {
                    ForEach(FilmStock.Group.shown, id: \.self) { group in
                        // A segmented control is never narrower than its labels. With "Black &
                        // White" it needed 271 points, more than the card has at the inspector's
                        // narrowest, and every card was pushed past the column's edges (#425).
                        // The control reads its segments' strings, so VoiceOver says "B&W" too.
                        Text(group == .blackAndWhite ? "B&W" : group.title).tag(group)
                    }
                }
                .segmentedPicker()
                .labelsHidden()
                // Flexible segments span the row, as the Curve card's channel picker does.
                .buttonSizing(.flexible)
                .frame(maxWidth: .infinity)
            }
            grid
            if film?.takesFilters == true {
                FilmFilterPicker(library: library)
            }
        }
        .onChange(of: library.browse.selectedPhoto) { chosenGroup = nil }
        .task(id: previewTarget) {
            guard let previewTarget else { return }
            library.filmPreviews.makePreviews(of: previewTarget)
        }
    }

    /// None and the shown group's stocks, as the Looks grid shows looks. With the grid focused,
    /// the arrow keys move between tiles and choose as they go.
    private var grid: some View {
        LazyVGrid(columns: PreviewTile.gridColumns, spacing: PreviewTile.spacing) {
            ForEach(shownStocks, id: \.self) { stock in
                PreviewTile(title: stock?.name ?? "None", image: library.filmPreviews.images[stock],
                            isSelected: stock == chosen, titleLines: 2) {
                    isGridFocused = true
                    choose(stock)
                }
                .help(stock.map { "The photo printed as \($0.name)" } ?? "The photo without a film")
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isGridFocused)
        .onKeyPress(.rightArrow) { step(by: 1) }
        .onKeyPress(.leftArrow) { step(by: -1) }
        .onKeyPress(.downArrow) { step(by: PreviewTile.columns) }
        .onKeyPress(.upArrow) { step(by: -PreviewTile.columns) }
    }

    private var group: FilmStock.Group {
        chosenGroup ?? chosen?.group ?? FilmStock.Group.shown.first ?? .color
    }

    private var shownStocks: [FilmStock?] { [nil] + group.stocks.map(Optional.some) }

    private var chosen: FilmStock? { library.selectedEdit?.recipe.film?.stock }

    private func choose(_ stock: FilmStock?) {
        library.chooseFilm(stock, with: renderer)
    }

    /// Chooses the tile `offset` from the chosen one, staying put at either end.
    private func step(by offset: Int) -> KeyPress.Result {
        let stocks = shownStocks
        let index = (stocks.firstIndex(of: chosen) ?? 0) + offset
        if stocks.indices.contains(index) { choose(stocks[index]) }
        return .handled
    }

    private var previewTarget: FilmPreviewTarget? {
        guard let photo = library.browse.selectedPhoto, let url = library.selectedPhotoURL,
              let recipe = library.selectedEdit?.recipe else { return nil }
        return FilmPreviewTarget(url: url, recipe: recipe, isDownloading: library.downloadingPhotos.contains(photo),
                                 stocks: group.stocks)
    }
}

/// Exposure, in Basic, and on iPhone on the Film sheet and under Light: one setting.
struct ExposureSlider: View {
    let library: Library

    var body: some View {
        let keyPath = InspectorSegment.exposure
        AdjustmentSlider(
            title: "Exposure",
            value: Binding(get: { library.selectedEdit?.recipe[keyPath: keyPath] ?? 0 },
                           set: { value in library.changeEdit { $0[keyPath: keyPath] = value } }),
            range: -5...5, fineStep: 0.01, step: 0.1, coarseStep: 1, fractionDigits: 2,
            showsSign: true, unit: "stops", track: AdjustmentSlider.exposureTrack,
            reset: { library.changeEdit { $0[keyPath: keyPath] = 0 } },
            isAdjusting: { library.isAdjusting = $0 })
    }
}

/// Auto exposure, below Exposure in Basic (decision 0068): a switch on the card's trailing edge,
/// lined up with the cards' own, and with Auto on, how it meters. Moving Exposure turns it off and
/// keeps the value moved to. When Camera can't match the photo, a line below the menu says why
/// (decision 0072).
struct AutoExposureControls: View {
    let library: Library
    let renderer: RAWRenderer?

    private var metering: Metering? { library.selectedEdit?.recipe.basic.metering }

    var body: some View {
        HStack {
            Text("Auto Exposure")
                .inspectorLabelStyle()
                .accessibilityHidden(true)
            Spacer()
            if library.isMetering {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Metering")
            }
            Toggle("Auto Exposure", isOn: Binding(get: { metering != nil || library.isMetering },
                                                  set: { library.setAutoExposure($0, with: renderer) }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                // The highlight, as the cards' own switches are.
                .tint(.highlight)
                .labelsHidden()
                .disabled(renderer == nil || library.isAutoAdjusting)
        }
        .help("Sets Exposure so the middle tones reach the film at middle gray. Moving Exposure turns it off.")
        if let metering {
            PopUpMenu(title: metering.title, items: Metering.allCases.map { choice in
                .action(choice.title, isChecked: choice == metering) {
                    guard let renderer, choice != metering else { return }
                    library.chooseMetering(choice, with: renderer)
                }
            })
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Metering")
            .help(metering.summary)
            .disabled(renderer == nil || library.isAutoAdjusting)
            if let refusal = library.cameraMatchRefusal {
                Text(refusal.message)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// How much of the stock's own grain or halation the film forms, 100% to start (decision 0066).
/// In the Effects card in place of its own sliders, while the film forms it (#443).
struct FilmAmountSlider: View {
    let library: Library
    let title: String
    let keyPath: WritableKeyPath<Film, Double?>
    let help: String

    var body: some View {
        AdjustmentSlider(
            title: title,
            spokenTitle: "Film \(title)",
            value: Binding(get: { library.selectedEdit?.recipe.film?[keyPath: keyPath] ?? 100 },
                           set: { value in library.changeEdit { $0.film?[keyPath: keyPath] = value } }),
            range: Film.amountRange, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0, unit: "percent",
            reset: { library.changeEdit { $0.film?[keyPath: keyPath] = 100 } },
            isAdjusting: { library.isAdjusting = $0 })
            .help(help)
    }
}
