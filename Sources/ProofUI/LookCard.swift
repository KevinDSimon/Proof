import ProofKit
import SwiftUI

/// The Looks card, first in the Mac and iPad inspector (#443): the film simulations, shown
/// directly. LUTs can't be chosen since #467 (decision 0078); an edit saved with one shows its name,
/// Strength and Remove above the films, until it is removed or a film is chosen. The controls that
/// only mean something with the look chosen stay here: a saved LUT's Strength, and the film's
/// Character with its own Grain, Halation and Softness under the films (#576). Exposure and its
/// metering are in Basic, and a black-and-white stock's color filter in Basic's Color section
/// (decision 0079).
///
/// The switch shows once the photo has a film or a LUT, and compares the photo with and without it.
/// Reset removes the film and the LUT, and with the film its Character.
struct LookCard: View {
    let library: Library
    let renderer: RAWRenderer?

    var body: some View {
        let recipe = library.selectedEdit?.recipe
        // An edit saved with both, from before #443, switches its film; its LUT has Remove.
        let group: AdjustmentGroup? = recipe?.film != nil ? .film : recipe?.look != nil ? .look : nil
        // With nothing chosen the switch is dimmed, as every card's is with nothing to turn off (#473).
        InspectorCard(title: "Looks", isOn: group.map { library.isOnBinding($0) } ?? .constant(true),
                      canSwitch: group != nil,
                      canReset: recipe?.film != nil || recipe?.look != nil,
                      reset: {
                          library.changeEdit(label: "Reset Looks") {
                              $0.chooseFilm(nil)
                              $0.look = nil
                          }
                      }) {
            if recipe?.offersLook == true {
                SavedLUTControls(library: library)
            }
            FilmPicker(library: library, renderer: renderer)
            if recipe?.offersFilmCharacter == true {
                FilmCharacterControls(library: library)
            }
        }
        .disabled(library.selectedEdit == nil)
    }
}

/// The Looks card's Simulations: the stocks the film stage simulates as previews of the photo,
/// None first (decision 0067). A segmented control above the previews shows one group of stocks at
/// a time, so only that group's previews are made; it is left out while only one group has stocks.
/// Choosing a stock switches the film on, so the choice shows, and takes the stock's current
/// version; the stock already chosen keeps the version it was saved with. A stock chosen for a photo
/// without a film, or with one still at Exposure 0, turns Auto exposure on (decision 0068). On iPhone the Looks sheet has a row of stocks in its place.
struct FilmPicker: View {
    let library: Library
    let renderer: RAWRenderer?
    /// The group of stocks shown; `nil` shows the chosen stock's. Back to `nil` for each photo.
    @State private var chosenGroup: FilmStock.Group?
    @FocusState private var isGridFocused: Bool

