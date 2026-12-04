import SwiftUI

/// One row of the iPhone Looks sheet (#457): a heading over tiles in a row that scrolls sideways. Simulations has a row for each group of stocks
/// and LUTs one for each folder, so the two halves of the sheet work alike. The row reaches the
/// sheet's edges, so it reads as one that scrolls, and opens scrolled to `selection` when it holds it.
public struct PreviewRow<Content: View>: View {
    let title: String
    let selection: AnyHashable?
    let content: Content

    public init(_ title: String, selection: AnyHashable?, @ViewBuilder content: () -> Content) {
        self.title = title
        self.selection = selection
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 4) { content }
                }
                .scrollIndicators(.hidden)
                // To the sheet's edges, past its 20-point margin; the tiles' outline padding lines
                // the first one up with the heading.
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .padding(.horizontal, -20)
                .onAppear {
                    if let selection { proxy.scrollTo(selection, anchor: .center) }
                }
            }
        }
    }
}

/// A tile in a `PreviewRow`: a square preview of the photo, or a placeholder while it's made, over
/// its name. The chosen one has the filmstrip's outline.
public struct RowTile: View {
    let title: String
    let image: CGImage?
    let isSelected: Bool
    /// Two for a stock's name, which reads whole; one for a LUT's file name, cut in the middle.
    let titleLines: Int
    let choose: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(title: String, image: CGImage?, isSelected: Bool, titleLines: Int = 1, choose: @escaping () -> Void) {
        self.title = title
        self.image = image
        self.isSelected = isSelected
        self.titleLines = titleLines
        self.choose = choose
    }

    /// Wide enough to judge a look at a glance; four and a bit fit across, so the row shows it scrolls.
    public static let width: CGFloat = 76

    public var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else {
                    Rectangle().fill(.quaternary)
                }
            }
            // Square, so photos of either orientation make an even row.
            .frame(width: Self.width, height: Self.width)
            .clipShape(.rect(cornerRadius: SelectionOutline.photoCornerRadius))
            Text(title)
                .font(.caption)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? titleLines + 1 : titleLines, reservesSpace: true)
                .truncationMode(titleLines == 1 ? .middle : .tail)
                // Shrinks a little rather than cut "Kodak Ultramax 400" or "Kodak Vision3 250D".
                .minimumScaleFactor(titleLines == 1 ? 1 : 0.8)
                .multilineTextAlignment(.center)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .frame(width: Self.width)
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
