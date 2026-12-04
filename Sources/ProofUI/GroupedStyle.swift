import SwiftUI

/// The spacing and heading style of every inspector card on the Mac and iPad and every tool sheet
/// on iPhone, after Apple's grouped lists such as Settings (#470): a small secondary heading just
/// above its group, controls in the body size under it, and space rather than lines between groups.
/// Sizes are text styles, so Dynamic Type scales them.
public enum GroupedStyle {
    /// Between one group and the next heading.
    public static var groupSpacing: CGFloat { 28 }
    /// Between the rows and sliders inside a group.
    public static var rowSpacing: CGFloat { 18 }
    /// Between a heading and its group.
    public static var headingSpacing: CGFloat { 8 }
    /// The iPhone sheets' side margin, about the system's readable margin.
    public static var sheetMargin: CGFloat { 24 }
    /// Space above an iPhone sheet's first control, below its title bar.
    public static var sheetTopMargin: CGFloat { 20 }
}

public extension View {
    /// A group's heading: footnote size in the secondary color, marked as a heading for VoiceOver.
    func groupHeading() -> some View {
        font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}
