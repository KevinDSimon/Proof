import CoreGraphics
import SwiftUI

/// One tile of the inspector's grids of previews, the Looks and the films: a small preview of the
/// whole photo with its name below. The chosen one has the filmstrip's outline.
struct PreviewTile: View {
    let title: String
    let image: CGImage?
    let isSelected: Bool
    /// Lines for the name: one for a look's file name, cut in the middle; two for a stock's,
    /// which reads whole, as on the iPhone's Film sheet.
    var titleLines = 1
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Three across: large enough to judge a preview at a glance in the inspector's width.
    static let columns = 3
    static let spacing: CGFloat = 6
    static var gridColumns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns) }

    var body: some View {
        VStack(spacing: 4) {
            preview
            Text(title)
                .font(.tileName)
                .foregroundStyle(isSelected ? .primary : .secondary)
                // Styled as the photo grid's names. Space for every line is kept, so a short name
                // doesn't make its tile shorter than its neighbors.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? titleLines + 1 : titleLines, reservesSpace: true)
                .truncationMode(titleLines == 1 ? .middle : .tail)
                // A stock's name shrinks a little rather than being cut where the inspector is
                // narrow.
                .minimumScaleFactor(titleLines == 1 ? 1 : 0.8)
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
        .accessibilityAction { choose() }
    }

    private var preview: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle().fill(.quaternary)
                    .aspectRatio(3 / 2, contentMode: .fit)
            }
        }
        .clipShape(.rect(cornerRadius: SelectionOutline.photoCornerRadius))
        .frame(minWidth: 0, maxWidth: .infinity)
    }
}
