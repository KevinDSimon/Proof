import SwiftUI

/// Delete, beside what was tapped on the photo, matching the menus' Delete, drawn as the Curve's is beside a point (#288).
struct PhotoDeleteButton: View {
    let delete: () -> Void

    var body: some View {
        Button("Delete", action: delete)
            .buttonStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Color(white: 0.3), in: .capsule)
            .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
            .fixedSize()
    }

    /// Where its center goes: just above `target`, or below it when `prefersBelow` or there is no
    /// room above, and kept inside `size`.
    static func position(beside target: CGRect, prefersBelow: Bool, in size: CGSize) -> CGPoint {
        let gap = 28.0
        let above = target.minY - gap, below = target.maxY + gap
        let y = prefersBelow && below < size.height - 18 || above < 18 ? below : above
        return CGPoint(x: min(max(target.midX, 48), max(size.width - 48, 48)),
                       y: min(max(y, 18), max(size.height - 18, 18)))
    }
}
