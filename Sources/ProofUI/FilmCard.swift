import ProofKit
import SwiftUI

/// The Film card: a pop-up of the stocks the film stage simulates, None to start (decision 0065).
/// Choosing a stock switches the card on, so the choice shows, and takes the current spektrafilm
/// version; the stock already chosen keeps the version it was saved with. The film-first editing screen
/// (#388) replaces it as where a film is chosen.
///
/// Below the pop-up, Grain and Halation set how much of the stock's own grain and halation the
/// film forms, 100% to start (decision 0066). They replace the Effects card's Grain and
/// Halation while a film is chosen.
struct FilmCard: View {
    let library: Library

    var body: some View {
        let film = library.selectedEdit?.recipe.film
        InspectorCard(title: AdjustmentGroup.film.title, isOn: library.isOnBinding(.film), canReset: film != nil,
                      reset: { library.changeEdit { $0.film = nil } }) {
            PopUpMenu(title: film?.stock.name ?? "None",
                      items: [.action("None", isChecked: film == nil) { choose(nil) }, .separator]
                          + FilmStock.all.map { stock in
                              .action(stock.name, isChecked: stock == film?.stock) { choose(stock) }
                          })
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Film")
                .help("The film stock the photo is printed as")
            if film?.formsGrain == true {
                amountSlider("Grain", \.grain, help: "How much of the stock's own grain the film forms")
            }
            if film?.formsHalation == true {
                amountSlider("Halation", \.halation,
                             help: "How much light the film spreads around bright areas: the stock's own halation and scatter")
            }
        }
        .disabled(library.selectedEdit == nil)
    }

    private func choose(_ stock: FilmStock?) {
        let current = library.selectedEdit?.recipe.film
        if stock != current?.stock {
            // A new stock keeps the amounts set for the last one.
            library.changeEdit { $0.film = stock.map { Film($0, grain: current?.grain ?? 100, halation: current?.halation ?? 100) } }
        }
        if stock != nil, !library.isOn(.film) { library.setOn(.film, true) }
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