    var body: some View {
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
        }
        .onChange(of: library.browse.selectedPhoto) { chosenGroup = nil }
        .task(id: previewTarget) {
            guard let previewTarget else { return }
            library.filmPreviews.makePreviews(of: previewTarget, with: renderer) { [library] in
                library.selectedPhotoURL == previewTarget.url
            }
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

/// Exposure, in Basic, and on iPhone under Light: one setting.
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

/// Auto, on Basic's Tone row and in the iPhone's Light sheet (#458). Both forms also set white
/// balance first (#520). With a film chosen and on, it is
/// a menu of the metering patterns: choosing one meters Exposure that way (decision 0068), and the
/// pattern Auto's Exposure was metered with is checked while that Exposure stands. Without a film it
/// is a button that sets white balance and the six Tone sliders, since the patterns only meter Exposure for a film.
public struct AutoMenu<Label: View>: View {
    let library: Library
    let renderer: RAWRenderer?
    let label: Label

    public init(library: Library, renderer: RAWRenderer?, @ViewBuilder label: () -> Label) {
        self.library = library
        self.renderer = renderer
        self.label = label()
    }

    public var body: some View {
        Group {
            if library.selectedEdit?.recipe.film != nil && library.isOn(.film) {
                Menu {
                    ForEach(Metering.allCases, id: \.self) { metering in
                        // A toggle, so the pattern standing has the system's checkmark.
                        Toggle(isOn: Binding(get: { library.selectedEdit?.recipe.basic.metering == metering },
                                             set: { _ in meter(metering) })) {
                            Text(metering.title)
                            Text(metering.summary)
                        }
                    }
                } label: {
                    label
                }
            } else {
                Button {
                    guard let renderer else { return }
                    switchBasicOn()
                    Task { await library.autoTone(with: renderer) }
                } label: {
                    label
                }
            }
        }
        .disabled(renderer == nil || library.selectedEdit == nil || library.isAutoAdjusting)
    }

    private func meter(_ metering: Metering) {
        guard let renderer else { return }
        switchBasicOn()
        library.chooseMetering(metering, with: renderer)
    }

    /// Auto shows its result, as a slider does: the iPhone's sheet has no card switches.
    private func switchBasicOn() {
        if !library.isOn(.basic) { library.setOn(.basic, true) }
    }
}

/// Why Camera couldn't match the photo, under Exposure (decision 0072).
public struct CameraMatchNote: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        if let refusal = library.cameraMatchRefusal {
            Text(refusal.message)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// How much of the stock's own grain, halation or softness the film forms, 100% to start
/// (decision 0066), under Character (#576).
struct FilmAmountSlider: View {
    let library: Library
    let title: String
    let keyPath: WritableKeyPath<Film, Double?>
    var range = Film.amountRange
    /// The value shown for the film, for an amount whose missing value isn't 100 (#564).
    var shown: (Film) -> Double? = { _ in nil }
    let help: String

    var body: some View {
        AdjustmentSlider(
            title: title,
            spokenTitle: "Film \(title)",
            value: Binding(get: { library.selectedEdit?.recipe.film.flatMap { shown($0) ?? $0[keyPath: keyPath] } ?? 100 },
                           set: { value in
                               // As Character: the iPhone has no switch, so a switched-off film comes back on.
                               if !library.isOn(.film) { library.setOn(.film, true) }
                               library.changeEdit { $0.film?[keyPath: keyPath] = value }
                           }),
            range: range, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0, unit: "percent",
            reset: { library.changeEdit { $0.film?[keyPath: keyPath] = 100 } },
            isAdjusting: { library.isAdjusting = $0 })
            .help(help)
    }
}

/// The film's Character and, under it, the film's own Grain, Halation and Softness (#576): each
/// renders at its own amount times Character, so Character can be turned down and one effect
/// brought back up. 0 turns an effect off. Under the films in the Looks card on the Mac and iPad,
/// and on the chosen film's page in Looks on iPhone. Shown while the film forms its own grain or
/// halation (`EditRecipe.offersFilmCharacter`); an amount the film doesn't form is left out.
public struct FilmCharacterControls: View {
    let library: Library

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        let film = library.selectedEdit?.recipe.film
        // No stack of its own, so it takes the card's or the page's spacing between sliders.
        Group {
            FilmCharacterSlider(library: library)
            if film?.formsGrain == true {
                FilmAmountSlider(library: library, title: "Grain", keyPath: \.grain,
                                 help: "How much of the stock's own grain the film forms, before Character")
            }
            if film?.formsHalation == true {
                FilmAmountSlider(library: library, title: "Halation", keyPath: \.halation,
                                 help: "How much of the stock's own red glow forms around bright areas, before Character")
                FilmAmountSlider(library: library, title: "Softness", keyPath: \.softness,
                                 range: Film.softnessRange, shown: { $0.effectiveSoftness },
                                 help: "How much the film's emulsion softens the photo, before Character")
            }
        }
    }
}

/// How much of its grain, halation and scatter the film forms, 100% to start (#488): one control
/// for the film's texture, scaling the film's Grain, Halation and Softness under it together and
/// keeping their balance. At 0 the photo keeps the film's color and tone.
struct FilmCharacterSlider: View {
    let library: Library

    var body: some View {
        AdjustmentSlider(
            title: "Character",
            spokenTitle: "Film Character",
            value: Binding(get: { library.selectedEdit?.recipe.film?.renderedCharacter ?? 100 },
                           set: { value in
                               // As the LUT's Strength: the iPhone has no switch, so a switched-off film comes back on.
                               if !library.isOn(.film) { library.setOn(.film, true) }
                               library.changeEdit { $0.film?.character = value }
                           }),
            range: Film.characterRange, fineStep: 1, step: 1, coarseStep: 10, fractionDigits: 0, unit: "percent",
            // Back to no value, so a reset edit saves as one never changed.
            reset: { library.changeEdit { $0.film?.character = nil } },
            isAdjusting: { library.isAdjusting = $0 })
            .help("How much of the film's grain, halation and softness shows. Its color and tone stay")
    }
}
