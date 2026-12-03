import ProofKit
import SwiftUI

/// The Film card, the inspector's Film segment (decision 0067): the stocks the film stage
/// simulates as previews of the photo, None first, then Exposure, and with a film chosen, how much
/// of the stock's own grain and halation it forms, 100% to start (decision 0066). A segmented
/// control above the previews shows one group of stocks at a time, so only that group's previews
/// are made; it is left out while only one group has stocks. Choosing a stock switches the card
/// on, so the choice shows, and takes the stock's current version; the stock already chosen
/// keeps the version it was saved with. On iPhone the Film sheet takes its place.
///
/// Below Exposure, a switch for Auto exposure and, while it is on, its Metering menu (decision
/// 0068). A stock chosen while Exposure is still 0 turns it on. When Camera can't match the photo, a
/// line below the menu says why (decision 0072).
///
/// The film's Grain and Halation replace the Effects card's while a film is chosen. With a
/// black-and-white stock, the color filters show below the previews (decision 0074); color and
/// slide stocks take none, so they're hidden for them.
struct FilmCard: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The group of stocks shown; `nil` shows the chosen stock's. Back to `nil` for each photo.
    @State private var chosenGroup: FilmStock.Group?
    @FocusState private var isGridFocused: Bool

    var body: some View {
        let film = library.selectedEdit?.recipe.film
        // The switch shows once a film is chosen: before, it has nothing to compare, and switched
        // off it would hide the picker the segment is for.
        InspectorCard(title: AdjustmentGroup.film.title, isOn: film == nil ? nil : library.isOnBinding(.film),
                      canReset: film != nil || exposure != 0,
                      reset: {
                          library.changeEdit(label: "Reset Film") {
                              $0.film = nil
                              $0[keyPath: InspectorSegment.exposure] = 0
                          }
                      }) {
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
            ExposureSlider(library: library)
            autoExposure
            if film?.formsGrain == true {
                amountSlider("Grain", \.grain, help: "How much of the stock's own grain the film forms")
            }
            if film?.formsHalation == true {
                amountSlider("Halation", \.halation,
                             help: "How much light the film spreads around bright areas: the stock's own halation and scatter")
            }
        }
        .disabled(library.selectedEdit == nil)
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

    private var exposure: Double { library.selectedEdit?.recipe[keyPath: InspectorSegment.exposure] ?? 0 }

    private func choose(_ stock: FilmStock?) {
        library.chooseFilm(stock, with: renderer)
    }

    private var metering: Metering? { library.selectedEdit?.recipe.basic.metering }

    /// The Auto switch on the card's trailing edge, lined up with the cards' own, and with Auto
    /// on, how it meters. Moving Exposure turns it off and keeps the value moved to.
    @ViewBuilder private var autoExposure: some View {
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

    private func amountSlider(_ title: String, _ keyPath: WritableKeyPath<Film, Double?>, help: String) -> some View {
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

/// Exposure, in the Film card and in Basic: one setting, so the two always show the same value.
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
