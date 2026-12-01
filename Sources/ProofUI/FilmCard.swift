import ProofKit
import SwiftUI

/// The Film card: a pop-up of the stocks the film stage simulates, None to start (decision 0065).
/// Choosing a stock switches the card on, so the choice shows, and takes the current spektrafilm
/// version; the stock already chosen keeps the version it was saved with. The film-first editing screen
/// (#388) replaces it as where a film is chosen.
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
        }
        .disabled(library.selectedEdit == nil)
    }

    private func choose(_ stock: FilmStock?) {
        if stock != library.selectedEdit?.recipe.film?.stock {
            library.changeEdit { $0.film = stock.map { Film($0) } }
        }
        if stock != nil, !library.isOn(.film) { library.setOn(.film, true) }
    }
}
