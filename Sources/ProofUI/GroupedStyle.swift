import SwiftUI

/// The spacing and heading style of every inspector card on the Mac and iPad and every tool sheet
/// on iPhone, after Apple's grouped lists such as Settings (#470): a small secondary heading just
/// above its group, controls in the body size under it, and space rather than lines between groups.
/// Text and controls keep the system's default fonts and sizes (#473). Sizes are text styles, so
/// Dynamic Type scales them.
public enum GroupedStyle {
    /// Between one group and the next heading.
    public static var groupSpacing: CGFloat { 28 }
    /// Between the rows and sliders inside a group.
    public static var rowSpacing: CGFloat { 18 }
    /// Between a heading and its group.
    public static var headingSpacing: CGFloat { 8 }
    /// The iPhone panels' spacing, set for how it looks rather than by the frames (#509): a slider's
    /// frame has empty space under its thumb, so rows take less than headings to look as far apart.
    /// The Mac and iPad keep the spacing above.
    public static var sheetRowSpacing: CGFloat { 14 }
    public static var sheetHeadingSpacing: CGFloat { 16 }
    public static var sheetGroupSpacing: CGFloat { 32 }
    /// The iPhone sheets' side margin, about the system's readable margin.
    public static var sheetMargin: CGFloat { 24 }
    /// Space above an iPhone sheet's first control, below its title bar.
    public static var sheetTopMargin: CGFloat { 20 }
}

public extension Font {
    /// The name under a photo, folder or look tile: the size of the Finder's icon names on the Mac,
    /// a step above caption on iPad and iPhone (#473).
    static var tileName: Font {
        #if os(macOS)
        .callout
        #else
        .footnote
        #endif
    }
}

public extension View {
    /// A group's heading: the headline style, as the system's section headers, marked as a heading
    /// for VoiceOver.
    func groupHeading() -> some View {
        font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}
