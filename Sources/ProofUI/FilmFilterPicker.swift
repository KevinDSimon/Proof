import ProofKit
import SwiftUI

/// The color filters for a black-and-white stock (decision 0074): None and each filter as a named
/// swatch of the glass's own color, as Negs shows them, with a line on what the chosen one does.
/// The chosen swatch has the filmstrip's outline. The Film card shows it on the Mac and the
/// Film sheet on iPhone, only while the film is a black-and-white stock.
public struct FilmFilterPicker: View {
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
            Text(chosen?.summary ?? "The film sees each color as its own sensitivity does.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func swatch(_ filter: FilmFilter?) -> some View {
        let isSelected = filter == chosen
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

    private var chosen: FilmFilter? { library.selectedEdit?.recipe.film?.filter }

    private func choose(_ filter: FilmFilter?) {
        guard filter != chosen else { return }
        library.changeEdit(label: "Filter") { $0.film?.filter = filter }
    }
}
