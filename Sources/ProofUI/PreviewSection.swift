import SwiftUI

/// One group of the iPhone Looks sheet: a heading over its tiles in a grid, so every stock shows
/// without scrolling sideways, which VoiceOver and Switch Control reach more easily than a carousel
/// (#467). Three tiles fit across the sheet, so a name such as "Kodak Ektachrome 100" reads whole
/// (#509), and two at the accessibility text sizes, where names take more room.
public struct PreviewSection<Item: Hashable, Tile: View>: View {
    let title: String
    let items: [Item]
    let tile: (Item) -> Tile
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(_ title: String, items: [Item], @ViewBuilder tile: @escaping (Item) -> Tile) {
        self.title = title
        self.items = items
        self.tile = tile
    }

    public var body: some View {
        let columns = dynamicTypeSize.isAccessibilitySize ? 2 : 3
        VStack(alignment: .leading, spacing: GroupedStyle.sheetHeadingSpacing) {
            Text(title)
                .groupHeading()
            // Not lazy (#515): a lazy grid guesses the height of rows it hasn't made, so after
            // the sheet scrolls to a chosen stock in a lower group, scrolling back corrects the
            // guesses and the stocks jump. There are few enough tiles to lay them all out.
            Grid(alignment: .topLeading, horizontalSpacing: 4, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: items.count, by: columns)), id: \.self) { start in
                    GridRow {
                        ForEach(items[start..<min(start + columns, items.count)], id: \.self) { item in
                            tile(item)
                        }
                    }
                }
            }
            // The tiles' outline padding would inset the first column; this lines its previews up
            // with the heading.
            .padding(.horizontal, -4)
        }
    }
}

/// A tile in a `PreviewSection`: a square preview of the photo, or a placeholder while it's made,
/// over its name. The chosen one has the filmstrip's outline, and one with more to set, which
/// `adjustName` names, shows an adjust mark on its preview: tapping it again opens that (#509).
public struct SectionTile: View {
    let title: String
    let image: CGImage?
    let isSelected: Bool
    let adjustName: String?
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(title: String, image: CGImage?, isSelected: Bool, adjustName: String? = nil,
                choose: @escaping () -> Void) {
        self.adjustName = adjustName
        self.title = title
        self.image = image
        self.isSelected = isSelected
        self.choose = choose
    }

    public var body: some View {
        VStack(spacing: 4) {
            // Square, so photos of either orientation make even rows.
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Rectangle().fill(.quaternary)
                    }
                }
                .overlay {
                    if adjustName != nil {
                        Image(systemName: "slider.horizontal.3")
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.black.opacity(0.4))
                    }
                }
                .clipShape(.rect(cornerRadius: SelectionOutline.photoCornerRadius))
            Text(title)
                .font(.tileName)
                .foregroundStyle(isSelected ? .primary : .secondary)
                // Two lines for a stock's name, which reads whole; space for both is kept, so a
                // short name doesn't make its tile shorter than its neighbors.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 2, reservesSpace: true)
                // Shrinks a little rather than cut "Kodak Ultramax 400" or "Kodak Vision3 250D".
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .frame(maxWidth: .infinity)
        }
        .selectionOutline(isSelected, padding: 4)
        .contentShape(Rectangle())
        .onTapGesture(perform: choose)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        // Says what a second tap does, which the mark shows by sight.
        .accessibilityHint(adjustName.map { "Adjusts \($0)" } ?? "")
        .accessibilityAction { choose() }
    }
}
