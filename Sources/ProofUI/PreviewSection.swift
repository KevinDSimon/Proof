import SwiftUI

/// One group of the iPhone Looks sheet: a heading over its tiles in a grid, so every stock shows
/// without scrolling sideways, which VoiceOver and Switch Control reach more easily than a carousel
/// (#467). Four tiles fit across the sheet, three at the accessibility text sizes, where names take
/// more room.
public struct PreviewSection<Content: View>: View {
    let title: String
    let content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4),
                                     count: dynamicTypeSize.isAccessibilitySize ? 3 : 4),
                      alignment: .leading, spacing: 8) {
                content
            }
            // The tiles' outline padding would inset the first column; this lines its previews up
            // with the heading.
            .padding(.horizontal, -4)
        }
    }
}

/// A tile in a `PreviewSection`: a square preview of the photo, or a placeholder while it's made,
/// over its name. The chosen one has the filmstrip's outline.
public struct SectionTile: View {
    let title: String
    let image: CGImage?
    let isSelected: Bool
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(title: String, image: CGImage?, isSelected: Bool, choose: @escaping () -> Void) {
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
                .clipShape(.rect(cornerRadius: SelectionOutline.photoCornerRadius))
            Text(title)
                .font(.caption)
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
        .accessibilityAction { choose() }
    }
}
