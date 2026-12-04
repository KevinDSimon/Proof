import ProofKit
import SwiftUI

/// The Black & White filters (decision 0079): None and each filter as a named swatch of the glass's
/// own color, as Negs shows them, with a line on what the chosen one does. The same row sets a
/// black-and-white stock's glass (decision 0074) or, without one, the black-and-white mix. The
/// chosen swatch has the filmstrip's outline; none is marked for a mix of the person's own. The
/// Basic card's Color section shows it on the Mac and the Color sheet on iPhone, while the switch
/// reads Black & White.
public struct BlackAndWhiteFilterPicker: View {
    let library: Library
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 0) {
                ForEach([nil] + FilmFilter.all.map(Optional.some), id: \.self) { filter in
                    swatch(filter)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Filter")
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func swatch(_ filter: FilmFilter?) -> some View {
        let isSelected = !isCustom && filter == chosen
        let name = filter?.name ?? "None"
        return Button { choose(filter) } label: {
            VStack(spacing: 4) {
                Group {
                    if let rgb = filter?.swatch {
                        Circle().fill(Color(.sRGB, red: rgb.x, green: rgb.y, blue: rgb.z))
                    } else {
                        Image(systemName: "circle.slash")
                            .resizable()
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 20, height: 20)
                Text(name)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    // "Yellow-green" takes two lines where the row is narrow; every swatch keeps the
                    // space, so the row stays even.
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2, reservesSpace: true)
                    .minimumScaleFactor(0.8)
                    .multilineTextAlignment(.center)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            }
            .frame(maxWidth: .infinity)
            .selectionOutline(isSelected, padding: 3)
            .contentShape(Rectangle())
        }
        // Plain, so the swatch keeps its own look; the button gives the click, focus and traits.
        .buttonStyle(.plain)
        .help(filter.flatMap { filter in filter.glass.map { "\(filter.name) filter, \($0)" } } ?? "No filter")
        .accessibilityLabel(filter.map { "\($0.name) filter" } ?? "No filter")
        .accessibilityHint(filter?.summary ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var chosen: FilmFilter? { library.selectedEdit?.recipe.blackAndWhiteFilter }
    private var isCustom: Bool { library.selectedEdit?.recipe.hasCustomBlackAndWhiteMix ?? false }

    private var summary: String {
        if isCustom { return "A mix of your own. Choose a filter to replace it." }
        if let chosen { return chosen.summary }
        return library.selectedEdit?.recipe.film?.takesFilters == true
            ? "The film sees each color as its own sensitivity does."
            : "Each color becomes the gray of its own brightness."
    }

    private func choose(_ filter: FilmFilter?) {
        library.chooseBlackAndWhiteFilter(filter)
    }
}
