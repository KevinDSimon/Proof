import ProofKit
import SwiftUI

/// The Black & White filters (decision 0079) as tiles in a grid (#468): None and each filter, the
/// glass's own color as a small circle above its name, as Negs shows them. The same grid sets a
/// black-and-white stock's glass (decision 0074) or, without one, the black-and-white mix. The
/// chosen tile is a step lighter with the selection outline; none is marked for a mix of the
/// person's own. The Basic card's Color section shows it on the Mac and the Color sheet on iPhone,
/// while the switch reads Black & White.
public struct BlackAndWhiteFilterPicker: View {
    let library: Library
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(library: Library) {
        self.library = library
    }

    public var body: some View {
        // 3 × 2 in the Mac inspector and the iPhone panel, two across at the accessibility sizes.
        let columns = dynamicTypeSize.isAccessibilitySize ? 2 : 3
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: columns),
                  spacing: Self.spacing) {
            ForEach([nil] + FilmFilter.all.map(Optional.some), id: \.self) { filter in
                tile(filter)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Filter")
    }

    private func tile(_ filter: FilmFilter?) -> some View {
        let isSelected = !isCustom && filter == chosen
        return Button { library.chooseBlackAndWhiteFilter(filter) } label: {
            VStack(alignment: .leading, spacing: 6) {
                Circle()
                    .fill(filter?.swatch.map { Color(.sRGB, red: $0.x, green: $0.y, blue: $0.z) }
                          ?? Color.gray)
                    .frame(width: 14, height: 14)
                Text(filter?.name ?? "None")
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .padding(10)
        }
        .buttonStyle(FilterTileStyle(isSelected: isSelected))
        .help(filter.flatMap { filter in filter.glass.map { "\(filter.name) filter, \($0)" } } ?? "No filter")
        .accessibilityLabel(filter.map { "\($0.name) filter" } ?? "No filter")
        .accessibilityHint(filter?.summary ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static let spacing: CGFloat = 8

    private var chosen: FilmFilter? { library.selectedEdit?.recipe.blackAndWhiteFilter }
    private var isCustom: Bool { library.selectedEdit?.recipe.hasCustomBlackAndWhiteMix ?? false }
}

/// A tile filled a step lighter than the card behind it, lighter again when chosen or pressed,
/// with no border or shadow; the highlight is only the outline (decision 0041).
private struct FilterTileStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: SelectionOutline.cornerRadius(padding: 6))
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.16 : isSelected ? 0.11 : 0.06),
                        in: shape)
            // The filmstrip's outline, in the tile's rounder corners.
            .overlay {
                if isSelected {
                    shape.strokeBorder(SelectionOutline.color, lineWidth: SelectionOutline.lineWidth)
                }
            }
            .contentShape(shape)
    }
}
