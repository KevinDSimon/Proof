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

/// The chosen film's page in the Looks panel (#576), pushed by a second tap on its tile onto
/// `PhoneLooksNavigation`, whose system bar has the stock's name and the back button: Character,
/// then the film's own Grain, Halation and Softness, as under the films in the Mac's Looks card.
/// It goes back to the films once the photo has no film to adjust, as after Undo.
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
        // The sliders fade under the bar, as the other tools' fade under the grabber.
        .softTopScrollEdge()
        .onChange(of: library.offersCharacterAdjustment) { _, offers in
            if !offers { back() }
        }
    }
}

/// The Looks panel's navigation (#576): the films, and the chosen film's page pushed over them
/// with the system's navigation bar, title and back button, and its swipe back from the edge. A
/// UIKit navigation controller rather than a SwiftUI `NavigationStack`: the editor is already on
/// the app's stack, and SwiftUI stops the app when a second stack is nested inside it. The bar
/// is hidden over the films and sits under the panel's grabber on the page.
struct PhoneLooksNavigation<Films: View>: UIViewControllerRepresentable {
    let library: Library
    let films: Films
    @Binding var showsFilmPage: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UINavigationController {
        let root = UIHostingController(rootView: AnyView(films))
        Self.clear(root)
        let navigation = UINavigationController(rootViewController: root)
        navigation.delegate = context.coordinator
        navigation.setNavigationBarHidden(true, animated: false)
        navigation.navigationBar.prefersLargeTitles = false
        // No bar background or line: the panel's gray runs under it, and the page's soft scroll
        // edge fades the sliders, as under the other tools' grabber.
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        navigation.navigationBar.standardAppearance = appearance
        navigation.navigationBar.scrollEdgeAppearance = appearance
        navigation.navigationBar.compactAppearance = appearance
        // The grabber floats over the panel's top edge, so the bar starts under it.
        navigation.additionalSafeAreaInsets.top = PhoneToolPanel.grabberHeight
        navigation.view.backgroundColor = .clear
        context.coordinator.navigation = navigation
        context.coordinator.root = root
        return navigation
    }

    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        let coordinator = context.coordinator
        coordinator.close = { showsFilmPage = false }
        coordinator.root?.rootView = AnyView(films)
        let page = PhoneFilmPage(library: library, back: { showsFilmPage = false })
        let title = library.selectedEdit?.recipe.film?.stock.name ?? "Film"
        if let shown = coordinator.page {
            shown.rootView = page
            shown.navigationItem.title = title
        }
        if showsFilmPage, coordinator.page == nil {
            let pushed = UIHostingController(rootView: page)
            Self.clear(pushed)
            pushed.navigationItem.title = title
            pushed.navigationItem.largeTitleDisplayMode = .never
            coordinator.page = pushed
            navigation.pushViewController(pushed, animated: true)
        } else if !showsFilmPage, coordinator.page != nil, navigation.viewControllers.count > 1 {
            navigation.popToRootViewController(animated: true)
        }
    }

    /// The panel's gray shows through, as it does behind the other tools.
    private static func clear(_ controller: UIViewController) {
        controller.view.backgroundColor = .clear
    }

    final class Coordinator: NSObject, UINavigationControllerDelegate {
        weak var navigation: UINavigationController?
        var root: UIHostingController<AnyView>?
        var page: UIHostingController<PhoneFilmPage>?
        var close: () -> Void = {}

        /// The bar only on the page, shown and hidden with the push and pop.
        func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController,
                                  animated: Bool) {
            navigationController.setNavigationBarHidden(viewController === root, animated: animated)
        }

        /// The back button or a swipe back returns to the films; the model follows.
        func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController,
                                  animated: Bool) {
            guard viewController === root, page != nil else { return }
            page = nil
            close()
        }
    }
}

extension Library {
    /// Whether the chosen film is on and has a Character to adjust.
    var offersCharacterAdjustment: Bool {
        selectedEdit?.recipe.offersFilmCharacter == true && isOn(.film)
    }
}
